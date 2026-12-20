import Testing

@testable import TympanCore

@Suite struct SpeakerAttributionTests {
  private func word(_ text: String, _ start: Double, _ end: Double, _ speaker: Int? = nil) -> Word {
    Word(text: text, start: start, end: end, speaker: speaker)
  }

  @Test func givesEachWordItsSpeaker() {
    let words = [
      word("Hello", 0.0, 0.4), word("there.", 0.5, 0.9), word("Hi!", 1.2, 1.5),
      word("How", 2.1, 2.3), word("are", 2.3, 2.5), word("you?", 2.5, 2.9),
    ]
    let turns = [
      SpeakerTurn(speaker: 1, start: 0, end: 1), SpeakerTurn(speaker: 2, start: 1.1, end: 1.6),
      SpeakerTurn(speaker: 1, start: 2, end: 3),
    ]
    let assigned = SpeakerAttribution.assign(words, turns: turns)
    #expect(assigned.map(\.speaker) == [1, 1, 2, 1, 1, 1])
    #expect(
      SpeakerAttribution.text(of: assigned)
        == "Speaker 1: Hello there.\n\nSpeaker 2: Hi!\n\nSpeaker 1: How are you?")
  }

  @Test func sentenceMostlyOneSpeakersGoesToThatSpeakerWhole() {
    // The turn of speaker 2 starts one word late.
    let words = [
      word("Fine.", 0.0, 0.5), word("Well,", 0.6, 0.9), word("as", 1.0, 1.2),
      word("you", 1.2, 1.4), word("can", 1.4, 1.6), word("see.", 1.6, 2.0),
    ]
    let turns = [
      SpeakerTurn(speaker: 1, start: 0, end: 0.95), SpeakerTurn(speaker: 2, start: 0.95, end: 2),
    ]
    #expect(SpeakerAttribution.assign(words, turns: turns).map(\.speaker) == [1, 2, 2, 2, 2, 2])
  }

  @Test func sentenceSharedEvenlyKeepsItsWords() {
    let words = [
      word("one", 0.0, 0.5), word("two", 0.5, 1.0), word("three", 1.0, 1.5),
      word("four.", 1.5, 2.0),
    ]
    let turns = [
      SpeakerTurn(speaker: 1, start: 0, end: 1), SpeakerTurn(speaker: 2, start: 1, end: 2),
    ]
    #expect(SpeakerAttribution.assign(words, turns: turns).map(\.speaker) == [1, 1, 2, 2])
  }

  @Test func wordAcrossTwoTurnsGoesToTheLargerShare() {
    let turns = [
      SpeakerTurn(speaker: 1, start: 0, end: 1), SpeakerTurn(speaker: 2, start: 1, end: 2),
    ]
    #expect(SpeakerAttribution.speaker(of: word("x", 0.9, 1.3), in: turns) == 2)
    #expect(SpeakerAttribution.speaker(of: word("x", 0.6, 1.1), in: turns) == 1)
  }

  @Test func wordOutsideEveryTurnGoesToTheNearest() {
    let turns = [
      SpeakerTurn(speaker: 1, start: 0, end: 1), SpeakerTurn(speaker: 2, start: 3, end: 4),
    ]
    #expect(SpeakerAttribution.speaker(of: word("x", 1.2, 1.4), in: turns) == 1)
    #expect(SpeakerAttribution.speaker(of: word("x", 2.6, 2.8), in: turns) == 2)
  }

  @Test func noTurnsLeaveTheWordsAsTheyAre() {
    let words = [word("x", 0, 1)]
    #expect(SpeakerAttribution.assign(words, turns: []) == words)
    #expect(SpeakerAttribution.text(of: words) == "x")
  }

  @Test func briefSpeakersAreLeftOutAndTheOthersRenumbered() {
    let turns = [
      SpeakerTurn(speaker: 1, start: 0, end: 2), SpeakerTurn(speaker: 2, start: 2, end: 12),
      SpeakerTurn(speaker: 3, start: 12, end: 30), SpeakerTurn(speaker: 2, start: 30, end: 31),
    ]
    #expect(
      SpeakerAttribution.withoutBriefSpeakers(turns, minimum: 5) == [
        SpeakerTurn(speaker: 1, start: 2, end: 12), SpeakerTurn(speaker: 2, start: 12, end: 30),
        SpeakerTurn(speaker: 1, start: 30, end: 31),
      ])
  }

  @Test func briefSpeakersStayWhenNobodyTalksLonger() {
    let turns = [SpeakerTurn(speaker: 1, start: 0, end: 2)]
    #expect(SpeakerAttribution.withoutBriefSpeakers(turns, minimum: 5) == turns)
  }

  @Test func segmentsStopWhereTheSpeakerChanges() {
    let words = [word("Yes", 0, 0.3, 1), word("no", 0.4, 0.7, 2), word("maybe.", 0.8, 1.2, 2)]
    let segments = SubtitleSegmenter.segments(from: words)
    #expect(segments.map(\.text) == ["Yes", "no maybe."])
    #expect(segments.map(\.speaker) == [1, 2])
  }
}
