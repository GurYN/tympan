import AVFoundation
import AppKit
import OSLog
import Observation
import TympanCore
import TympanHistory
import TympanSubtitles

/// The subtitles of one history entry, over its video: what the editor window works on.
///
/// The video is played through the renderer that also makes the export, so the picture in the
/// window is the picture of the exported file.
@MainActor
@Observable
final class SubtitleEditor {
  enum Stage: Equatable {
    case opening
    /// No video to show, and why: the user is asked for one.
    case needsVideo(String)
    case ready
  }

  enum Export: Equatable {
    case running(Double)
    case done(URL)
    case failed(String)
  }

  let entry: Int64
  private(set) var title = ""
  private(set) var stage = Stage.opening
  private(set) var export: Export?

  /// The subtitles and their look. Every change is shown at once and kept a moment later.
  var document = SubtitleDocument(cues: []) {
    didSet {
      guard document != oldValue else { return }
      renderer.update(document)
      redraw()
      keepSoon()
    }
  }

  private(set) var isPlaying = false
  /// Seconds from the start of the video.
  private(set) var time: Double = 0
  private(set) var duration: Double = 0
  /// The size of the picture, to lay the window out before the first one is shown.
  private(set) var pictureSize = CGSize(width: 16, height: 9)

  @ObservationIgnored let player = AVPlayer()
  @ObservationIgnored private let history: HistoryCenter
  @ObservationIgnored private let renderer = SubtitleRenderer(SubtitleDocument(cues: []))
  @ObservationIgnored private var asset: AVURLAsset?
  @ObservationIgnored private var ticker: Any?
  @ObservationIgnored private var ending: NSObjectProtocol?
  @ObservationIgnored private var keeping: Task<Void, Never>?
  @ObservationIgnored private var exporting: Task<Void, Never>?
  @ObservationIgnored private let log = Logger(
    subsystem: "com.vincidev.tympan", category: "subtitles")

  /// The look last given to subtitles: the next video starts with it.
  private static let styleKey = "subtitleStyle"

  init(entry: Int64, history: HistoryCenter) {
    self.entry = entry
    self.history = history
  }

  /// Reads the entry, its subtitles and its video.
  func open() async {
    guard let entry = history.entry(id: entry) else {
      stage = .needsVideo("This transcription is no longer in the history.")
      return
    }
    title = LibraryView.title(source: entry.source, name: entry.sourceName)
    document =
      history.subtitles(of: entry.id)
      ?? SubtitleDocument(transcript: entry.transcript, style: Self.lastStyle)
    renderer.update(document)
    // Just read: there is nothing to keep yet.
    keeping?.cancel()
    keeping = nil

    guard entry.sourceFile != nil else {
      stage = .needsVideo(
        "This file was transcribed before Tympan kept track of where files are. Choose its "
          + "video.")
      return
    }
    guard let url = history.sourceFile(of: entry) else {
      stage = .needsVideo("\(title) is no longer where it was. Choose its video.")
      return
    }
    await show(url)
  }

  /// Takes the video the user points at, and remembers where it is.
  func chooseVideo() async {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.movie]
    panel.canChooseDirectories = false
    panel.message = "Choose the video of \(title)"
    panel.prompt = "Choose"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    await show(url)
    if stage == .ready { history.setSourceFile(url, of: entry) }
  }

  private func show(_ url: URL) async {
    let asset = AVURLAsset(url: url)
    do {
      let composition = try await SubtitleExporter.composition(for: asset, renderer: renderer)
      duration = try await asset.load(.duration).seconds
      pictureSize = composition.renderSize
      let item = AVPlayerItem(asset: asset)
      item.videoComposition = composition
      player.replaceCurrentItem(with: item)
      self.asset = asset
      watch(item)
      stage = .ready
    } catch SubtitleExportError.noPicture {
      stage = .needsVideo("\(url.lastPathComponent) has sound but no picture. Choose its video.")
    } catch {
      stage = .needsVideo(
        "\(url.lastPathComponent) cannot be played: \(error.localizedDescription)")
    }
  }

  private func watch(_ item: AVPlayerItem) {
    if let ticker { player.removeTimeObserver(ticker) }
    ticker = player.addPeriodicTimeObserver(
      forInterval: CMTime(value: 1, timescale: 30), queue: .main
    ) { [weak self] time in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.time = time.seconds
        self.isPlaying = self.player.rate != 0
      }
    }
    if let ending { NotificationCenter.default.removeObserver(ending) }
    ending = NotificationCenter.default.addObserver(
      forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.isPlaying = false }
    }
  }

  // MARK: Playing

  func toggle() {
    guard stage == .ready else { return }
    if player.rate != 0 {
      player.pause()
    } else {
      // Played to its end: once more from the start.
      if duration > 0, time >= duration - 0.05 { player.seek(to: .zero) }
      player.play()
    }
    isPlaying = player.rate != 0
  }

  func seek(to seconds: Double) {
    time = min(max(0, seconds), duration)
    player.seek(
      to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero,
      toleranceAfter: .zero)
  }

  /// The subtitle on screen now.
  var shown: SubtitleCue? { document.cue(at: time) }

  /// The size of what the pointer moves in the picture, in the picture's own points: the
  /// background of the subtitle on screen. Nil when there is no subtitle to move.
  var movable: CGSize? { renderer.movable(at: time, in: pictureSize) }

  /// A paused video shows the picture it has: it is asked to draw it again.
  private func redraw() {
    guard player.rate == 0, let item = player.currentItem,
      let composition = item.videoComposition
    else { return }
    item.videoComposition = composition.mutableCopy() as? AVVideoComposition
  }

  // MARK: Keeping

  private static var lastStyle: SubtitleStyle {
    UserDefaults.standard.data(forKey: styleKey).flatMap {
      try? JSONDecoder().decode(SubtitleStyle.self, from: $0)
    } ?? SubtitleStyle()
  }

  private func keepSoon() {
    keeping?.cancel()
    keeping = Task {
      try? await Task.sleep(for: .milliseconds(600))
      if !Task.isCancelled { keep() }
    }
  }

  private func keep() {
    keeping?.cancel()
    keeping = nil
    history.saveSubtitles(document, of: entry)
    if let style = try? JSONEncoder().encode(document.style) {
      UserDefaults.standard.set(style, forKey: Self.styleKey)
    }
  }

  /// Gives the subtitles the look Tympan starts with.
  func resetStyle() {
    document.style = SubtitleStyle()
  }

  /// The window closes: what was being typed is kept, the video and the export stop.
  func close() {
    if keeping != nil { keep() }
    exporting?.cancel()
    player.pause()
    if let ticker { player.removeTimeObserver(ticker) }
    ticker = nil
    if let ending { NotificationCenter.default.removeObserver(ending) }
    ending = nil
    player.replaceCurrentItem(with: nil)
  }

  // MARK: Export

  var isExporting: Bool {
    if case .running = export { true } else { false }
  }

  /// Asks where to write the video with its subtitles, and writes it.
  func exportVideo() {
    guard let asset, !isExporting else { return }
    let panel = NSSavePanel()
    let base = (title as NSString).deletingPathExtension
    panel.nameFieldStringValue = "\(base.isEmpty ? "video" : base) (subtitled).mp4"
    panel.allowedContentTypes = [.mpeg4Movie]
    panel.canCreateDirectories = true
    guard panel.runModal() == .OK, let url = panel.url else { return }
    guard url.standardizedFileURL != asset.url.standardizedFileURL else {
      export = .failed("The video cannot be written over the one it is made from.")
      return
    }
    player.pause()
    isPlaying = false
    export = .running(0)
    let subtitles = document
    exporting = Task {
      let started = ContinuousClock.now
      do {
        try await SubtitleExporter.export(asset, subtitles: subtitles, to: url) { done in
          Task { @MainActor in
            if case .running = self.export { self.export = .running(done) }
          }
        }
        export = .done(url)
        let elapsed = started.duration(to: .now)
        log.info(
          "Video of \(self.duration, format: .fixed(precision: 0)) s exported in \(elapsed.description, privacy: .public)"
        )
      } catch is CancellationError {
        export = nil
      } catch {
        export = .failed(String(describing: error))
      }
      exporting = nil
    }
  }

  func cancelExport() {
    exporting?.cancel()
  }

  func dismissExport() {
    if !isExporting { export = nil }
  }
}
