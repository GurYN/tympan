import Foundation

/// Contract every speech recognition engine implements (PRD, section 4).
///
/// Audio comes in as 16 kHz mono float PCM. `info.maxChunkSeconds` drives the chunking
/// done upstream by TympanCore.
public protocol SpeechEngine: Sendable {
  var info: EngineInfo { get }
  func transcribe(_ pcm16kMono: [Float]) async throws -> Transcript
}

public struct EngineInfo: Codable, Sendable, Equatable {
  public var name: String
  /// ISO 639-1 codes of the recognised languages.
  public var languages: [String]
  /// Longest utterance the engine takes in a single call.
  public var maxChunkSeconds: Double

  public init(name: String, languages: [String], maxChunkSeconds: Double) {
    self.name = name
    self.languages = languages
    self.maxChunkSeconds = maxChunkSeconds
  }
}

public struct Transcript: Codable, Sendable, Equatable {
  public var text: String
  public var words: [Word]

  public init(text: String, words: [Word]) {
    self.text = text
    self.words = words
  }

  public static let empty = Transcript(text: "", words: [])
}

public struct Word: Codable, Sendable, Equatable {
  public var text: String
  /// Start and end in seconds from the start of the audio passed in.
  public var start: Double
  public var end: Double

  public init(text: String, start: Double, end: Double) {
    self.text = text
    self.start = start
    self.end = end
  }
}

/// Sample rate every engine expects.
public let engineSampleRate: Double = 16_000
