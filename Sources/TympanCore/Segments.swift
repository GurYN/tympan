import Foundation

/// Words shown together: one transcript line, one subtitle.
public struct Segment: Codable, Sendable, Equatable {
  public var text: String
  public var start: Double
  public var end: Double

  public init(text: String, start: Double, end: Double) {
    self.text = text
    self.start = start
    self.end = end
  }
}

public enum SubtitleSegmenter {
  public struct Limits: Sendable, Equatable {
    /// Two lines of 42 characters.
    public var maxCharacters = 84
    public var maxDuration: Double = 7
    /// A longer silence between two words closes the segment.
    public var maxGap: Double = 1

    public init() {}
  }

  /// Groups words into segments: sentence end, silence, maximum length or duration.
  public static func segments(from words: [Word], limits: Limits = Limits()) -> [Segment] {
    var segments: [Segment] = []
    var current: [Word] = []

    func flush() {
      guard let first = current.first, let last = current.last else { return }
      segments.append(
        Segment(
          text: current.map(\.text).joined(separator: " "), start: first.start,
          end: max(last.end, first.start)))
      current.removeAll(keepingCapacity: true)
    }

    for word in words {
      if let first = current.first, let last = current.last {
        let length = current.reduce(0) { $0 + $1.text.count + 1 } + word.text.count
        if length > limits.maxCharacters
          || word.end - first.start > limits.maxDuration
          || word.start - last.end > limits.maxGap
        {
          flush()
        }
      }
      current.append(word)
      if let ending = word.text.last, ".?!…".contains(ending) { flush() }
    }
    flush()

    // A subtitle never runs into the next one.
    for index in segments.indices.dropLast() where segments[index].end > segments[index + 1].start {
      segments[index].end = max(segments[index].start, segments[index + 1].start)
    }
    return segments
  }
}
