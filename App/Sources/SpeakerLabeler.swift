import Foundation
import OSLog
import TympanCore
import TympanDiarization

/// Says who talks in a transcript, from its sound: shared by recordings and files.
struct SpeakerLabeler: Sendable {
  private let diarizer = SpeakerDiarizer(modelDirectory: SpeakerDiarizer.defaultModelDirectory())
  private let log = Logger(subsystem: "com.vincidev.tympan", category: "speakers")

  /// Gives each word its speaker. A failure, such as the models that cannot be downloaded,
  /// leaves the transcript as it is, and so does a single voice, which needs no label.
  func label(_ transcript: Transcript, samples: [Float]) async -> Transcript {
    do {
      let started = Date.now
      let turns = try await diarizer.turns(in: samples)
      let words = SpeakerAttribution.assign(transcript.words, turns: turns)
      let speakers = Set(turns.map(\.speaker)).count
      let seconds = Date.now.timeIntervalSince(started)
      log.info("Speakers: \(speakers) found in \(seconds, format: .fixed(precision: 1)) s")
      guard speakers > 1 else { return transcript }
      return Transcript(text: SpeakerAttribution.text(of: words), words: words)
    } catch {
      log.error("Speakers not told apart: \(String(describing: error), privacy: .public)")
      return transcript
    }
  }
}
