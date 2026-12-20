import FluidAudio
import Foundation
import TympanCore

/// Tells the speakers of a recording apart, on this Mac, with pyannote's models converted to
/// Core ML (through FluidAudio). The models, about 20 MB, are downloaded on first use.
public actor SpeakerDiarizer {
  /// What can be adjusted; nil keeps the library's value.
  public struct Tuning: Sendable, Equatable {
    /// Distance under which two voices are taken for one: lower finds more speakers.
    public var threshold: Double?
    public var warmStartFa: Double?
    public var warmStartFb: Double?
    /// Step between two analysis windows, as a share of the window.
    public var stepRatio: Double?
    /// Shortest stretch of speech a voice print is taken from, in seconds.
    public var minSegmentSeconds: Double?
    /// Gives a turn nobody voted for to the closest voice instead of the surrounding one.
    public var reembedsUnvotedTurns: Bool?
    /// One speaker at a time in the result.
    public var exclusiveTurns: Bool?
    /// A speaker who talks less than this in all, in seconds, is left out.
    public var minSpeakerSeconds: Double?

    public init() {}
  }

  private let modelDirectory: URL
  private let tuning: Tuning
  private var manager: Models?
  private var preparedSpeakers: Int?
  /// The recording being worked on: the next one waits for it, since the models are loaded
  /// once and the library's manager is not made to be shared.
  private var busy: Task<Void, Never>?

  /// - Parameter modelDirectory: Where the models are kept, and downloaded when missing.
  public init(modelDirectory: URL, tuning: Tuning = Tuning()) {
    self.modelDirectory = modelDirectory
    self.tuning = tuning
  }

  /// The models folder inside Tympan's own.
  public static func defaultModelDirectory() -> URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Tympan/models/diarization", isDirectory: true)
  }

  /// The speaker turns of 16 kHz mono audio, speakers numbered in the order they first talk.
  ///
  /// - Parameter speakers: The number of speakers when it is known; found from the audio
  ///   otherwise.
  public func turns(in pcm16kMono: [Float], speakers: Int? = nil) async throws -> [SpeakerTurn] {
    let previous = busy
    let work = Task {
      await previous?.value
      return try await self.turnsAlone(in: pcm16kMono, speakers: speakers)
    }
    busy = Task { _ = try? await work.value }
    return try await work.value
  }

  private func turnsAlone(in pcm16kMono: [Float], speakers: Int?) async throws -> [SpeakerTurn] {
    let result = try await prepared(speakers: speakers).process(pcm16kMono)
    var numbers: [String: Int] = [:]
    let turns = result.segments.sorted { $0.startTimeSeconds < $1.startTimeSeconds }.map {
      segment -> SpeakerTurn in
      let number = numbers[segment.speakerId] ?? numbers.count + 1
      numbers[segment.speakerId] = number
      return SpeakerTurn(
        speaker: number, start: Double(segment.startTimeSeconds),
        end: Double(segment.endTimeSeconds))
    }
    // With a known number of speakers nobody is left out.
    guard speakers == nil else { return turns }
    return SpeakerAttribution.withoutBriefSpeakers(
      turns, minimum: tuning.minSpeakerSeconds ?? Self.minSpeakerSeconds)
  }

  /// The library's 0.07 merges distinct voices in recordings of a few minutes: on excerpts of
  /// AMI meetings it found 2 or 3 speakers out of 4. 0.2 finds them, and now and then one more
  /// who talks a few seconds, which `minSpeakerSeconds` leaves out.
  static let warmStartFa = 0.2
  static let minSpeakerSeconds = 5.0

  private func prepared(speakers: Int?) async throws -> Models {
    if let manager, preparedSpeakers == speakers { return manager }
    try FileManager.default.createDirectory(
      at: modelDirectory, withIntermediateDirectories: true)
    let manager = try await Models.load(
      speakers: speakers, tuning: tuning, from: modelDirectory)
    self.manager = manager
    preparedSpeakers = speakers
    return manager
  }
}

/// The loaded models. The library's manager is not marked as safe to share, but it only reads
/// its models once they are loaded, which happens here before anyone else sees it.
private final class Models: @unchecked Sendable {
  private let manager: OfflineDiarizerManager

  private init(_ manager: OfflineDiarizerManager) {
    self.manager = manager
  }

  static func load(speakers: Int?, tuning: SpeakerDiarizer.Tuning, from directory: URL)
    async throws -> Models
  {
    var config = OfflineDiarizerConfig()
    config.clustering.numSpeakers = speakers
    if let value = tuning.threshold { config.clustering.threshold = value }
    config.clustering.warmStartFa = tuning.warmStartFa ?? SpeakerDiarizer.warmStartFa
    if let value = tuning.warmStartFb { config.clustering.warmStartFb = value }
    if let value = tuning.stepRatio { config.segmentation.stepRatio = value }
    if let value = tuning.minSegmentSeconds {
      config.embedding.minSegmentDurationSeconds = value
    }
    if let value = tuning.reembedsUnvotedTurns { config.zeroVoteReembed.enabled = value }
    if let value = tuning.exclusiveTurns { config.postProcessing.exclusiveSegments = value }
    let manager = OfflineDiarizerManager(config: config)
    try await manager.prepareModels(directory: directory)
    return Models(manager)
  }

  func process(_ pcm16kMono: [Float]) async throws -> DiarizationResult {
    try await manager.process(audio: pcm16kMono)
  }
}
