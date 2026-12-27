import Foundation
import Testing

@testable import TympanCore

@Suite struct SubtitlesTests {
  @Test func aTranscriptStartsWithOneSubtitleASentence() {
    let words = [
      Word(text: "Good", start: 0.2, end: 0.5, speaker: 1),
      Word(text: "morning.", start: 0.5, end: 1.1, speaker: 1),
      Word(text: "Hello", start: 2, end: 2.4, speaker: 2),
      Word(text: "there.", start: 2.4, end: 3, speaker: 2),
    ]
    let document = SubtitleDocument(
      transcript: Transcript(text: "Good morning. Hello there.", words: words))

    #expect(document.cues.map(\.text) == ["Good morning.", "Hello there."])
    #expect(document.cues.map(\.start) == [0.2, 2])
    #expect(document.cues.map(\.end) == [1.1, 3])
    #expect(document.cues.map(\.speaker) == [1, 2])
  }

  @Test func aLongSentenceIsSharedOutWithoutLeavingAWordAlone() {
    let text =
      "First, we will look at the dashboard, which gives you a summary of your sales for "
      + "the week, the month and the year, and then we will see how to export the figures "
      + "to a spreadsheet without leaving the application."
    let words = text.split(separator: " ").enumerated().map { index, word in
      Word(text: String(word), start: Double(index) * 0.3, end: Double(index) * 0.3 + 0.25)
    }
    let document = SubtitleDocument(transcript: Transcript(text: text, words: words))

    #expect(
      document.cues.map(\.text) == [
        "First, we will look at the dashboard,",
        "which gives you a summary of your sales for the week, the month and the year,",
        "and then we will see how to export the figures",
        "to a spreadsheet without leaving the application.",
      ])
    #expect(document.cues.allSatisfy { $0.text.count <= 84 })
    // Nothing is lost, and each subtitle starts where the one before ends or later.
    #expect(document.cues.map(\.text).joined(separator: " ") == text)
    #expect(zip(document.cues, document.cues.dropFirst()).allSatisfy { $0.end <= $1.start })
  }

  @Test func speechWithoutPunctuationIsCutIntoSubtitlesThatFit() {
    let words = (0..<60).map { Word(text: "word\($0)", start: Double($0), end: Double($0) + 0.5) }
    // A second apart is a silence: closer, so that it is one long sentence.
    let close = words.map { Word(text: $0.text, start: $0.start / 4, end: $0.start / 4 + 0.2) }
    let document = SubtitleDocument(transcript: Transcript(text: "", words: close))

    #expect(document.cues.count > 1)
    #expect(document.cues.allSatisfy { $0.text.count <= 84 })
    #expect(document.cues.flatMap { $0.text.split(separator: " ") }.count == 60)
  }

  @Test func aSentenceTooLongForOneSubtitleIsCutAfterAComma() {
    let text =
      "First we will look at the dashboard, which gives you a summary of your sales for "
      + "the week and the month."
    let words = text.split(separator: " ").enumerated().map { index, word in
      Word(text: String(word), start: Double(index) * 0.3, end: Double(index) * 0.3 + 0.25)
    }
    let document = SubtitleDocument(transcript: Transcript(text: text, words: words))

    #expect(
      document.cues.map(\.text) == [
        "First we will look at the dashboard,",
        "which gives you a summary of your sales for the week and the month.",
      ])
  }

  @Test func theSubtitleShownIsTheOneThatStartedAndHasNotEnded() {
    let document = SubtitleDocument(cues: [
      SubtitleCue(text: "One", start: 1, end: 2),
      SubtitleCue(text: "Two", start: 2, end: 3),
      SubtitleCue(text: "Three", start: 5, end: 6),
    ])

    #expect(document.cue(at: 0.5) == nil)
    #expect(document.cue(at: 1)?.text == "One")
    #expect(document.cue(at: 1.99)?.text == "One")
    #expect(document.cue(at: 2)?.text == "Two")
    // Between two subtitles nothing is shown.
    #expect(document.cue(at: 4) == nil)
    #expect(document.cue(at: 5.5)?.text == "Three")
    #expect(document.cue(at: 6) == nil)
    #expect(SubtitleDocument(cues: []).cue(at: 1) == nil)
  }

  @Test func aStyleFromAnEarlierVersionKeepsTheDefaultsOfWhatItLacks() throws {
    let old = Data(#"{"fontSize": 0.08, "background": "band", "later": true}"#.utf8)
    let style = try JSONDecoder().decode(SubtitleStyle.self, from: old)

    var expected = SubtitleStyle()
    expected.fontSize = 0.08
    expected.background = .band
    #expect(style == expected)
  }

  @Test func aDocumentComesBackAsItWasKept() throws {
    var document = SubtitleDocument(cues: [SubtitleCue(text: "One", start: 1, end: 2, speaker: 2)])
    document.style.backgroundBlur = 0.4
    document.style.textColor = SubtitleColor(red: 1, green: 0.8, blue: 0)
    let kept = try JSONEncoder().encode(document)

    #expect(try JSONDecoder().decode(SubtitleDocument.self, from: kept) == document)
  }
}
