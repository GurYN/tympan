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

  /// Contents of the `.json` file of a translation: it has no word timings.
  struct TranslatedDocument: Codable {
    var language: String
    var text: String
    var segments: [Segment]
    var speakers: [String: String]?
  }

  /// Renders a translation: the segments of `Sentences.translated`, in the language named.
  public static func render(
    translated segments: [Segment], language: String, speakerNames: [Int: String] = [:],
    as format: ExportFormat
  ) throws -> String {
    let names: (Int) -> String = { speakerNames[$0] ?? "Speaker \($0)" }
    let text = segments.map(\.text).joined(separator: " ")
    switch format {
    case .txt: return text + "\n"
    case .srt: return srt(cues(from: segments), names: names)
    case .vtt: return vtt(cues(from: segments), names: names)
    case .json:
      let speakers = Set(segments.compactMap(\.speaker))
      let document = TranslatedDocument(
        language: language, text: text, segments: segments,
        speakers: speakers.isEmpty
          ? nil : Dictionary(uniqueKeysWithValues: speakers.map { (String($0), names($0)) }))
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      return String(decoding: try encoder.encode(document), as: UTF8.self) + "\n"
    }
  }

  /// Cuts sentences into subtitles of two lines at most. A translation has no word timings:
  /// each piece takes a share of the sentence's time in proportion to its length.
  static func cues(from segments: [Segment], maxCharacters: Int = 84) -> [Segment] {
    segments.flatMap { segment -> [Segment] in
      let pieces = pieces(of: segment.text, maxCharacters: maxCharacters)
      // Without a duration there is no time to share out.
      guard pieces.count > 1, segment.end > segment.start else { return [segment] }
      let total = Double(pieces.reduce(0) { $0 + $1.count })
      var done = 0.0
      return pieces.map { piece in
        let start = segment.start + (segment.end - segment.start) * done / total
        done += Double(piece.count)
        let end = segment.start + (segment.end - segment.start) * done / total
        return Segment(text: piece, start: start, end: end, speaker: segment.speaker)
      }
    }
  }

  /// The text in pieces of `maxCharacters` at most, cut between words where there are any.
  static func pieces(of text: String, maxCharacters: Int) -> [String] {
    guard text.count > maxCharacters else { return [text] }
    var pieces: [String] = []
    var current = ""
    for word in text.split(separator: " ") {
      if !current.isEmpty, current.count + 1 + word.count > maxCharacters {
        pieces.append(current)
        current = ""
      }
      current += current.isEmpty ? String(word) : " " + word
      // A language written without spaces, or one very long word.
      while current.count > maxCharacters {
        pieces.append(String(current.prefix(maxCharacters)))
        current = String(current.dropFirst(maxCharacters))
      }
    }
    if !current.isEmpty { pieces.append(current) }
    return pieces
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
