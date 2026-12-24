import Foundation

/// A sentence of a transcript: one segment, or the few a long sentence was cut into.
public struct Sentence: Sendable, Equatable {
  /// The segments it is made of.
  public var segments: Range<Int>
  public var text: String
  public var start: Double
  public var end: Double
  public var speaker: Int?
}

/// A transcript is translated sentence by sentence: half a sentence comes out wrong.
public enum Sentences {
  /// A sentence that never ends is closed at this length.
  static let maxCharacters = 600

  /// Groups segments up to the end of a sentence; a sentence is one speaker's.
  public static func sentences(of segments: [Segment]) -> [Sentence] {
    var sentences: [Sentence] = []
    var first = 0
    var length = 0
    for (index, segment) in segments.enumerated() {
      length += segment.text.count + 1
      let ends = segment.text.isEmpty || SubtitleSegmenter.endsSentence(segment.text)
      let isLast = index == segments.count - 1
      // Speech without punctuation would make one sentence of a whole transcript.
      guard
        ends || isLast || length >= maxCharacters
          || segments[index + 1].speaker != segment.speaker
      else { continue }
      length = 0
      sentences.append(
        Sentence(
          segments: first..<index + 1,
          text: segments[first...index].map(\.text).joined(separator: " "),
          start: segments[first].start, end: max(segment.end, segments[first].start),
          speaker: segment.speaker))
      first = index + 1
    }
    return sentences
  }

  /// The transcript in another language, one segment per sentence. `lines` gives the
  /// translation of a sentence by its text; a sentence without one stays as it was said.
  public static func translated(_ segments: [Segment], lines: [String: String]) -> [Segment] {
    sentences(of: segments).map {
      Segment(text: lines[$0.text] ?? $0.text, start: $0.start, end: $0.end, speaker: $0.speaker)
    }
  }

  /// How many sentences have no translation in `lines`.
  public static func missing(in segments: [Segment], lines: [String: String]) -> Int {
    sentences(of: segments).count { lines[$0.text] == nil }
  }
}
