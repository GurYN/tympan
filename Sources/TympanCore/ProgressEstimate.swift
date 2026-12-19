import Foundation

/// How far a transcription is and how long it should still take (F2.3).
public struct ProgressEstimate: Sendable, Equatable {
  /// From 0 to 1.
  public var fraction: Double
  /// Nil until there is enough to extrapolate from.
  public var remainingSeconds: Double?

  /// - Parameters:
  ///   - processed: seconds of audio transcribed so far.
  ///   - total: seconds of audio in the file.
  ///   - elapsed: seconds since the transcription started.
  public init(processed: Double, total: Double, elapsed: Double) {
    guard total > 0 else {
      fraction = 0
      remainingSeconds = nil
      return
    }
    let done = min(max(processed, 0), total)
    fraction = done / total
    // The first chunk includes start-up costs: wait for a little history before estimating.
    if done > 0, elapsed >= 0.5 {
      remainingSeconds = elapsed * (total - done) / done
    } else {
      remainingSeconds = nil
    }
  }
}
