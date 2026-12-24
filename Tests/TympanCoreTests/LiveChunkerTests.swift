import Foundation
import Testing

@testable import TympanCore

@Suite struct LiveChunkerTests {
  private func tone(_ seconds: Double, amplitude: Float = 0.3) -> [Float] {
    (0..<Int(seconds * 16_000)).map { amplitude * sin(Float($0) * 0.2) }
  }
  private func silence(_ seconds: Double) -> [Float] {
    [Float](repeating: 0, count: Int(seconds * 16_000))
  }
  /// Feeds the audio a tenth of a second at a time, as a capture does.
  private func chunks(_ audio: [Float], with chunker: inout LiveChunker) -> [LiveChunk] {
    var found: [LiveChunk] = []
    for start in stride(from: 0, to: audio.count, by: 1600) {
      found += chunker.append(Array(audio[start..<min(start + 1600, audio.count)]))
    }
    return found
  }
  private func seconds(_ chunk: LiveChunk) -> Double { Double(chunk.chunk.samples.count) / 16_000 }

  @Test func anUtteranceIsCutAsSoonAsTheSpeakerPauses() {
    var chunker = LiveChunker()
    let audio = silence(1) + tone(0.8) + silence(1) + tone(0.7) + silence(1)
    let found = chunks(audio, with: &chunker)
    #expect(found.count == 2)
    #expect(found.allSatisfy { $0.endsAtPause && !$0.chunk.samples.isEmpty })
    // The speech and a little silence around it, not the second of silence.
    #expect(abs(seconds(found[0]) - 1.2) < 0.15)
    #expect(abs(seconds(found[1]) - 1.1) < 0.15)
    #expect(abs(Double(found[0].chunk.startSample) / 16_000 - 0.8) < 0.1)
    #expect(abs(Double(found[1].chunk.startSample) / 16_000 - 2.6) < 0.1)
    #expect(chunker.finish().isEmpty)
  }

  @Test func theChunkComesHalfASecondAfterTheLastWord() {
    var chunker = LiveChunker()
    #expect(chunks(silence(0.5) + tone(0.8) + silence(0.3), with: &chunker).isEmpty)
    #expect(chunker.append(silence(0.1)).count == 1)
  }

  @Test func aBreathThatGoesOnIsAPause() {
    var chunker = LiveChunker()
    // Three seconds of speech: cut at the first breath, without waiting to know more.
    let first = chunks(tone(3) + silence(0.2), with: &chunker)
    #expect(first.count == 1)
    #expect(first.first?.endsAtPause == false)
    // The silence goes on: the sentence was over, and that is said without a sound.
    let then = chunks(silence(0.4), with: &chunker)
    #expect(then.count == 1)
    #expect(then.first?.chunk.samples.isEmpty == true)
    #expect(then.first?.endsAtPause == true)
    #expect(chunks(silence(3), with: &chunker).isEmpty)

    // Speech that takes up again after the breath says nothing of the kind.
    #expect(chunks(tone(3) + silence(0.2), with: &chunker).count == 1)
    #expect(chunks(tone(1) + silence(1), with: &chunker).allSatisfy { !$0.chunk.samples.isEmpty })
  }

  @Test func speechWithoutAPauseIsCutAtTheLimit() {
    var chunker = LiveChunker(configuration: .init(maxChunkSeconds: 4))
    let found = chunks(tone(9), with: &chunker)
    #expect(found.count == 2)
    #expect(found.allSatisfy { !$0.endsAtPause && abs(seconds($0) - 4) < 0.1 })
    let rest = chunker.finish()
    #expect(rest.count == 1)
    #expect(rest.first?.endsAtPause == true)
    // Nothing is lost and nothing is said twice.
    #expect((found + rest).map(\.chunk.samples.count).reduce(0, +) == 9 * 16_000)
  }

  @Test func aBreathIsEnoughOnceSpeechRunsOn() {
    var chunker = LiveChunker()
    // A breath too early is not a cut; the one after a second and a half is.
    let audio = tone(0.8) + silence(0.2) + tone(1.5) + silence(0.2) + tone(1)
    let found = chunks(audio, with: &chunker)
    #expect(found.count == 1)
    #expect(found.first.map { abs(seconds($0) - 2.6) < 0.15 } == true)
    #expect(found.first?.endsAtPause == false)
  }

  @Test func withoutABreathTheLimitIsFourSeconds() {
    var chunker = LiveChunker()
    let found = chunks(tone(9), with: &chunker)
    #expect(found.count == 2)
    #expect(found.allSatisfy { abs(seconds($0) - 4) < 0.1 })
  }

  @Test func silenceAndClicksNeverReachTheEngine() {
    var chunker = LiveChunker()
    #expect(chunks(silence(20), with: &chunker).isEmpty)
    #expect(chunks(tone(0.1) + silence(2), with: &chunker).isEmpty)
    #expect(chunker.finish().isEmpty)
    // Speech is still heard afterwards, at its place in the stream.
    let found = chunks(tone(1) + silence(1), with: &chunker)
    #expect(found.count == 1)
    let start = Double(found[0].chunk.startSample) / 16_000
    // The stream was ended and started again: no silence is left before the speech.
    #expect(abs(start - 22.1) < 0.05, "starts at \(start)")
  }

  @Test func quietSpeechAfterLoudSpeechIsStillHeard() {
    var chunker = LiveChunker()
    let audio = tone(1, amplitude: 0.5) + silence(1) + tone(1, amplitude: 0.1) + silence(1)
    #expect(chunks(audio, with: &chunker).filter { !$0.chunk.samples.isEmpty }.count == 2)
  }

  @Test func sentencesWaitForTheirEnd() {
    var sentences = LiveSentences()
    #expect(sentences.add("Hello everyone. Today we", endsAtPause: false) == ["Hello everyone."])
    #expect(
      sentences.add("talk about the plan. And", endsAtPause: false)
        == ["Today we talk about the plan."])
    #expect(sentences.add("then lunch", endsAtPause: true) == ["And then lunch"])
    #expect(sentences.add("", endsAtPause: true).isEmpty)
    // The full stop of a piece cut for its length is the engine's, not the speaker's.
    #expect(sentences.add("First we look at the week.", endsAtPause: false).isEmpty)
    #expect(
      sentences.add("the month and the year. Any questions?", endsAtPause: false)
        == ["First we look at the week the month and the year.", "Any questions?"])
    #expect(sentences.add("One more", endsAtPause: false).isEmpty)
    #expect(sentences.pending == "One more")
    // A capital at the start of a piece is the engine's, in the middle of a sentence.
    #expect(sentences.add("Thing about Paris and I", endsAtPause: false).isEmpty)
    #expect(sentences.add("I'm glad", endsAtPause: false).isEmpty)
    #expect(sentences.add("C'est vrai, and", endsAtPause: false).isEmpty)
    #expect(
      sentences.add("NASA agrees.", endsAtPause: true)
        == ["One more thing about Paris and I I'm glad c'est vrai, and NASA agrees."])
    #expect(sentences.pending.isEmpty)
    #expect(sentences.add("One more", endsAtPause: false).isEmpty)
    #expect(sentences.finish() == ["One more"])
    #expect(sentences.finish().isEmpty)
  }

  @Test func aSentenceThatNeverEndsIsShownAnyway() {
    var sentences = LiveSentences()
    let found = sentences.add(String(repeating: "word ", count: 120), endsAtPause: false)
    #expect(found.count >= 2)
    #expect(found.allSatisfy { $0.count <= LiveSentences.maxCharacters + 5 })
  }
}
