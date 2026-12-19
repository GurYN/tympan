import Foundation

/// Merges the chunk transcripts into one, on the clock of the original stream.
///
/// At forced cuts the two chunks overlap: ownership of words passes to the new chunk
/// in the middle of the overlap, and a word heard on both sides is kept
/// only once.
public struct TranscriptAssembler: Sendable {
  private var words: [Word] = []
  private let sampleRate: Double
  /// Tolerance on the timing of one word seen by two chunks.
  private let jitter = 0.25

  public init(sampleRate: Double = engineSampleRate) {
    self.sampleRate = sampleRate
  }

  public mutating func add(_ transcript: Transcript, for chunk: AudioChunk) {
    let offset = Double(chunk.startSample) / sampleRate
    let incoming = transcript.words.map { word in
      Word(text: word.text, start: round3(word.start + offset), end: round3(word.end + offset))
    }
    guard chunk.overlapSamples > 0 else {
      words.append(contentsOf: incoming)
      return
    }

    let split = offset + Double(chunk.overlapSamples) / sampleRate / 2
    while let last = words.last, last.start >= split { words.removeLast() }
    let seamLimit = split - jitter - 0.5
    let seam = words.suffix(8).filter { $0.end > seamLimit }
    for word in incoming where word.start >= split - jitter {
      if !seam.contains(where: { Self.isSameWord($0, word) }) {
        words.append(word)
      }
    }
  }

  public func transcript() -> Transcript {
    Transcript(text: words.map(\.text).joined(separator: " "), words: words)
  }

  private static func isSameWord(_ kept: Word, _ candidate: Word) -> Bool {
    let overlap = min(kept.end, candidate.end) - max(kept.start, candidate.start)
    guard overlap > 0 else { return false }
    if kept.text.lowercased() == candidate.text.lowercased() { return true }
    let shorter = min(kept.end - kept.start, candidate.end - candidate.start)
    return overlap > 0.5 * shorter
  }

  private func round3(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }
}
