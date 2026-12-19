import Accelerate
import Foundation

/// A piece of audio ready for the engine.
public struct AudioChunk: Sendable, Equatable {
  /// Position of the first sample in the original stream.
  public var startSample: Int
  public var samples: [Float]
  /// Samples shared with the previous chunk, after a forced cut.
  public var overlapSamples: Int

  public init(startSample: Int, samples: [Float], overlapSamples: Int = 0) {
    self.startSample = startSample
    self.samples = samples
    self.overlapSamples = overlapSamples
  }
}

/// Splits a 16 kHz mono PCM stream into chunks of at most `maxChunkSeconds`.
///
/// The cut goes in the middle of the longest silence found between `minChunkSeconds` and
/// `maxChunkSeconds`: a sentence end rather than a breath, because the engine reads a chunk
/// that starts mid-sentence less well. With no silence, the cut is forced and the next chunk
/// starts `overlapSeconds` earlier (PRD, section 5).
public struct SilenceChunker: Sendable {
  public struct Configuration: Sendable, Equatable {
    public var maxChunkSeconds: Double = 30
    public var minChunkSeconds: Double = 10
    public var overlapSeconds: Double = 1
    /// Shortest silence worth cutting in.
    public var minSilenceSeconds: Double = 0.25
    /// Step of the energy measure.
    public var blockSeconds: Double = 0.05
    /// Beyond this length all silences are equal and the latest one wins.
    public var longSilenceSeconds: Double = 0.6
    /// A block is silent below `max(noiseFloor, relativeThreshold × peak energy)`.
    public var noiseFloor: Float = 0.004
    public var relativeThreshold: Float = 0.12
    public var sampleRate: Double = engineSampleRate

    public init() {}

    public init(maxChunkSeconds: Double) {
      self.maxChunkSeconds = maxChunkSeconds
      self.minChunkSeconds = min(minChunkSeconds, maxChunkSeconds / 2)
    }
  }

  public let configuration: Configuration
  private var buffer: [Float] = []
  private var bufferStart = 0
  private var pendingOverlap = 0

  private var maxSamples: Int { Int(configuration.maxChunkSeconds * configuration.sampleRate) }
  private var blockSamples: Int {
    max(1, Int(configuration.blockSeconds * configuration.sampleRate))
  }

  public init(configuration: Configuration = Configuration()) {
    self.configuration = configuration
  }

  /// Appends audio and returns the completed chunks.
  public mutating func append(_ samples: [Float]) -> [AudioChunk] {
    buffer.append(contentsOf: samples)
    var chunks: [AudioChunk] = []
    while buffer.count > maxSamples {
      chunks.append(cut())
    }
    return chunks
  }

  /// Returns the remaining audio at the end of the stream.
  public mutating func finish() -> [AudioChunk] {
    defer {
      bufferStart += buffer.count
      buffer.removeAll()
      pendingOverlap = 0
    }
    // After a forced cut, the buffer may hold nothing but the overlap.
    guard buffer.count > pendingOverlap else { return [] }
    return [AudioChunk(startSample: bufferStart, samples: buffer, overlapSamples: pendingOverlap)]
  }

  private mutating func cut() -> AudioChunk {
    if let cutIndex = silentCutIndex() {
      let chunk = AudioChunk(
        startSample: bufferStart, samples: Array(buffer[..<cutIndex]),
        overlapSamples: pendingOverlap)
      buffer.removeFirst(cutIndex)
      bufferStart += cutIndex
      pendingOverlap = 0
      return chunk
    }
    let chunk = AudioChunk(
      startSample: bufferStart, samples: Array(buffer[..<maxSamples]),
      overlapSamples: pendingOverlap)
    let overlap = min(Int(configuration.overlapSeconds * configuration.sampleRate), maxSamples / 2)
    buffer.removeFirst(maxSamples - overlap)
    bufferStart += maxSamples - overlap
    pendingOverlap = overlap
    return chunk
  }

  /// Middle of the best silence in the cut band, if any: the longest, and for equal
  /// lengths the latest.
  private func silentCutIndex() -> Int? {
    let block = blockSamples
    let blockCount = maxSamples / block
    guard blockCount > 0 else { return nil }

    var energies = [Float](repeating: 0, count: blockCount)
    buffer.withUnsafeBufferPointer { pointer in
      guard let base = pointer.baseAddress else { return }
      for index in 0..<blockCount {
        vDSP_rmsqv(base + index * block, 1, &energies[index], vDSP_Length(block))
      }
    }
    let peak = energies.max() ?? 0
    let threshold = max(configuration.noiseFloor, configuration.relativeThreshold * peak)
    let firstBlock = Int(configuration.minChunkSeconds / configuration.blockSeconds)
    let minRun = blocks(in: configuration.minSilenceSeconds)
    let longRun = max(minRun, blocks(in: configuration.longSilenceSeconds))

    var best: (length: Int, cut: Int)?
    var index = blockCount - 1
    while index >= firstBlock {
      guard energies[index] < threshold else {
        index -= 1
        continue
      }
      var runStart = index
      while runStart > 0 && energies[runStart - 1] < threshold { runStart -= 1 }
      let length = min(index - runStart + 1, longRun)
      // Scanned from the end backwards: for equal lengths, the first one seen stays.
      if length >= minRun && length > (best?.length ?? 0) {
        best = (length, (max(runStart, firstBlock) + index + 1) * block / 2)
      }
      index = runStart - 1
    }
    return best.map { max($0.cut, block) }
  }

  private func blocks(in seconds: Double) -> Int {
    max(1, Int((seconds / configuration.blockSeconds).rounded()))
  }
}
