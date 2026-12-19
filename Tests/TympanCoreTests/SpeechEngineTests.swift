import Foundation
import Testing

@testable import TympanCore

@Suite struct SpeechEngineTests {
  @Test func fakeEngineReturnsFixedText() async throws {
    let engine = FakeEngine(text: "one two three")
    let transcript = try await engine.transcribe([Float](repeating: 0.1, count: 48_000))

    #expect(transcript.text == "one two three")
    #expect(transcript.words.map(\.text) == ["one", "two", "three"])
    #expect(transcript.words.first?.start == 0)
    #expect(transcript.words.last?.end == 3)
  }

  @Test func fakeEngineReturnsNothingForEmptyAudio() async throws {
    let transcript = try await FakeEngine().transcribe([])
    #expect(transcript == .empty)
  }

  @Test func transcriptRoundTripsThroughJSON() throws {
    let transcript = Transcript(
      text: "hello world",
      words: [
        Word(text: "hello", start: 0, end: 0.5),
        Word(text: "world", start: 0.6, end: 1.1),
      ])
    let data = try JSONEncoder().encode(transcript)
    #expect(try JSONDecoder().decode(Transcript.self, from: data) == transcript)
  }
}

@Suite struct ProgressEstimateTests {
  @Test func extrapolatesTheRemainingTime() {
    let estimate = ProgressEstimate(processed: 900, total: 3600, elapsed: 4)
    #expect(estimate.fraction == 0.25)
    #expect(estimate.remainingSeconds == 12)
  }

  @Test func givesNoEstimateTooEarly() {
    #expect(ProgressEstimate(processed: 0, total: 60, elapsed: 3).remainingSeconds == nil)
    #expect(ProgressEstimate(processed: 10, total: 60, elapsed: 0.1).remainingSeconds == nil)
    #expect(ProgressEstimate(processed: 10, total: 0, elapsed: 3).fraction == 0)
  }

  @Test func staysWithinBounds() {
    let estimate = ProgressEstimate(processed: 70, total: 60, elapsed: 2)
    #expect(estimate.fraction == 1)
    #expect(estimate.remainingSeconds == 0)
  }
}
