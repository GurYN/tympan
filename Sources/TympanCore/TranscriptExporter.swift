import Foundation

/// Export formats (F2.5).
public enum ExportFormat: String, Sendable, CaseIterable {
  case txt
  case srt
  case vtt
  case json
}

public enum TranscriptExporter {
  /// Contents of the `.json` file: text, segments, words with start and end.
  struct JSONDocument: Codable {
    var text: String
    var segments: [Segment]
    var words: [Word]
    /// The names given to the speakers, by number; absent when there are none.
    var speakers: [String: String]?
  }

  public static func render(_ transcript: Transcript, as format: ExportFormat) throws -> String {
    switch format {
    case .txt: transcript.text + "\n"
    case .srt: srt(SubtitleSegmenter.segments(from: transcript.words), names: transcript.name)
    case .vtt: vtt(SubtitleSegmenter.segments(from: transcript.words), names: transcript.name)
    case .json: try json(transcript)
    }
  }

  /// A subtitle names its speaker where the speaker changes: "[John] …".
  static func srt(_ segments: [Segment], names: (Int) -> String = { "Speaker \($0)" }) -> String {
    segments.enumerated().map { index, segment in
      let changes = index == 0 || segments[index - 1].speaker != segment.speaker
      let label = changes ? segment.speaker.map { "[\(names($0))] " } ?? "" : ""
      return "\(index + 1)\n"
        + "\(timestamp(segment.start, separator: ",")) --> "
        + "\(timestamp(segment.end, separator: ","))\n"
        + "\(wrap(label + segment.text))\n"
    }.joined(separator: "\n")
  }

  /// Every cue carries its speaker in a voice tag: `<v John>…`.
  static func vtt(_ segments: [Segment], names: (Int) -> String = { "Speaker \($0)" }) -> String {
    let cues = segments.map { segment in
      "\(timestamp(segment.start, separator: ".")) --> "
        + "\(timestamp(segment.end, separator: "."))\n"
        + (segment.speaker.map { "<v \(names($0))>" } ?? "")
        + "\(wrap(segment.text))\n"
    }
    return (["WEBVTT\n"] + cues).joined(separator: "\n")
  }

  static func json(_ transcript: Transcript) throws -> String {
    let document = JSONDocument(
      text: transcript.text, segments: SubtitleSegmenter.segments(from: transcript.words),
      words: transcript.words,
      speakers: transcript.speakers.isEmpty
        ? nil
        : Dictionary(
          uniqueKeysWithValues: transcript.speakers.map { (String($0), transcript.name(of: $0)) }))
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return String(decoding: try encoder.encode(document), as: UTF8.self) + "\n"
  }

  /// `HH:MM:SS,mmm` for .srt, `HH:MM:SS.mmm` for .vtt.
  static func timestamp(_ seconds: Double, separator: String) -> String {
    let total = Int((max(0, seconds) * 1000).rounded())
    let (hours, minutes) = (total / 3_600_000, total / 60_000 % 60)
    let (secs, millis) = (total / 1000 % 60, total % 1000)
    return String(format: "%02d:%02d:%02d%@%03d", hours, minutes, secs, separator, millis)
  }

  /// Splits a text longer than `lineLength` characters into two balanced lines.
  static func wrap(_ text: String, lineLength: Int = 42) -> String {
    guard text.count > lineLength else { return text }
    let middle = text.index(text.startIndex, offsetBy: text.count / 2)
    let before = text[..<middle].lastIndex(of: " ")
    let after = text[middle...].firstIndex(of: " ")
    let cut: String.Index? =
      switch (before, after) {
      case (let before?, let after?):
        text.distance(from: before, to: middle) <= text.distance(from: middle, to: after)
          ? before : after
      case (let before?, nil): before
      case (nil, let after?): after
      case (nil, nil): nil
      }
    guard let cut else { return text }
    return text[..<cut] + "\n" + text[text.index(after: cut)...]
  }
}
