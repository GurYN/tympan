import Accelerate
import Foundation

/// A piece of live audio ready for the engine.
public struct LiveChunk: Sendable, Equatable {
  public var chunk: AudioChunk
  /// True when the chunk ends where the speaker paused; false when it was cut for its length,
  /// in which case the sentence may go on in the next one.
  public var endsAtPause: Bool
}

/// Cuts a 16 kHz mono PCM stream into chunks as soon as the speaker pauses, to transcribe
/// what was just said rather than wait for a long chunk to fill.
///
/// Silence is not sent to the engine: it is dropped before and after speech.
public struct LiveChunker: Sendable {
  public struct Configuration: Sendable, Equatable {
    /// A chunk is cut at this length even when the speaker has not paused.
    public var maxChunkSeconds: Double = 8
    /// The silence that ends a chunk.
    public var pauseSeconds: Double = 0.5
    /// Less speech than this is noise, not an utterance.
    public var minSpeechSeconds: Double = 0.25
    /// Silence kept around speech.
    public var padSeconds: Double = 0.2
    /// Step of the energy measure.
    public var blockSeconds: Double = 0.05
    /// A block is silent below `max(noiseFloor, relativeThreshold × loudest block so far)`.
    public var noiseFloor: Float = 0.004
    public var relativeThreshold: Float = 0.12
    public var sampleRate: Double = engineSampleRate

    public init() {}

    public init(maxChunkSeconds: Double) {
      self.maxChunkSeconds = maxChunkSeconds
    }
  }

  public let configuration: Configuration
  private var buffer: [Float] = []
  private var bufferStart = 0
  /// The loudest block heard, fading slowly: a room that gets quieter is followed.
  private var peak: Float = 0

  private var block: Int { max(1, Int(configuration.blockSeconds * configuration.sampleRate)) }
  private func blocks(in seconds: Double) -> Int {
    max(1, Int((seconds / configuration.blockSeconds).rounded()))
  }

  public init(configuration: Configuration = Configuration()) {
    self.configuration = configuration
  }

  /// Appends audio and returns the chunks it completes.
  public mutating func append(_ samples: [Float]) -> [LiveChunk] {
    buffer.append(contentsOf: samples)
    var chunks: [LiveChunk] = []
    while let chunk = next(atEnd: false) { chunks.append(chunk) }
    return chunks
  }

  /// Returns what was being said when the stream ended.
  public mutating func finish() -> [LiveChunk] {
    var chunks: [LiveChunk] = []
    while let chunk = next(atEnd: true) { chunks.append(chunk) }
    bufferStart += buffer.count
    buffer.removeAll()
    return chunks
  }

  private mutating func next(atEnd: Bool) -> LiveChunk? {
    let block = block
    let count = buffer.count / block
    guard count > 0 else { return nil }
    var energies = [Float](repeating: 0, count: count)
    buffer.withUnsafeBufferPointer { pointer in
      guard let base = pointer.baseAddress else { return }
      for index in 0..<count {
        vDSP_rmsqv(base + index * block, 1, &energies[index], vDSP_Length(block))
      }
    }
    for energy in energies { peak = max(peak * 0.9995, energy) }
    let threshold = max(configuration.noiseFloor, configuration.relativeThreshold * peak)
    let pad = blocks(in: configuration.padSeconds)

    guard let first = energies.firstIndex(where: { $0 >= threshold }),
      let last = energies.lastIndex(where: { $0 >= threshold })
    else {
      // Nothing but silence: only the end of it is kept, in case speech starts in it.
      drop(max(0, count - pad) * block)
      return nil
    }
    // The silence before speech goes.
    let lead = max(0, first - pad)
    if lead > 0 {
      drop(lead * block)
      return next(atEnd: atEnd)
    }

    let spoken = energies[first...last].filter { $0 >= threshold }.count
    let trailing = count - 1 - last
    if trailing >= blocks(in: configuration.pauseSeconds) || atEnd {
      let end = min(count, last + 1 + min(pad, trailing))
      guard spoken >= blocks(in: configuration.minSpeechSeconds) else {
        // A click, a cough: not worth the engine.
        drop(end * block)
        return atEnd ? nil : next(atEnd: atEnd)
      }
      return take(end * block, endsAtPause: true)
    }

    let limit = blocks(in: configuration.maxChunkSeconds)
    guard count >= limit else { return nil }
    // Too long without a pause: cut in the longest breath of the second half, or at the limit.
    var best: (length: Int, middle: Int)?
    var index = limit / 2
    while index < limit {
      guard energies[index] < threshold else {
        index += 1
        continue
      }
      var end = index
      while end + 1 < limit, energies[end + 1] < threshold { end += 1 }
      let length = end - index + 1
      if length >= 2, length >= (best?.length ?? 0) { best = (length, (index + end + 1) / 2) }
      index = end + 1
    }
    return take((best?.middle ?? limit) * block, endsAtPause: false)
  }

  private mutating func drop(_ samples: Int) {
    guard samples > 0 else { return }
    buffer.removeFirst(samples)
    bufferStart += samples
  }

  private mutating func take(_ samples: Int, endsAtPause: Bool) -> LiveChunk {
    let chunk = AudioChunk(startSample: bufferStart, samples: Array(buffer[..<samples]))
    drop(samples)
    return LiveChunk(chunk: chunk, endsAtPause: endsAtPause)
  }
}

/// Puts the text of live chunks back into sentences: a chunk cut for its length may stop in
/// the middle of one, which then waits for its end.
public struct LiveSentences: Sendable {
  /// A sentence that never ends is given up at this length.
  static let maxCharacters = 240
  private var pending = ""

  public init() {}

  /// Adds the text of a chunk and returns the sentences it completes.
  public mutating func add(_ text: String, endsAtPause: Bool) -> [String] {
    var sentences: [String] = []
    var current = pending
    for word in text.split(whereSeparator: \.isWhitespace) {
      current += current.isEmpty ? String(word) : " " + word
      if SubtitleSegmenter.endsSentence(word) || current.count >= Self.maxCharacters {
        sentences.append(current)
        current = ""
      }
    }
    if endsAtPause {
      // The speaker paused: what was said is shown, sentence or not.
      if !current.isEmpty { sentences.append(current) }
      current = ""
    } else if current.isEmpty, let last = sentences.last, last.hasSuffix("."),
      !last.hasSuffix("..")
    {
      // Cut for its length, in the middle of what was being said: the engine ends every
      // piece with a full stop, which is not the speaker's. The sentence waits for the rest.
      sentences.removeLast()
      current = String(last.dropLast())
    }
    pending = current
    return sentences
  }

  /// What is left when the stream ends.
  public mutating func finish() -> [String] {
    defer { pending = "" }
    return pending.isEmpty ? [] : [pending]
  }
}
