import Foundation

/// Words shown together: one transcript line, one subtitle.
public struct Segment: Codable, Sendable, Equatable {
  public var text: String
  public var start: Double
  public var end: Double
  /// Who talks, numbered from 1, when the speakers were told apart.
  public var speaker: Int?

  public init(text: String, start: Double, end: Double, speaker: Int? = nil) {
    self.text = text
    self.start = start
    self.end = end
    self.speaker = speaker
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

  /// Groups words into segments: sentence end, silence, maximum length or duration, change
  /// of speaker.
  public static func segments(from words: [Word], limits: Limits = Limits()) -> [Segment] {
    var segments = ranges(of: words, limits: limits).map { range in
      let (first, last) = (words[range.lowerBound], words[range.upperBound - 1])
      return Segment(
        text: words[range].map(\.text).joined(separator: " "), start: first.start,
        end: max(last.end, first.start), speaker: first.speaker)
    }
    // A subtitle never runs into the next one.
    for index in segments.indices.dropLast() where segments[index].end > segments[index + 1].start {
      segments[index].end = max(segments[index].start, segments[index + 1].start)
    }
    return segments
  }

  /// The words of each segment, as ranges of `words`.
  public static func ranges(of words: [Word], limits: Limits = Limits()) -> [Range<Int>] {
    var ranges: [Range<Int>] = []
    var start = 0
    var length = 0

    for (index, word) in words.enumerated() {
      if index > start {
        let (first, last) = (words[start], words[index - 1])
        if length + word.text.count > limits.maxCharacters
          || word.end - first.start > limits.maxDuration
          || word.start - last.end > limits.maxGap
          || word.speaker != last.speaker
        {
          ranges.append(start..<index)
          start = index
          length = 0
        }
      }
      length += word.text.count + 1
      if let ending = word.text.last, ".?!…".contains(ending) {
        ranges.append(start..<index + 1)
        start = index + 1
        length = 0
      }
    }
    if start < words.count { ranges.append(start..<words.count) }
    return ranges
  }
}
