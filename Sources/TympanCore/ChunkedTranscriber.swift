import Foundation

/// Pipeline shared by the three sources: silence chunking, engine, assembly.
public struct ChunkedTranscriber: Sendable {
  public let engine: any SpeechEngine

  public init(engine: any SpeechEngine) {
    self.engine = engine
  }

  /// Transcribes a stream of 16 kHz mono PCM blocks of any length.
  ///
  /// - Parameter onProgress: called after each chunk with the seconds of audio processed.
  public func transcribe<Blocks: AsyncSequence>(
    _ blocks: Blocks,
    onProgress: (@Sendable (Double) -> Void)? = nil
  ) async throws -> Transcript where Blocks.Element == [Float] {
    var chunker = SilenceChunker(
      configuration: .init(maxChunkSeconds: engine.info.maxChunkSeconds))
    var assembler = TranscriptAssembler()

    func process(_ chunks: [AudioChunk]) async throws {
      for chunk in chunks {
        try Task.checkCancellation()
        assembler.add(try await engine.transcribe(chunk.samples), for: chunk)
        onProgress?(Double(chunk.startSample + chunk.samples.count) / engineSampleRate)
      }
    }

    for try await block in blocks {
      try await process(chunker.append(block))
    }
    try await process(chunker.finish())
    return assembler.transcript()
  }

  /// Transcribes audio already in memory.
  public func transcribe(_ pcm16kMono: [Float]) async throws -> Transcript {
    let (stream, continuation) = AsyncStream.makeStream(of: [Float].self)
    continuation.yield(pcm16kMono)
    continuation.finish()
    return try await transcribe(stream)
  }
}
