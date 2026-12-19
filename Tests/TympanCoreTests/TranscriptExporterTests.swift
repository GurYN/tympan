import Foundation
import Testing

@testable import TympanCore

@Suite struct TranscriptExporterTests {
  private let transcript = Transcript(
    text: "Hello to all. This is a test.",
    words: [
      Word(text: "Hello", start: 0.4, end: 0.9),
      Word(text: "to", start: 0.95, end: 1.0),
      Word(text: "all.", start: 1.05, end: 1.5),
      Word(text: "This", start: 2.1, end: 2.4),
      Word(text: "is", start: 2.45, end: 2.6),
      Word(text: "a", start: 2.65, end: 2.75),
      Word(text: "test.", start: 2.8, end: 3.3),
    ])

  @Test func formatsTimestamps() {
    #expect(TranscriptExporter.timestamp(0, separator: ",") == "00:00:00,000")
    #expect(TranscriptExporter.timestamp(3725.0415, separator: ",") == "01:02:05,042")
    #expect(TranscriptExporter.timestamp(59.9996, separator: ".") == "00:01:00.000")
  }

  @Test func rendersSRT() throws {
    let expected = """
      1
      00:00:00,400 --> 00:00:01,500
      Hello to all.

      2
      00:00:02,100 --> 00:00:03,300
      This is a test.

      """
    #expect(try TranscriptExporter.render(transcript, as: .srt) == expected)
  }

  @Test func rendersVTT() throws {
    let expected = """
      WEBVTT

      00:00:00.400 --> 00:00:01.500
      Hello to all.

      00:00:02.100 --> 00:00:03.300
      This is a test.

      """
    #expect(try TranscriptExporter.render(transcript, as: .vtt) == expected)
  }

  @Test func rendersTextAndJSON() throws {
    #expect(try TranscriptExporter.render(transcript, as: .txt) == transcript.text + "\n")

    let json = try TranscriptExporter.render(transcript, as: .json)
    let document = try JSONDecoder().decode(
      TranscriptExporter.JSONDocument.self, from: Data(json.utf8))
    #expect(document.text == transcript.text)
    #expect(document.words == transcript.words)
    #expect(document.segments.map(\.text) == ["Hello to all.", "This is a test."])
  }

  @Test func wrapsLongLinesInTwo() {
    let text = "The sun rises over the city and the bakeries open their doors today"
    let lines = TranscriptExporter.wrap(text).split(separator: "\n")
    #expect(lines.count == 2)
    #expect(lines.allSatisfy { $0.count <= 42 })
    #expect(lines.joined(separator: " ") == text)
    #expect(TranscriptExporter.wrap("Short.") == "Short.")
  }

  @Test func segmentsRespectLimits() {
    // A hundred words without punctuation, one every 0.4 s.
    let words = (0..<100).map {
      Word(text: "word\($0)", start: Double($0) * 0.4, end: Double($0) * 0.4 + 0.35)
    }
    let segments = SubtitleSegmenter.segments(from: words)

    #expect(segments.allSatisfy { $0.text.count <= 84 && $0.end - $0.start <= 7 })
    #expect(segments.flatMap { $0.text.split(separator: " ") }.count == 100)
    #expect(zip(segments, segments.dropFirst()).allSatisfy { $0.end <= $1.start })
  }

  @Test func segmentsBreakOnLongPause() {
    let words = [
      Word(text: "before", start: 0, end: 0.5),
      Word(text: "after", start: 3, end: 3.5),
    ]
    #expect(SubtitleSegmenter.segments(from: words).map(\.text) == ["before", "after"])
    #expect(SubtitleSegmenter.segments(from: []).isEmpty)
  }
}
