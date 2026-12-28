import AVFoundation
import Observation
import SwiftUI

/// Plays what a transcript was made from, and says where it is: the transcript follows. That
/// is the video itself when it is still there, with its picture, or else the sound kept
/// with the transcript.
@MainActor
@Observable
final class TranscriptPlayer {
  private(set) var isAvailable = false
  private(set) var isPlaying = false
  /// True when what is played is a video: its picture can be shown.
  private(set) var hasPicture = false
  /// True while the picture is shown in a window of its own, out of the bar.
  var isShownApart = false
  /// The width of the picture over its height.
  private(set) var pictureRatio: CGFloat = 16 / 9
  /// Seconds from the start of the recording.
  private(set) var time: Double = 0
  private(set) var duration: Double = 0
  var rate: Float = 1 {
    didSet {
      player.defaultRate = rate
      if isPlaying { player.rate = rate }
    }
  }

  /// Shows the picture, in a layer.
  @ObservationIgnored let player = AVPlayer()
  @ObservationIgnored private var ticker: Any?
  @ObservationIgnored private var ending: NSObjectProtocol?
  /// Counts what was loaded: a file that takes a while to open may no longer be wanted.
  @ObservationIgnored private var loads = 0

  /// Takes the video or the recording of the transcript shown; nil when it has neither.
  func load(_ url: URL?) {
    pause()
    player.replaceCurrentItem(with: nil)
    loads += 1
    (isAvailable, duration, time) = (false, 0, 0)
    // The picture is said gone only once it is known that what comes has none: its window
    // stays open from one video to the next.
    guard let url else {
      hasPicture = false
      return
    }
    let load = loads
    Task {
      let asset = AVURLAsset(url: url)
      guard (try? await asset.load(.isPlayable)) == true,
        let length = try? await asset.load(.duration).seconds, length.isFinite
      else {
        if load == loads { hasPicture = false }
        return
      }
      let picture = try? await asset.loadTracks(withMediaType: .video).first
      let size = try? await picture?.load(.naturalSize, .preferredTransform)
      guard load == loads else { return }
      let item = AVPlayerItem(asset: asset)
      // A voice played faster or slower keeps its pitch.
      item.audioTimePitchAlgorithm = .timeDomain
      player.replaceCurrentItem(with: item)
      player.defaultRate = rate
      watch(item)
      duration = length
      if let size {
        let shown = size.0.applying(size.1)
        if shown.height != 0 { pictureRatio = abs(shown.width / shown.height) }
      }
      hasPicture = picture != nil
      isAvailable = true
    }
  }

  private func watch(_ item: AVPlayerItem) {
    if ticker == nil {
      ticker = player.addPeriodicTimeObserver(
        forInterval: CMTime(value: 1, timescale: 12), queue: .main
      ) { [weak self] time in
        MainActor.assumeIsolated {
          guard let self, self.isPlaying else { return }
          self.time = time.seconds
        }
      }
    }
    if let ending { NotificationCenter.default.removeObserver(ending) }
    ending = NotificationCenter.default.addObserver(
      forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        // Reached the end: ready to play again from the start.
        self?.isPlaying = false
        self?.time = 0
        self?.player.seek(to: .zero)
      }
    }
  }

  func toggle() {
    if isPlaying { pause() } else { play() }
  }

  /// Plays from where it is, or from `start`.
  func play(from start: Double? = nil) {
    guard isAvailable else { return }
    if let start { seek(to: start) }
    player.rate = rate
    isPlaying = true
  }

  func pause() {
    player.pause()
    isPlaying = false
  }

  func seek(to seconds: Double) {
    guard isAvailable else { return }
    time = min(max(0, seconds), duration)
    player.seek(
      to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero,
      toleranceAfter: .zero)
  }
}

/// The bar under a transcript that can be listened to: play, where it is, how fast, and the
/// picture of a video.
struct PlayerBar: View {
  @Environment(\.openWindow) private var openWindow
  @Environment(\.dismissWindow) private var dismissWindow
  @State private var isOverPicture = false
  let player: TranscriptPlayer

  private static let rates: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

  var body: some View {
    HStack(spacing: 12) {
      Button {
        player.toggle()
      } label: {
        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
          .font(.system(size: 13, weight: .bold))
          .foregroundStyle(.white)
          .frame(width: 32, height: 32)
          .background(Theme.gradient, in: Circle())
      }
      .buttonStyle(.plain)
      .help(player.isPlaying ? "Pause" : "Listen to the recording")

      Text(Formatting.clock(player.time))
        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
        .foregroundStyle(Theme.textSecondary)
        .frame(width: 44, alignment: .trailing)
      Slider(
        value: Binding(get: { player.time }, set: { player.seek(to: $0) }),
        in: 0...max(player.duration, 0.1)
      )
      .controlSize(.small)
      .tint(Theme.accent)
      Text(Formatting.clock(player.duration))
        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
        .foregroundStyle(Theme.textTertiary)
        .frame(width: 44, alignment: .leading)

      Menu {
        ForEach(Self.rates, id: \.self) { rate in
          Button(Self.title(rate)) { player.rate = rate }
        }
      } label: {
        Text(Self.title(player.rate))
          .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
          .frame(width: 44, height: 24)
          .contentShape(Rectangle())
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .menuIndicator(.hidden)
      .foregroundStyle(Theme.textSecondary)
      .fixedSize()
      .help("Playback speed")

      if player.hasPicture {
        // The video, small, at the end of the bar: it plays along.
        let height: CGFloat = 54
        Button {
          if player.isShownApart {
            dismissWindow(id: WindowID.video)
          } else {
            openWindow(id: WindowID.video)
          }
        } label: {
          ZStack {
            if player.isShownApart {
              // The picture is in its window: only its place is left here.
              Color.black
              Image(systemName: "pip.exit")
                .foregroundStyle(Theme.textSecondary)
            } else {
              PlayerPicture(player: player.player)
              if isOverPicture {
                Color.black.opacity(0.55)
                Image(systemName: "pip.enter")
                  .foregroundStyle(.white)
              }
            }
          }
          .font(.system(size: 17, weight: .medium))
          .frame(width: min(max(height * player.pictureRatio, 40), 120), height: height)
          .background(.black)
          .clipShape(RoundedRectangle(cornerRadius: 6))
          .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.stroke))
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isOverPicture = $0 }
        .help(
          player.isShownApart
            ? "Bring the video back here" : "Show the video larger, in a window of its own"
        )
        .accessibilityLabel(player.isShownApart ? "Bring the video back" : "Show the video larger")
      }
    }
    .padding(.horizontal, 20)
    .frame(height: player.hasPicture ? 70 : 52)
    .background(Theme.sidebar.opacity(0.6))
  }

  private static func title(_ rate: Float) -> String {
    rate == rate.rounded() ? "\(Int(rate))×" : "\(rate.formatted())×"
  }
}

/// The video of the transcript shown, out of the bar in a window that is nothing but the
/// picture: it floats over the others, is dragged by the picture and sized by its edges.
/// What it can do shows over the picture under the pointer; the bar still plays it.
struct TranscriptVideoView: View {
  let player: TranscriptPlayer
  @Environment(\.dismissWindow) private var dismissWindow
  @State private var isUnderPointer = false

  var body: some View {
    PlayerPicture(player: player.player)
      .accessibilityLabel("Video")
      .overlay { controls.opacity(isUnderPointer ? 1 : 0) }
      .frame(minWidth: 240, minHeight: 135)
      .background(.black)
      .background(PictureWindow(ratio: player.pictureRatio))
      .ignoresSafeArea()
      .preferredColorScheme(.dark)
      .onHover { isUnderPointer = $0 }
      .animation(.easeOut(duration: 0.15), value: isUnderPointer)
      .onAppear { player.isShownApart = true }
      .onDisappear { player.isShownApart = false }
      // Another transcript is shown, without a video: nothing is left to show here.
      .onChange(of: player.hasPicture, initial: true) {
        if !player.hasPicture { dismissWindow(id: WindowID.video) }
      }
  }

  private var controls: some View {
    ZStack {
      // Darker at the top, where the buttons are.
      LinearGradient(
        colors: [.black.opacity(0.55), .black.opacity(0.15), .black.opacity(0.3)],
        startPoint: .top, endPoint: .bottom
      )
      .allowsHitTesting(false)
      button(player.isPlaying ? "pause.fill" : "play.fill", size: 44) { player.toggle() }
        .help(player.isPlaying ? "Pause" : "Play")
        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
      HStack(spacing: 8) {
        button("xmark", size: 26) { dismissWindow(id: WindowID.video) }
          .help("Close: the video goes back under the transcript")
          .accessibilityLabel("Close the video")
        Spacer()
      }
      .padding(10)
      .frame(maxHeight: .infinity, alignment: .top)
    }
  }

  private func button(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: size * 0.42, weight: .bold))
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .background(.black.opacity(0.55), in: Circle())
        .overlay(Circle().strokeBorder(.white.opacity(0.18)))
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
  }
}

/// Makes the window of the video nothing but its picture: no title bar and no buttons, the
/// shape of the picture whatever its size, over the other windows.
private struct PictureWindow: NSViewRepresentable {
  let ratio: CGFloat

  func makeNSView(context: Context) -> Probe { Probe() }

  func updateNSView(_ view: Probe, context: Context) {
    view.ratio = ratio
    if let window = view.window { view.apply(to: window) }
  }

  final class Probe: NSView {
    var ratio: CGFloat = 16 / 9
    private var shaped: CGFloat = 0

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard let window else { return }
      apply(to: window)
      // SwiftUI finishes setting up the window after this view joins it.
      DispatchQueue.main.async { [weak self] in
        if let window = self?.window { self?.apply(to: window) }
      }
    }

    func apply(to window: NSWindow) {
      window.styleMask.insert(.fullSizeContentView)
      window.titlebarAppearsTransparent = true
      window.titleVisibility = .hidden
      window.toolbar = nil
      for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
        window.standardWindowButton(kind)?.isHidden = true
      }
      window.backgroundColor = .black
      window.isMovableByWindowBackground = true
      window.level = .floating
      window.collectionBehavior.insert(.fullScreenAuxiliary)
      window.contentAspectRatio = NSSize(width: ratio, height: 1)
      // Another video, of another shape: the window takes it, at the same width.
      guard shaped != ratio, ratio > 0 else { return }
      shaped = ratio
      var frame = window.frame
      let height = (frame.width / ratio).rounded()
      frame.origin.y += frame.height - height
      frame.size.height = height
      window.setFrame(frame, display: true)
    }
  }
}
