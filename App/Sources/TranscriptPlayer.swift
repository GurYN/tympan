import AVFoundation
import Observation
import SwiftUI

/// Plays the recording kept with a transcript, and says where it is: the transcript follows.
@MainActor
@Observable
final class TranscriptPlayer {
  private(set) var isAvailable = false
  private(set) var isPlaying = false
  /// Seconds from the start of the recording.
  private(set) var time: Double = 0
  private(set) var duration: Double = 0
  var rate: Float = 1 {
    didSet { player?.rate = rate }
  }

  @ObservationIgnored private var player: AVAudioPlayer?
  @ObservationIgnored private var ticker: Task<Void, Never>?

  /// Takes the recording of the transcript shown; nil when its sound was not kept.
  func load(_ url: URL?) {
    pause()
    player = url.flatMap { try? AVAudioPlayer(contentsOf: $0) }
    player?.enableRate = true
    player?.rate = rate
    player?.prepareToPlay()
    isAvailable = player != nil
    duration = player?.duration ?? 0
    time = 0
  }

  func toggle() {
    if isPlaying { pause() } else { play() }
  }

  /// Plays from where it is, or from `start`.
  func play(from start: Double? = nil) {
    guard let player else { return }
    if let start { player.currentTime = min(max(0, start), duration) }
    player.play()
    isPlaying = true
    time = player.currentTime
    ticker?.cancel()
    ticker = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(80))
        guard let self, let player = self.player, !Task.isCancelled else { return }
        if player.isPlaying {
          self.time = player.currentTime
        } else {
          // Reached the end.
          self.isPlaying = false
          self.time = 0
          return
        }
      }
    }
  }

  func pause() {
    ticker?.cancel()
    ticker = nil
    player?.pause()
    isPlaying = false
    if let player { time = player.currentTime }
  }

  func seek(to seconds: Double) {
    guard let player else { return }
    player.currentTime = min(max(0, seconds), duration)
    time = player.currentTime
  }
}

/// The bar under a transcript whose sound was kept: play, where it is, how fast.
struct PlayerBar: View {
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
    }
    .padding(.horizontal, 20)
    .frame(height: 52)
    .background(Theme.sidebar.opacity(0.6))
  }

  private static func title(_ rate: Float) -> String {
    rate == rate.rounded() ? "\(Int(rate))×" : "\(rate.formatted())×"
  }
}
