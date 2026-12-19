import Foundation

/// Fake engine: returns a fixed text, to test the pipeline without a model (PRD, section 10).
public struct FakeEngine: SpeechEngine {
  public let info: EngineInfo
  private let text: String

  public init(text: String = "hello to everyone", maxChunkSeconds: Double = 30) {
    self.text = text
    self.info = EngineInfo(
      name: "FakeEngine", languages: ["fr", "en"], maxChunkSeconds: maxChunkSeconds)
  }

  public func transcribe(_ pcm16kMono: [Float]) async throws -> Transcript {
    guard !pcm16kMono.isEmpty else { return .empty }
    let duration = Double(pcm16kMono.count) / engineSampleRate
    let parts = text.split(separator: " ").map(String.init)
    let step = duration / Double(max(parts.count, 1))
    let words = parts.enumerated().map { index, part in
      Word(text: part, start: Double(index) * step, end: Double(index + 1) * step)
    }
    return Transcript(text: text, words: words)
  }
}
