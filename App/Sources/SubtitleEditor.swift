import AVFoundation
import AppKit
import OSLog
import Observation
import TympanAudio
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
      if document.picture.fillsLandscape != oldValue.picture.fillsLandscape { reframe() }
      redraw()
      keepSoon()
    }
  }

  /// The subtitle taken in the timeline or in the list.
  var selection: SubtitleCue.ID?
  /// The subtitles as they were before each change, to take the change back; and the ones
  /// taken back, to make them again.
  private(set) var undone: [[SubtitleCue]] = []
  private(set) var redone: [[SubtitleCue]] = []
  /// How loud the video is, `peakRate` values a second, up to `loudest`. It grows while the
  /// sound is being read, which takes a while for a long video.
  private(set) var peaks: [Float] = []
  private(set) var loudest: Float = 0
  private(set) var isReadingSound = false
  nonisolated static let peakRate = 50.0
  /// Where the words start and end, in order: the ends of a subtitle are drawn to them.
  private(set) var wordTimes: [Double] = []
  /// The languages the transcript was translated into, by name: the subtitles can be in any.
  private(set) var languages: [String] = []
  /// The speakers of the transcript; empty when they were not told apart.
  private(set) var speakers: [Int] = []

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
  @ObservationIgnored private var listening: Task<Void, Never>?
  @ObservationIgnored private var words: [Word] = []
  @ObservationIgnored private var transcript = Transcript.empty
  @ObservationIgnored private var translations: [String: [String: String]] = [:]
  /// The time the video is asked to show while it is still going to another.
  @ObservationIgnored private var wanted: Double?
  @ObservationIgnored private var isSeeking = false
  /// The subtitle whose text is being typed, and when it last was: one change to take back.
  @ObservationIgnored private var typing: (id: SubtitleCue.ID, at: ContinuousClock.Instant)?
  @ObservationIgnored private let log = Logger(
    subsystem: "com.vincidev.tympan", category: "subtitles")

  /// The look last given to subtitles: the next video starts with it.
  private static let styleKey = "subtitleStyle"

  /// How large and how heavy the exported video is. Each video starts at its own size and
  /// the best quality: what suited another one may not suit it.
  var exportOptions = SubtitleExportOptions()
  /// True when the video is higher than it is wide: it can be made a wide one.
  private(set) var isUpright = false
  /// True once the window closed: nothing is started for it any more.
  @ObservationIgnored private var isClosed = false
  private static let creditKey = "subtitleCredit"
  /// True when an exported video ends with the logo of Tympan and the address of its site.
  /// Unlike its size, this is chosen once for every video.
  var endsWithCredit = UserDefaults.standard.object(forKey: creditKey) as? Bool ?? true {
    didSet { UserDefaults.standard.set(endsWithCredit, forKey: Self.creditKey) }
  }

  /// What an exported video ends with, with the logo of the application.
  private var credit: SubtitleCredit? {
    guard endsWithCredit else { return nil }
    var place = CGRect(x: 0, y: 0, width: 512, height: 512)
    return SubtitleCredit(
      logo: NSApp.applicationIconImage?.cgImage(forProposedRect: &place, context: nil, hints: nil))
  }
  /// The pictures a second of the video.
  private(set) var frameRate = 30.0

  /// The usual sizes this video can be exported at, smaller than it is.
  var exportHeights: [Int] { SubtitleExportOptions.heights(under: pictureSize) }

  /// The size chosen, when this video can be exported at it; nil for its own size.
  var exportHeight: Int? {
    get { exportOptions.height.flatMap { exportHeights.contains($0) ? $0 : nil } }
    set { exportOptions.height = newValue }
  }

  /// The size of the picture of the exported video.
  func exportSize(at height: Int?) -> CGSize {
    SubtitleExportOptions(height: height).size(of: pictureSize)
  }

  /// About how many bytes the exported video is.
  var exportBytes: Int64 {
    exportOptions.bytes(
      of: pictureSize, frameRate: frameRate, duration: duration + (credit?.duration ?? 0))
  }

  init(entry: Int64, history: HistoryCenter) {
    self.entry = entry
    self.history = history
  }

  /// Reads the entry, its subtitles and its video. `language` is the translation the main
  /// window shows: the subtitles open in it.
  func open(in language: String? = nil) async {
    guard let entry = history.entry(id: entry) else {
      stage = .needsVideo("This transcription is no longer in the history.")
      return
    }
    title = LibraryView.title(source: entry.source, name: entry.sourceName)
    transcript = entry.transcript
    words = entry.transcript.words
    wordTimes = Set(words.flatMap { [$0.start, $0.end] }).sorted()
    speakers = entry.transcript.speakers
    readTranslations(of: entry)
    var kept =
      history.subtitles(of: entry.id)
      ?? SubtitleDocument(transcript: entry.transcript, style: Self.lastStyle)
    // The speakers are the ones of the transcript: their names and colors are kept with it.
    kept.speakerNames = entry.transcript.speakerNames
    kept.speakerColors = entry.speakerColors
    document = kept
    renderer.update(document)
    // Just read: there is nothing to keep yet.
    keeping?.cancel()
    keeping = nil
    if let language { show(language) }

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
      let composition = try await SubtitleExporter.composition(
        for: asset, renderer: renderer, landscape: document.picture.fillsLandscape)
      // A wide video made from an upright one is as high as it, and wider.
      let upright = try await SubtitleExporter.composition(for: asset, renderer: renderer)
        .renderSize
      isUpright = upright.height > upright.width
      duration = try await asset.load(.duration).seconds
      pictureSize = composition.renderSize
      if let rate = try await asset.loadTracks(withMediaType: .video).first?.load(
        .nominalFrameRate), rate > 0
      {
        frameRate = Double(rate)
      }
      // The window may have closed while the video was being read.
      guard !isClosed else { return }
      duration = duration.isFinite ? max(0, duration) : 0
      let item = AVPlayerItem(asset: asset)
      item.videoComposition = composition
      player.replaceCurrentItem(with: item)
      self.asset = asset
      listen(to: url)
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
    wanted = time
    chase()
  }

  /// Shows the picture asked for last. Under a pointer that drags, times are asked faster
  /// than pictures are found: the ones in between are left out.
  private func chase() {
    guard !isSeeking, let target = wanted else { return }
    wanted = nil
    isSeeking = true
    player.seek(
      to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero,
      toleranceAfter: .zero
    ) { [weak self] _ in
      Task { @MainActor in
        self?.isSeeking = false
        self?.chase()
      }
    }
  }

  /// Goes forward or back by `seconds`, paused: a picture at a time with the arrow keys.
  func step(by seconds: Double) {
    guard stage == .ready else { return }
    player.pause()
    isPlaying = false
    seek(to: time + seconds)
  }

  /// The subtitle on screen now.
  var shown: SubtitleCue? { document.cue(at: time) }

  /// The size of what the pointer moves in the picture, in the picture's own points: the
  /// background of the subtitle on screen. Nil when there is no subtitle to move.
  var movable: CGSize? { renderer.movable(at: time, in: pictureSize) }

  /// A paused video shows the picture it has: it is asked to draw it again.
  /// The video takes its other shape, upright or wide: what shows it is made again.
  private func reframe() {
    guard let asset, let item = player.currentItem else { return }
    let landscape = document.picture.fillsLandscape
    Task {
      guard
        let composition = try? await SubtitleExporter.composition(
          for: asset, renderer: renderer, landscape: landscape),
        landscape == document.picture.fillsLandscape, item === player.currentItem
      else { return }
      item.videoComposition = composition
      pictureSize = composition.renderSize
      exportOptions.height = nil
    }
  }

  private func redraw() {
    guard player.rate == 0, let item = player.currentItem,
      let composition = item.videoComposition
    else { return }
    item.videoComposition = composition.mutableCopy() as? AVVideoComposition
  }

  // MARK: Languages and speakers

  private func readTranslations(of entry: HistoryEntry) {
    translations = entry.translations.filter { !$0.value.isEmpty }
    languages = translations.keys.sorted { Translator.name(of: $0) < Translator.name(of: $1) }
  }

  /// Shows the subtitles in a translation of the transcript, or, with nil, as it was said.
  /// Each language keeps its own subtitles: the ones shown come back as they were left.
  func show(_ language: String?) {
    guard language != document.language else { return }
    // A translation made since the window opened.
    if let entry = history.entry(id: entry) { readTranslations(of: entry) }
    if let language, translations[language] == nil, document.others[language] == nil { return }
    var changed = document
    changed.show(language) {
      guard let language, let lines = translations[language] else {
        return SubtitleDocument(transcript: transcript).cues
      }
      let sentences = Sentences.translated(SegmentList.segments(of: transcript).0, lines: lines)
      return SubtitleDocument.cues(translated: sentences)
    }
    // The changes that can be taken back were made to the other language.
    undone = []
    redone = []
    typing = nil
    selection = nil
    document = changed
  }

  func name(of speaker: Int) -> String {
    document.speakerNames[speaker] ?? "Speaker \(speaker)"
  }

  /// Names a speaker, in the transcript as well; an empty name gives "Speaker 2" back.
  func rename(_ speaker: Int, to name: String) {
    guard var named = history.entry(id: entry)?.transcript else { return }
    named.renameSpeaker(speaker, to: name)
    history.update(id: entry, transcript: named)
    readSpeakers()
  }

  /// Gives a speaker a color, in the transcript as well.
  func setColor(_ color: SubtitleColor, of speaker: Int) {
    document.speakerColors[speaker] = color
    history.setSpeakerColor(color, of: speaker, in: entry)
  }

  /// Counts the changes of the history: the speakers may have been named or colored in the
  /// main window.
  var historyRevision: Int { history.revision }

  /// Reads the names and the colors of the speakers again.
  func readSpeakers() {
    guard stage != .opening, let kept = history.entry(id: entry) else { return }
    transcript = kept.transcript
    var read = document
    read.speakerNames = kept.transcript.speakerNames
    read.speakerColors = kept.speakerColors
    document = read
  }

  /// Says who talks in a subtitle; nil for nobody.
  func setSpeaker(_ speaker: Int?, of id: SubtitleCue.ID) {
    change { document in
      guard let index = document.cues.firstIndex(where: { $0.id == id }) else { return }
      document.cues[index].speaker = speaker
    }
  }

  // MARK: Editing

  var canUndo: Bool { !undone.isEmpty }
  var canRedo: Bool { !redone.isEmpty }

  /// Remembers the subtitles as they are, before they change.
  private func remember() {
    undone.append(document.cues)
    if undone.count > 200 { undone.removeFirst() }
    redone = []
    typing = nil
  }

  /// Changes the subtitles in one go that can be taken back.
  private func change(_ work: (inout SubtitleDocument) -> Void) {
    var changed = document
    work(&changed)
    guard changed.cues != document.cues else { return }
    remember()
    document = changed
  }

  func undo() {
    guard let cues = undone.popLast() else { return }
    redone.append(document.cues)
    typing = nil
    document.cues = cues
  }

  func redo() {
    guard let cues = redone.popLast() else { return }
    undone.append(document.cues)
    typing = nil
    document.cues = cues
  }

  /// A click on the video or in the timeline ends the typing in the list: the keys go back
  /// to the editor, where the space bar plays.
  func leaveText() {
    guard let window = NSApp.keyWindow, window.firstResponder is NSText else { return }
    window.makeFirstResponder(nil)
  }

  /// The pointer takes a subtitle in the timeline: what it does until it lets go is one
  /// change.
  func beginDrag() {
    leaveText()
    remember()
  }

  func endDrag() {
    // Taken and put back where it was: nothing to take back.
    if undone.last == document.cues { undone.removeLast() }
  }

  func move(_ id: SubtitleCue.ID, to start: Double) {
    document.move(id, to: start, duration: duration)
    if let cue = document.cues.first(where: { $0.id == id }) { seek(to: cue.start) }
  }

  func trim(_ id: SubtitleCue.ID, start: Double) {
    document.trim(id, start: start, duration: duration)
    if let cue = document.cues.first(where: { $0.id == id }) { seek(to: cue.start) }
  }

  func trim(_ id: SubtitleCue.ID, end: Double) {
    document.trim(id, end: end, duration: duration)
    // The last picture the subtitle is on.
    if let cue = document.cues.first(where: { $0.id == id }) {
      seek(to: max(cue.start, cue.end - 0.03))
    }
  }

  /// Typing in a subtitle is one change, until another is typed in or a moment passes.
  func setText(_ text: String, of id: SubtitleCue.ID) {
    guard let index = document.cues.firstIndex(where: { $0.id == id }),
      document.cues[index].text != text
    else { return }
    let now = ContinuousClock.now
    if typing?.id != id || typing.map({ $0.at.duration(to: now) > .seconds(2) }) == true {
      remember()
    }
    typing = (id, now)
    document.cues[index].text = text
  }

  /// The subtitle the buttons of the timeline work on: the one taken, or the one on screen.
  var target: SubtitleCue? {
    selection.flatMap { id in document.cues.first { $0.id == id } } ?? shown
  }

  /// True where the subtitle on screen can be cut: not too near one of its ends.
  var canSplit: Bool {
    guard let shown else { return false }
    return time - shown.start >= SubtitleDocument.shortest
      && shown.end - time >= SubtitleDocument.shortest
  }

  /// Cuts the subtitle on screen where the video is.
  func split() {
    guard let shown, canSplit else { return }
    change { selection = $0.split(shown.id, at: time, words: words) }
  }

  var canMerge: Bool {
    guard let target else { return false }
    return document.cues.last?.id != target.id
  }

  /// Makes one subtitle of the one taken and the next.
  func merge() {
    guard let target, canMerge else { return }
    change { $0.merge(target.id) }
    selection = target.id
  }

  var canAdd: Bool {
    stage == .ready && shown == nil && time < duration - SubtitleDocument.shortest
  }

  /// Adds an empty subtitle where the video is.
  func add() {
    guard canAdd else { return }
    change { selection = $0.add(at: time, duration: duration) }
  }

  func remove() {
    guard let target else { return }
    change { $0.remove(target.id) }
    selection = nil
  }

  // MARK: Sound

  /// Reads how loud the video is along its length, for the timeline.
  private func listen(to url: URL) {
    listening?.cancel()
    peaks = []
    loudest = 0
    isReadingSound = true
    listening = Task { [weak self] in
      // A detached task is not cancelled with the one that waits for it: it is told.
      let reading = Task.detached(priority: .utility) { [weak self] in
        guard let reader = try? await AudioFileReader.open(url) else { return }
        let size = Int(AudioFileReader.sampleRate / Self.peakRate)
        var read: [Float] = []
        var (peak, counted) = (Float(0), 0)
        while !Task.isCancelled, let block = try? reader.nextBlock() {
          for sample in block {
            peak = max(peak, abs(sample))
            counted += 1
            if counted == size {
              read.append(peak)
              (peak, counted) = (0, 0)
            }
          }
          // Shown as it comes, half a minute of sound at a time.
          if read.count >= Int(Self.peakRate) * 30 {
            let part = read
            read = []
            await self?.hear(part)
          }
        }
        if !Task.isCancelled { await self?.hear(read) }
      }
      await withTaskCancellationHandler {
        await reading.value
      } onCancel: {
        reading.cancel()
      }
      if !Task.isCancelled { self?.isReadingSound = false }
    }
  }

  private func hear(_ part: [Float]) {
    peaks.append(contentsOf: part)
    // A quiet video still shows its shape: the loudest moment fills the height.
    loudest = max(loudest, part.max() ?? 0)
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

  /// Keeps at once what was waiting to be kept.
  func keepNow() {
    guard keeping != nil else { return }
    keeping?.cancel()
    keeping = nil
    keep()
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

  var hasStartingLook: Bool { document.style == SubtitleStyle() }

  /// The window closes: what was being typed is kept, the video and the export stop.
  func close() {
    isClosed = true
    if keeping != nil { keep() }
    exporting?.cancel()
    listening?.cancel()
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
    guard !SubtitleExporter.isSameFile(url, asset.url) else {
      export = .failed("The video cannot be written over the one it is made from.")
      return
    }
    player.pause()
    isPlaying = false
    export = .running(0)
    let subtitles = document
    let options = exportOptions
    let credit = credit
    exporting = Task {
      let started = ContinuousClock.now
      do {
        try await SubtitleExporter.export(
          asset, subtitles: subtitles, options: options, credit: credit, to: url
        ) {
          done in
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
