import Foundation
import Testing

@testable import TympanCore

@Suite struct SentencesTests {
  private func words(_ text: String, every step: Double = 0.4) -> [Word] {
    text.split(separator: " ").enumerated().map { index, word in
      Word(text: String(word), start: Double(index) * step, end: Double(index) * step + 0.3)
    }
  }

  @Test func aSegmentToReadIsAWholeSentence() {
    let spoken = words(
      "Remember to call the plumber tomorrow morning, to book the train tickets for Lyon, "
        + "and to send the minutes of the meeting before Friday. Then rest.")
    // As subtitles the first sentence is cut; to read, it is not.
    #expect(SubtitleSegmenter.segments(from: spoken).count > 2)
    #expect(
      SubtitleSegmenter.segments(from: spoken, limits: .reading).map(\.text.last) == [".", "."])
  }

  @Test func aVeryLongSentenceIsCutAfterAComma() {
    var limits = SubtitleSegmenter.Limits.reading
    limits.maxCharacters = 40
    let spoken = words("one two three four, five six seven eight nine ten eleven twelve")
    let segments = SubtitleSegmenter.segments(from: spoken, limits: limits)
    #expect(segments.first?.text == "one two three four,")
    #expect(segments.flatMap { $0.text.split(separator: " ") }.count == 12)
    #expect(
      SubtitleSegmenter.ranges(of: spoken, limits: limits).map(\.count)
        == segments.map { $0.text.split(separator: " ").count })
  }

  @Test func aSentenceGathersTheSegmentsItWasCutInto() {
    let segments = [
      Segment(text: "Book the tickets for", start: 0, end: 2),
      Segment(text: "Lyon.", start: 2, end: 3),
      Segment(text: "Good.", start: 3, end: 4, speaker: 2),
      Segment(text: "and then", start: 4, end: 5, speaker: 2),
      Segment(text: "we leave", start: 5, end: 6, speaker: 1),
    ]
    let sentences = Sentences.sentences(of: segments)
    #expect(
      sentences.map(\.text) == ["Book the tickets for Lyon.", "Good.", "and then", "we leave"])
    #expect(sentences.map(\.segments) == [0..<2, 2..<3, 3..<4, 4..<5])
    #expect(sentences[0].start == 0 && sentences[0].end == 3)
    #expect(sentences.map(\.speaker) == [nil, 2, 2, 1])
  }

  @Test func speechWithoutPunctuationIsNotOneSentence() {
    let segments = (0..<40).map {
      Segment(
        text: String(repeating: "word ", count: 9) + "word", start: Double($0), end: Double($0) + 1)
    }
    let sentences = Sentences.sentences(of: segments)
    #expect(sentences.count > 1)
    #expect(sentences.allSatisfy { $0.text.count <= Sentences.maxCharacters + 50 })
    #expect(sentences.map(\.segments.count).reduce(0, +) == 40)
    #expect(
      Sentences.sentences(of: [
        Segment(text: "你好。", start: 0, end: 1), Segment(text: "再见", start: 1, end: 2),
      ]).count == 2)
    #expect(
      TranscriptExporter.cues(from: [
        Segment(text: String(repeating: "mot ", count: 60), start: 0, end: 0)
      ]).count == 1)
  }

  @Test func aTranslationKeepsTimesAndSpeakersAndWhatIsNotTranslated() {
    let segments = [
      Segment(text: "Book the tickets for", start: 0, end: 2, speaker: 1),
      Segment(text: "Lyon.", start: 2, end: 3, speaker: 1),
      Segment(text: "Good.", start: 3, end: 4, speaker: 2),
    ]
    let lines = ["Book the tickets for Lyon.": "Réserve les billets pour Lyon."]
    #expect(
      Sentences.translated(segments, lines: lines) == [
        Segment(text: "Réserve les billets pour Lyon.", start: 0, end: 3, speaker: 1),
        Segment(text: "Good.", start: 3, end: 4, speaker: 2),
      ])
    #expect(Sentences.missing(in: segments, lines: lines) == 1)
  }

  @Test func aLongTranslatedSentenceBecomesSeveralSubtitles() throws {
    let text = Array(repeating: "mot", count: 50).joined(separator: " ")
    let cues = TranscriptExporter.cues(from: [Segment(text: text, start: 10, end: 20, speaker: 1)])
    #expect(cues.count == 3)
    #expect(cues.allSatisfy { $0.text.count <= 84 && $0.speaker == 1 })
    #expect(cues.map(\.text).joined(separator: " ") == text)
    #expect(cues.first?.start == 10 && cues.last?.end == 20)
    #expect(zip(cues, cues.dropFirst()).allSatisfy { $0.end == $1.start })
    #expect(
      TranscriptExporter.pieces(of: String(repeating: "字", count: 100), maxCharacters: 84).count
        == 2)

    let translated = [Segment(text: "Bonjour.", start: 0, end: 1, speaker: 1)]
    #expect(
      try TranscriptExporter.render(translated: translated, language: "fr", as: .txt)
        == "Bonjour.\n")
    #expect(
      try TranscriptExporter.render(
        translated: translated, language: "fr", speakerNames: [1: "Anna"], as: .vtt
      ).contains("<v Anna>Bonjour."))
    let json = try TranscriptExporter.render(
      translated: translated, language: "fr", speakerNames: [1: "Anna"], as: .json)
    #expect(json.contains("\"language\" : \"fr\"") && json.contains("\"1\" : \"Anna\""))
  }
}
