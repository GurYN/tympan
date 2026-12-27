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
    (isAvailable, hasPicture, duration, time) = (false, false, 0, 0)
    guard let url else { return }
    let load = loads
    Task {
      let asset = AVURLAsset(url: url)
      guard (try? await asset.load(.isPlayable)) == true,
        let length = try? await asset.load(.duration).seconds, length.isFinite
      else { return }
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

/// The video of the transcript shown, in a window of its own that can be made as large as
/// wanted: the bar under the transcript still plays it.
struct TranscriptVideoView: View {
  let player: TranscriptPlayer
  @Environment(\.dismissWindow) private var dismissWindow

  var body: some View {
    PlayerPicture(player: player.player)
      .frame(minWidth: 240, minHeight: 135)
      .background(.black)
      .contentShape(Rectangle())
      .onTapGesture { player.toggle() }
      .help("Click to play or pause")
      .accessibilityLabel("Video")
      .preferredColorScheme(.dark)
      .onAppear { player.isShownApart = true }
      .onDisappear { player.isShownApart = false }
      // Another transcript is shown, without a video: nothing is left to show here.
      .onChange(of: player.hasPicture, initial: true) {
        if !player.hasPicture { dismissWindow(id: WindowID.video) }
      }
  }
}
