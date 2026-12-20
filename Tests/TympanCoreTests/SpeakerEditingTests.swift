import Testing

@testable import TympanCore

@Suite struct SpeakerEditingTests {
  private func transcript(_ speakers: [Int?]) -> Transcript {
    let words = speakers.enumerated().map { index, speaker in
      Word(text: "w\(index)", start: Double(index), end: Double(index) + 0.5, speaker: speaker)
    }
    return Transcript(text: words.map(\.text).joined(separator: " "), words: words)
  }

  @Test func namesASpeakerEverywhere() {
    var spoken = transcript([1, 1, 2, 1])
    spoken.renameSpeaker(1, to: "  John ")
    #expect(spoken.name(of: 1) == "John")
    #expect(spoken.name(of: 2) == "Speaker 2")
    #expect(spoken.text == "John: w0 w1\n\nSpeaker 2: w2\n\nJohn: w3")
    #expect(spoken.words.map(\.speaker) == [1, 1, 2, 1])
  }

  @Test func anEmptyNameGivesTheNumberBack() {
    var spoken = transcript([1, 2])
    spoken.renameSpeaker(1, to: "John")
    spoken.renameSpeaker(1, to: " ")
    #expect(spoken.speakerNames.isEmpty)
    #expect(spoken.text == "Speaker 1: w0\n\nSpeaker 2: w1")
  }

  @Test func someoneElseTalksUntilTheSpeakerNextChanges() {
    var spoken = transcript([1, 1, 1, 2, 1])
    spoken.setSpeaker(2, fromWord: 1)
    #expect(spoken.words.map(\.speaker) == [1, 2, 2, 2, 1])
    #expect(spoken.text == "Speaker 1: w0\n\nSpeaker 2: w1 w2 w3\n\nSpeaker 1: w4")
  }

  @Test func aNewSpeakerTakesTheNextNumber() {
    var spoken = transcript([1, 1, 2, 2])
    spoken.setSpeaker(nil, fromWord: 3)
    #expect(spoken.words.map(\.speaker) == [1, 1, 2, 3])
    #expect(spoken.speakers == [1, 2, 3])
  }

  @Test func mergingGivesEverythingToTheOtherSpeaker() {
    var spoken = transcript([1, 2, 3, 2])
    spoken.renameSpeaker(2, to: "Ghost")
    spoken.mergeSpeaker(2, into: 1)
    #expect(spoken.words.map(\.speaker) == [1, 1, 3, 1])
    #expect(spoken.speakerNames.isEmpty)
    #expect(spoken.text == "Speaker 1: w0 w1\n\nSpeaker 3: w2\n\nSpeaker 1: w3")
    #expect(spoken.speakingTime == [1: 1.5, 3: 0.5])
  }

  @Test func aTranscriptWithoutSpeakersGetsTwo() {
    var spoken = transcript([nil, nil, nil])
    spoken.setSpeaker(nil, fromWord: 2)
    #expect(spoken.words.map(\.speaker) == [1, 1, 2])
    #expect(spoken.text == "Speaker 1: w0 w1\n\nSpeaker 2: w2")
  }

  @Test func aWordThatDoesNotExistChangesNothing() {
    var spoken = transcript([nil, nil])
    let before = spoken
    spoken.setSpeaker(nil, fromWord: 5)
    #expect(spoken == before)
  }

  @Test func rangesMatchTheSegments() {
    let words = [
      Word(text: "Yes.", start: 0, end: 0.3, speaker: 1),
      Word(text: "no", start: 0.4, end: 0.7, speaker: 2),
      Word(text: "maybe.", start: 0.8, end: 1.2, speaker: 2),
      Word(text: "later", start: 5, end: 5.4, speaker: 2),
    ]
    #expect(SubtitleSegmenter.ranges(of: words) == [0..<1, 1..<3, 3..<4])
    #expect(
      SubtitleSegmenter.segments(from: words).map(\.text) == ["Yes.", "no maybe.", "later"])
  }

  @Test func exportsNameTheSpeakers() throws {
    var spoken = Transcript(
      text: "",
      words: [
        Word(text: "Hello.", start: 0, end: 0.5, speaker: 1),
        Word(text: "Hi.", start: 1, end: 1.5, speaker: 2),
      ])
    spoken.renameSpeaker(1, to: "John")
    #expect(
      try TranscriptExporter.render(spoken, as: .srt)
        == "1\n00:00:00,000 --> 00:00:00,500\n[John] Hello.\n\n"
        + "2\n00:00:01,000 --> 00:00:01,500\n[Speaker 2] Hi.\n")
    #expect(
      try TranscriptExporter.render(spoken, as: .vtt)
        == "WEBVTT\n\n00:00:00.000 --> 00:00:00.500\n<v John>Hello.\n\n"
        + "00:00:01.000 --> 00:00:01.500\n<v Speaker 2>Hi.\n")
    #expect(try TranscriptExporter.render(spoken, as: .txt) == "John: Hello.\n\nSpeaker 2: Hi.\n")
    let json = try TranscriptExporter.render(spoken, as: .json)
    #expect(json.contains("\"1\" : \"John\""))
    #expect(json.contains("\"2\" : \"Speaker 2\""))
  }
}

@Suite struct SpeakerEditingCleanupTests {
  private func transcript(_ speakers: [Int]) -> Transcript {
    let words = speakers.enumerated().map { index, speaker in
      Word(text: "w\(index)", start: Double(index), end: Double(index) + 0.5, speaker: speaker)
    }
    return Transcript(text: SpeakerAttribution.text(of: words), words: words)
  }

  @Test func aNewSpeakerDoesNotInheritTheNameOfOneWhoIsGone() {
    var edited = transcript([1, 1, 2, 2, 1])
    edited.renameSpeaker(2, to: "Bob")
    // Bob's only passage goes to speaker 1, then someone new talks.
    edited.setSpeaker(1, fromWord: 2)
    #expect(edited.speakerNames.isEmpty)
    edited.setSpeaker(nil, fromWord: 4)
    #expect(edited.name(of: 2) == "Speaker 2")
  }

  @Test func aSingleUnnamedSpeakerLeftIsNotLabelled() {
    var edited = transcript([1, 1, 2])
    edited.mergeSpeaker(2, into: 1)
    #expect(edited.speakers.isEmpty)
    #expect(edited.text == "w0 w1 w2")
  }

  @Test func aSingleNamedSpeakerKeepsTheirName() {
    var edited = transcript([1, 1, 2])
    edited.renameSpeaker(1, to: "Ann")
    edited.mergeSpeaker(2, into: 1)
    #expect(edited.text == "Ann: w0 w1 w2")
  }
}
