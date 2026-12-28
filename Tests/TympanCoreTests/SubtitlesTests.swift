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

  @Test func eachLanguageKeepsItsOwnSubtitles() {
    var document = SubtitleDocument(cues: [SubtitleCue(text: "Good day.", start: 0, end: 1)])
    let french = [SubtitleCue(text: "Bonjour.", start: 0, end: 1)]

    document.show("fr") { french }
    #expect(document.language == "fr")
    #expect(document.cues == french)

    // What was changed in one language is found again when coming back to it.
    document.cues[0].text = "Bonne journée."
    document.show(nil) { [] }
    #expect(document.language == nil)
    #expect(document.cues.map(\.text) == ["Good day."])
    document.show("fr") { french }
    #expect(document.cues.map(\.text) == ["Bonne journée."])

    // The same language again changes nothing.
    document.show("fr") { [] }
    #expect(document.cues.map(\.text) == ["Bonne journée."])
  }

  @Test func aTranslatedSentenceTooLongIsSharedOutWithItsTime() {
    let long =
      "Nous allons d'abord regarder le tableau de bord, qui vous donne un résumé de vos "
      + "ventes pour la semaine, le mois et l'année."
    let cues = SubtitleDocument.cues(translated: [
      Segment(text: "Bonjour.", start: 0, end: 1, speaker: 2),
      Segment(text: long, start: 2, end: 12, speaker: 1),
    ])

    #expect(cues.first?.text == "Bonjour.")
    #expect(cues.first?.speaker == 2)
    #expect(cues.count == 3)
    #expect(cues.dropFirst().map(\.text).joined(separator: " ") == long)
    #expect(cues.allSatisfy { $0.text.count <= 84 })
    #expect(cues[1].start == 2)
    #expect(cues[2].end == 12)
    #expect(cues[1].end == cues[2].start)
    #expect(cues[1].end > 4 && cues[1].end < 10)
  }

  @Test func aSubtitleNamesWhoTalksWhereTheSpeakerChanges() {
    var document = SubtitleDocument(cues: [
      SubtitleCue(text: "Hello.", start: 0, end: 1, speaker: 1),
      SubtitleCue(text: "How are you?", start: 1, end: 2, speaker: 1),
      SubtitleCue(text: "Fine.", start: 2, end: 3, speaker: 2),
      SubtitleCue(text: "Nobody.", start: 3, end: 4),
    ])
    document.speakerNames = [1: "Ann"]
    #expect(document.cues.map(document.written) == ["Hello.", "How are you?", "Fine.", "Nobody."])
    #expect(document.textColor(of: document.cues[2]) == .white)

    document.style.speakers = .name
    #expect(
      document.cues.map(document.written)
        == ["Ann: Hello.", "How are you?", "Speaker 2: Fine.", "Nobody."])

    document.style.speakers = .color
    #expect(document.cues.map(document.written) == ["Hello.", "How are you?", "Fine.", "Nobody."])
    #expect(document.textColor(of: document.cues[0]) == SubtitleStyle.color(of: 1))
    #expect(document.textColor(of: document.cues[2]) == SubtitleStyle.color(of: 2))
    #expect(document.textColor(of: document.cues[3]) == .white)

    // A color chosen for a speaker takes the place of the one of their turn.
    let red = SubtitleColor(red: 1, green: 0, blue: 0)
    document.speakerColors[2] = red
    #expect(document.textColor(of: document.cues[2]) == red)
    #expect(document.textColor(of: document.cues[0]) == SubtitleStyle.color(of: 1))
  }

  @Test func subtitlesKeptByAnEarlierVersionAreAsItWasSaid() throws {
    let old = Data(#"{"cues": [], "style": {}}"#.utf8)
    let document = try JSONDecoder().decode(SubtitleDocument.self, from: old)
    #expect(document.language == nil)
    #expect(document.others.isEmpty)
    #expect(document.speakerNames.isEmpty)
    #expect(document.speakerColors.isEmpty)
    #expect(document.picture == PictureAdjustment())
  }

  @Test func aDocumentComesBackAsItWasKept() throws {
    var document = SubtitleDocument(cues: [SubtitleCue(text: "One", start: 1, end: 2, speaker: 2)])
    document.style.backgroundBlur = 0.4
    document.style.textColor = SubtitleColor(red: 1, green: 0.8, blue: 0)
    document.style.speakers = .name
    document.speakerNames = [2: "Ann"]
    document.speakerColors = [2: SubtitleColor(red: 1, green: 0, blue: 0)]
    document.show("fr") { [SubtitleCue(text: "Un", start: 1, end: 2)] }
    let kept = try JSONEncoder().encode(document)

    #expect(try JSONDecoder().decode(SubtitleDocument.self, from: kept) == document)
  }

  @Test func subtitlesWithADamagedValueKeepTheirCues() throws {
    let kept = """
      {"cues": [{"id": "\(UUID().uuidString)", "text": "Hello", "start": 0, "end": 1}],
       "picture": {"brightness": "a lot", "contrast": 0.5}, "language": 3,
       "speakerNames": "nobody"}
      """
    let document = try JSONDecoder().decode(SubtitleDocument.self, from: Data(kept.utf8))
    #expect(document.cues.map(\.text) == ["Hello"])
    #expect(document.picture.brightness == 0)
    #expect(document.picture.contrast == 0.5)
    #expect(document.language == nil)
    #expect(document.speakerNames.isEmpty)
  }
}
