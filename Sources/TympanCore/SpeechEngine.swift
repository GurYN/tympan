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
  /// The names given to the speakers, by number; a speaker without one is "Speaker 2".
  public var speakerNames: [Int: String]

  public init(text: String, words: [Word], speakerNames: [Int: String] = [:]) {
    self.text = text
    self.words = words
    self.speakerNames = speakerNames
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    text = try container.decode(String.self, forKey: .text)
    words = try container.decode([Word].self, forKey: .words)
    speakerNames = try container.decodeIfPresent([Int: String].self, forKey: .speakerNames) ?? [:]
  }

  public static let empty = Transcript(text: "", words: [])
}

public struct Word: Codable, Sendable, Equatable {
  public var text: String
  /// Start and end in seconds from the start of the audio passed in.
  public var start: Double
  public var end: Double
  /// Who says the word, numbered from 1, when the speakers were told apart.
  public var speaker: Int?

  public init(text: String, start: Double, end: Double, speaker: Int? = nil) {
    self.text = text
    self.start = start
    self.end = end
    self.speaker = speaker
  }
}

/// Sample rate every engine expects.
public let engineSampleRate: Double = 16_000
