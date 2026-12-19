import Foundation
import Testing

@testable import TympanCore

/// Test engine: one word per half second of audio received.
struct MetronomeEngine: SpeechEngine {
  let info = EngineInfo(name: "Metronome", languages: [], maxChunkSeconds: 30)

  func transcribe(_ pcm16kMono: [Float]) async throws -> Transcript {
    let duration = Double(pcm16kMono.count) / engineSampleRate
    let words = stride(from: 0.0, to: duration - 0.4, by: 0.5).map {
      Word(text: "m", start: $0, end: $0 + 0.4)
    }
    return Transcript(text: words.map(\.text).joined(separator: " "), words: words)
  }
}

@Suite struct TranscriptAssemblerTests {
  /// Words `w0, w1…` every half second, as seen by a chunk with a slight offset.
  private func words(in range: Range<Double>, chunkStart: Double, jitter: Double) -> Transcript {
    let all = (0..<140).map { index in (index, Double(index) * 0.5) }
    let visible = all.filter { $0.1 >= range.lowerBound && $0.1 + 0.3 <= range.upperBound }
    let words = visible.map { index, time in
      Word(text: "w\(index)", start: time - chunkStart + jitter, end: time - chunkStart + 0.3)
    }
    return Transcript(text: words.map(\.text).joined(separator: " "), words: words)
  }

  @Test func offsetsWordsByChunkStart() {
    var assembler = TranscriptAssembler()
    let first = Transcript(
      text: "a b", words: [Word(text: "a", start: 0, end: 1), Word(text: "b", start: 1, end: 2)])
    let second = Transcript(text: "c", words: [Word(text: "c", start: 0.5, end: 1)])
    assembler.add(first, for: AudioChunk(startSample: 0, samples: []))
    assembler.add(second, for: AudioChunk(startSample: 160_000, samples: []))

    let result = assembler.transcript()
    #expect(result.text == "a b c")
    #expect(result.words.last == Word(text: "c", start: 10.5, end: 11))
  }

  @Test func forcedCutsLoseAndDoubleNoWord() {
    let second = Int(engineSampleRate)
    var assembler = TranscriptAssembler()
    assembler.add(
      words(in: 0..<30, chunkStart: 0, jitter: 0),
      for: AudioChunk(startSample: 0, samples: []))
    assembler.add(
      words(in: 29..<59, chunkStart: 29, jitter: 0.04),
      for: AudioChunk(startSample: 29 * second, samples: [], overlapSamples: second))
    assembler.add(
      words(in: 58..<70, chunkStart: 58, jitter: -0.03),
      for: AudioChunk(startSample: 58 * second, samples: [], overlapSamples: second))

    let texts = assembler.transcript().words.map(\.text)
    #expect(texts == (0..<140).map { "w\($0)" })
  }

  @Test func chunkedTranscriberKeepsWordsInOrder() async throws {
    // 70 s without silence: two forced cuts, one word every half second.
    let transcript = try await ChunkedTranscriber(engine: MetronomeEngine())
      .transcribe(noise(seconds: 70))

    let starts = transcript.words.map(\.start)
    #expect(starts == starts.sorted())
    #expect(zip(starts, starts.dropFirst()).allSatisfy { $1 - $0 > 0.25 })
    #expect(abs(transcript.words.count - 140) <= 2)
  }

  @Test func chunkedTranscriberReportsProgress() async throws {
    let seen = Progress()
    let (stream, continuation) = AsyncStream.makeStream(of: [Float].self)
    for _ in 0..<10 { continuation.yield(speechWithPauses(total: 10, speech: 4.5, pause: 0.5)) }
    continuation.finish()

    _ = try await ChunkedTranscriber(engine: FakeEngine()).transcribe(stream) { seconds in
      seen.record(seconds)
    }
    #expect(seen.values == seen.values.sorted())
    #expect(seen.values.last == 100)
  }
}

final class Progress: @unchecked Sendable {
  private let lock = NSLock()
  private var recorded: [Double] = []

  var values: [Double] { lock.withLock { recorded } }
  func record(_ value: Double) { lock.withLock { recorded.append(value) } }
}
