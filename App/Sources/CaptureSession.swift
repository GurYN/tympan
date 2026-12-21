import AppKit
import OSLog
import Observation
import TympanAudio
import TympanCore
import TympanEngine

/// A recording of an application's sound, or of the whole system, transcribed as it goes (F3).
///
/// The audio runs through the same pipeline as a file: cut at silences, transcribed chunk by
/// chunk behind dictation in the engine queue (F3.5), and thrown away once transcribed. When
/// the session stops, the transcript joins the history (F3.4).
///
/// Asked to tell the speakers apart, the session keeps the sound instead: it is needed whole
/// to say who talks, then stays with the history entry so the result can be checked by ear.
@MainActor
@Observable
final class CaptureSession {
  enum State: Equatable {
    case idle
    case needsPermission
    case starting
    case recording
    /// Stopped; the last seconds are being transcribed.
    case finishing
    /// Transcribed; working out who says what.
    case tellingSpeakersApart
    case failed(String)
  }

  /// What can be listened to.
  struct Target: Identifiable, Hashable {
    /// Nil for the whole system.
    var processID: pid_t?
    var name: String
    /// True while the application is sending sound to the speakers.
    var isPlaying = false

    var id: String { processID.map(String.init) ?? "system" }

    static let system = Target(processID: nil, name: "Entire system")
  }

  private(set) var state: State = .idle
  private(set) var target: Target?
  private(set) var startedAt: Date?
  /// The last sound levels, 0 to 1, oldest first: what the on-screen pill draws.
  private(set) var levels = [Float](repeating: 0, count: CaptureSession.levelCount)
  static let levelCount = 10

  /// Called with the transcript of a session that ended, and its history entry if it was kept.
  @ObservationIgnored var onFinished: (String, Double, Transcript, Int64?) -> Void = { _, _, _, _ in
  }

  @ObservationIgnored private let models: ModelManager
  @ObservationIgnored private let history: HistoryCenter
  @ObservationIgnored private let queue: TranscriptionQueue
  @ObservationIgnored private let speakers: SpeakerLabeler
  @ObservationIgnored private let settings: AppSettings
  /// The sound of the recording, kept only when the speakers are to be told apart.
  @ObservationIgnored private var keptSamples: [Float]?
  @ObservationIgnored private let capture = ApplicationAudioCapture()
  @ObservationIgnored private var worker: Task<Void, Never>?
  @ObservationIgnored private var receivedSamples = 0
  @ObservationIgnored private let log = Logger(
    subsystem: "com.vincidev.tympan", category: "capture")

  init(
    models: ModelManager, history: HistoryCenter, queue: TranscriptionQueue,
    speakers: SpeakerLabeler, settings: AppSettings
  ) {
    self.settings = settings
    self.models = models
    self.history = history
    self.queue = queue
    self.speakers = speakers
  }

  var isActive: Bool {
    switch state {
    case .starting, .recording, .finishing, .tellingSpeakersApart: true
    case .idle, .needsPermission, .failed: false
    }
  }

  /// The running applications with a Dock icon, by name, after "Entire system" (F3.1). Each
  /// one says whether it is playing sound right now. Tympan itself is left out: its sound is
  /// never captured (F3.2).
  static func availableTargets() -> [Target] {
    let own = ProcessInfo.processInfo.processIdentifier
    let processes = AudioProcesses.all()
    let applications = NSWorkspace.shared.runningApplications
      .filter { $0.activationPolicy == .regular && $0.processIdentifier != own }
      .compactMap { application in
        application.localizedName.map {
          Target(
            processID: application.processIdentifier, name: $0,
            isPlaying: AudioProcesses.isPlaying(
              processID: application.processIdentifier,
              bundleID: application.bundleIdentifier, among: processes))
        }
      }
      .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    return [.system] + applications
  }

  /// Back to the choice of an application, after a refusal or a failure.
  func reset() {
    guard !isActive else { return }
    state = .idle
    target = nil
    startedAt = nil
  }

  /// Starts recording. Returns true when the recording is running.
  ///
  /// - Parameter tellsSpeakersApart: Says who talks once the recording stops, and keeps the
  ///   sound with the transcript to check it by ear.
  @discardableResult
  func start(_ target: Target, tellsSpeakersApart: Bool = false) async -> Bool {
    guard !isActive else { return false }
    guard models.canTranscribe else {
      state = .failed("The model is not ready yet.")
      return false
    }
    // Asked here, on first use, never at launch.
    guard ApplicationAudioCapture.hasPermission || ApplicationAudioCapture.requestPermission()
    else {
      state = .needsPermission
      return false
    }

    self.target = target
    state = .starting
    levels = [Float](repeating: 0, count: Self.levelCount)
    receivedSamples = 0
    keptSamples = tellsSpeakersApart ? [] : nil
    do {
      let audio = try await capture.start(
        target.processID.map { .application(processID: $0) } ?? .system)
      startedAt = .now
      state = .recording
      worker = Task { await self.transcribe(audio, name: target.name) }
      return true
    } catch ApplicationAudioError.permissionDenied {
      state = .needsPermission
    } catch {
      state = .failed(String(describing: error))
    }
    self.target = nil
    return false
  }

  /// Ends the recording; what is left is transcribed, then the transcript is kept (F3.4).
  func stop() async {
    guard state == .recording else { return }
    state = .finishing
    await capture.stop()
    await worker?.value
    worker = nil
  }

  private func transcribe(_ audio: AsyncThrowingStream<[Float], Error>, name: String) async {
    // The capture may be ended by the system; what was heard until then is still transcribed.
    let (blocks, feed) = AsyncStream.makeStream(of: [Float].self)
    var failure: String?
    let forwarding = Task {
      do {
        for try await block in audio {
          self.note(block)
          feed.yield(block)
        }
      } catch {
        failure = String(describing: error)
      }
      feed.finish()
    }

    var transcript = Transcript.empty
    do {
      transcript = try await models.withEngine { engine in
        let queued = QueuedEngine(engine, queue: self.queue, priority: .background)
        return try await ChunkedTranscriber(engine: queued).transcribe(blocks)
      }
    } catch {
      failure = failure ?? String(describing: error)
      feed.finish()
    }
    await forwarding.value
    transcript = Glossary(settings.glossary).apply(to: transcript)

    let samples = keptSamples
    keptSamples = nil
    if let samples, !transcript.words.isEmpty {
      state = .tellingSpeakersApart
      transcript = await speakers.label(transcript, samples: samples)
    }

    let duration = Double(receivedSamples) / engineSampleRate
    let entry = history.record(
      source: .application, name: name, duration: duration, transcript: transcript)
    // Kept with the entry, to check by ear who talks.
    if let samples, let entry { await history.keepAudio(samples, for: entry) }
    log.info("Capture of \(duration, format: .fixed(precision: 0)) s ended")
    target = nil
    startedAt = nil
    state = failure.map(State.failed) ?? .idle
    if !transcript.text.isEmpty { onFinished(name, duration, transcript, entry) }
  }

  /// Counts the audio and feeds the level meter.
  private func note(_ block: [Float]) {
    receivedSamples += block.count
    keptSamples?.append(contentsOf: block)
    var energy: Float = 0
    for sample in block { energy += sample * sample }
    let level = MicrophoneCapture.level(
      rootMeanSquare: block.isEmpty ? 0 : (energy / Float(block.count)).squareRoot())
    levels = Array(levels.dropFirst()) + [level]
  }
}
