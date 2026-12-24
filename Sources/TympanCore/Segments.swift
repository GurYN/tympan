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
  /// The characters a sentence ends with.
  static let sentenceEnds: Set<Character> = [".", "?", "!", "…", "。", "？", "！"]

  /// True for a text that ends a sentence, also behind a closing quote or bracket.
  static func endsSentence(_ text: some StringProtocol) -> Bool {
    let closing: Set<Character> = ["\"", "'", "”", "’", "»", ")", "]", " ", "\u{A0}", "\u{202F}"]
    guard let last = text.last(where: { !closing.contains($0) }) else { return false }
    return sentenceEnds.contains(last)
  }

  public struct Limits: Sendable, Equatable {
    /// Two lines of 42 characters.
    public var maxCharacters = 84
    public var maxDuration: Double = 7
    /// A longer silence between two words closes the segment.
    public var maxGap: Double = 1
    /// A segment that grew too long is closed after its last comma rather than at the word
    /// that no longer fits.
    public var breaksAtClause = false

    public init() {}

    /// For reading rather than subtitling: a segment is a sentence, cut only when it runs
    /// very long or the speaker stops for a while.
    public static var reading: Limits {
      var limits = Limits()
      limits.maxCharacters = 300
      limits.maxDuration = 45
      limits.maxGap = 3
      limits.breaksAtClause = true
      return limits
    }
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
        if word.start - last.end > limits.maxGap || word.speaker != last.speaker {
          ranges.append(start..<index)
          start = index
          length = 0
        } else if length + word.text.count > limits.maxCharacters
          || word.end - first.start > limits.maxDuration
        {
          let clause =
            limits.breaksAtClause
            ? (start..<index).last { words[$0].text.last.map(",;:".contains) ?? false } : nil
          let cut = clause.map { $0 + 1 } ?? index
          ranges.append(start..<cut)
          start = cut
          length = words[cut..<index].reduce(0) { $0 + $1.text.count + 1 }
        }
      }
      length += word.text.count + 1
      if endsSentence(word.text) {
        ranges.append(start..<index + 1)
        start = index + 1
        length = 0
      }
    }
    if start < words.count { ranges.append(start..<words.count) }
    return ranges
  }
}
