import Foundation
import Testing

@testable import TympanCore

/// Deterministic noise of amplitude 0.3: "speech" as far as the energy measure goes.
func noise(seconds: Double, seed: UInt64 = 1) -> [Float] {
  var state = seed
  return (0..<Int(seconds * engineSampleRate)).map { _ in
    state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    return (Float(state >> 40) / Float(1 << 24) - 0.5) * 0.6
  }
}

func silence(seconds: Double) -> [Float] {
  [Float](repeating: 0, count: Int(seconds * engineSampleRate))
}

/// Sentences of `speech` seconds separated by `pause` seconds of silence.
func speechWithPauses(total: Double, speech: Double, pause: Double) -> [Float] {
  var samples: [Float] = []
  var seed: UInt64 = 1
  while Double(samples.count) / engineSampleRate < total {
    samples += noise(seconds: speech, seed: seed) + silence(seconds: pause)
    seed += 1
  }
  return Array(samples.prefix(Int(total * engineSampleRate)))
}

func chunks(of samples: [Float], blockSize: Int? = nil) -> [AudioChunk] {
  var chunker = SilenceChunker()
  var result: [AudioChunk] = []
  let step = blockSize ?? max(samples.count, 1)
  var index = 0
  while index < samples.count {
    result += chunker.append(Array(samples[index..<min(index + step, samples.count)]))
    index += step
  }
  return result + chunker.finish()
}

@Suite struct SilenceChunkerTests {
  private let maxSamples = Int(30 * engineSampleRate)

  @Test func cutsAtSilencesWithoutLosingAudio() {
    let samples = speechWithPauses(total: 100, speech: 6.5, pause: 0.5)
    let result = chunks(of: samples)

    #expect(result.count >= 4)
    #expect(result.allSatisfy { $0.samples.count <= maxSamples && $0.overlapSamples == 0 })
    // Chunks follow each other with no gap or repeat and add up to the original audio.
    #expect(result.first?.startSample == 0)
    for (previous, next) in zip(result, result.dropFirst()) {
      #expect(previous.startSample + previous.samples.count == next.startSample)
      // The cut lands in a silence.
      #expect(samples[next.startSample] == 0)
    }
    #expect(result.flatMap(\.samples) == samples)
  }

  @Test func forcesCutWithOverlapWhenThereIsNoSilence() {
    let samples = noise(seconds: 70)
    let result = chunks(of: samples)
    let second = Int(engineSampleRate)

    #expect(result.map(\.startSample) == [0, 29 * second, 58 * second])
    #expect(result.map(\.overlapSamples) == [0, second, second])
    #expect(result.map(\.samples.count) == [30 * second, 30 * second, 12 * second])
    for chunk in result {
      let range = chunk.startSample..<chunk.startSample + chunk.samples.count
      #expect(chunk.samples == Array(samples[range]))
    }
  }

  @Test func streamingGivesTheSameChunksAsOneBlock() {
    let samples = speechWithPauses(total: 75, speech: 4, pause: 0.4) + noise(seconds: 40)
    #expect(chunks(of: samples, blockSize: 4_096) == chunks(of: samples))
  }

  @Test func shortAudioIsOneChunk() {
    let samples = noise(seconds: 4)
    #expect(chunks(of: samples) == [AudioChunk(startSample: 0, samples: samples)])
    #expect(chunks(of: []).isEmpty)
  }

  @Test func exactlyMaxLengthIsNotCut() {
    let samples = noise(seconds: 30)
    #expect(chunks(of: samples).count == 1)
  }

  @Test func prefersSentenceEndsToShortPauses() {
    // Sentence end (0.7 s) at 15 s, breath (0.3 s) at 25 s: the cut goes to the sentence end.
    let samples =
      noise(seconds: 15) + silence(seconds: 0.7) + noise(seconds: 9.3, seed: 2)
      + silence(seconds: 0.3) + noise(seconds: 10, seed: 3)
    let result = chunks(of: samples)

    let cut = Double(result[1].startSample) / engineSampleRate
    #expect(cut > 15 && cut < 15.7)
    #expect(result.flatMap(\.samples) == samples)
  }

  @Test func neverExceedsTheEngineWindow() {
    var chunker = SilenceChunker(configuration: .init(maxChunkSeconds: 8))
    let samples = speechWithPauses(total: 60, speech: 3, pause: 0.3)
    let result = chunker.append(samples) + chunker.finish()
    #expect(result.allSatisfy { $0.samples.count <= Int(8 * engineSampleRate) })
    #expect(result.flatMap(\.samples) == samples)
  }
}
