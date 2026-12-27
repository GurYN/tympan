import Foundation
import OSLog
import Observation
import TympanAudio
import TympanCore
import TympanEngine

/// One file to transcribe and where it stands.
struct FileJob: Identifiable, Equatable {
  enum State: Equatable {
    case waiting
    case running(ProgressEstimate)
    case done(Transcript)
    case failed(String)
    case cancelled
  }

  let id = UUID()
  let url: URL
  /// Says who talks once the file is transcribed, and keeps its sound to check it by ear.
  var tellsSpeakersApart = false
  /// True once the text is there and the speakers are being worked out.
  var isTellingSpeakersApart = false
  var state: State = .waiting
  /// Seconds of audio, known once the file is open.
  var duration: Double = 0

  var name: String { url.lastPathComponent }

  var isFinished: Bool {
    switch state {
    case .waiting, .running: false
    case .done, .failed, .cancelled: true
    }
  }

  var transcript: Transcript? {
    if case .done(let transcript) = state { transcript } else { nil }
  }
}

/// What the main window shows on the right: a file in the queue or a history entry.
enum LibraryItem: Hashable {
  case job(FileJob.ID)
  case entry(Int64)
}

/// The file queue: files are transcribed one after the other (F2.6), behind dictation in the
/// engine queue.
@MainActor
@Observable
final class FileTranscriptionCenter {
  private(set) var jobs: [FileJob] = []
  /// The selection of the main window. A file that finishes becomes its history entry.
  var selection: LibraryItem?

  @ObservationIgnored private let models: ModelManager
  @ObservationIgnored private let history: HistoryCenter
  @ObservationIgnored private let queue: TranscriptionQueue
  @ObservationIgnored private let speakers: SpeakerLabeler
  @ObservationIgnored private let settings: AppSettings
  @ObservationIgnored private var running: (id: FileJob.ID, task: Task<Void, Never>)?
  @ObservationIgnored private let log = Logger(subsystem: "com.vincidev.tympan", category: "files")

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

  var isRunning: Bool { running != nil }

  var selectedJob: FileJob? {
    guard case .job(let id) = selection else { return nil }
    return jobs.first { $0.id == id }
  }

  /// Adds the files Tympan can read to the queue; returns how many were refused.
  @discardableResult
  func add(_ urls: [URL], tellsSpeakersApart: Bool) -> Int {
    let accepted = urls.filter(AudioFileReader.isSupported)
    for url in accepted {
      jobs.append(FileJob(url: url, tellsSpeakersApart: tellsSpeakersApart))
    }
    // Show what was just added.
    if let first = accepted.first, let job = jobs.last(where: { $0.url == first }) {
      selection = .job(job.id)
    }
    startNext()
    return urls.count - accepted.count
  }

  /// Shows a transcript that could not go to the history (it is off) as a finished item of
  /// the queue, for the time of the session.
  func addFinished(name: String, duration: Double, transcript: Transcript) {
    var job = FileJob(url: URL(fileURLWithPath: "/" + name))
    job.state = .done(transcript)
    job.duration = duration
    jobs.append(job)
    selection = .job(job.id)
  }

  /// Stops a running file or takes a waiting one out of the queue (F2.3).
  func cancel(_ id: FileJob.ID) {
    if running?.id == id {
      running?.task.cancel()
    } else {
      update(id) { if $0.state == .waiting { $0.state = .cancelled } }
    }
  }

  /// Removes a file from the list, cancelling it first if needed.
  func remove(_ id: FileJob.ID) {
    cancel(id)
    jobs.removeAll { $0.id == id && running?.id != id }
    if selection == .job(id), !jobs.contains(where: { $0.id == id }) { selection = nil }
  }

  private func startNext() {
    guard running == nil, let next = jobs.first(where: { $0.state == .waiting }) else { return }
    let id = next.id
    let url = next.url
    let tellsSpeakersApart = next.tellsSpeakersApart
    let task = Task {
      await self.transcribe(id: id, url: url, tellsSpeakersApart: tellsSpeakersApart)
      self.running = nil
      self.startNext()
    }
    running = (id, task)
  }

  private func transcribe(id: FileJob.ID, url: URL, tellsSpeakersApart: Bool) async {
    update(id) { $0.state = .running(ProgressEstimate(processed: 0, total: 0, elapsed: 0)) }
    do {
      let reader = try await AudioFileReader.open(url)
      let duration = reader.duration
      update(id) { $0.duration = duration }

      var started = ContinuousClock.now
      var transcript = try await models.withEngine { engine in
        // The clock starts once the model is there: loading it is not transcription time.
        let began = ContinuousClock.now
        started = began
        let queued = QueuedEngine(engine, queue: self.queue, priority: .background)
        return try await ChunkedTranscriber(engine: queued).transcribe(reader.blocks()) {
          processed in
          Task { @MainActor in
            self.noteProgress(id, processed: processed, total: duration, since: began)
          }
        }
      }
      try Task.checkCancellation()
      transcript = Glossary(settings.glossary).apply(to: transcript)
      // The speakers need the whole sound at once: the file is read a second time, which is
      // quick, rather than held in memory during the transcription.
      var samples: [Float]?
      if tellsSpeakersApart, !transcript.words.isEmpty {
        update(id) { $0.isTellingSpeakersApart = true }
        // A file that went away meanwhile keeps its transcript, without speakers.
        if let decoded = try? await AudioFileDecoder.decode(url) {
          transcript = await speakers.label(transcript, samples: decoded)
          samples = decoded
        }
        try Task.checkCancellation()
      }
      let entry = history.record(
        source: .file, name: url.lastPathComponent, duration: duration, transcript: transcript,
        file: url)
      if let samples, let entry { await history.keepAudio(samples, for: entry) }
      if let entry {
        // The file leaves the queue: from now on it is a history entry.
        let wasSelected = selection == .job(id)
        jobs.removeAll { $0.id == id }
        if wasSelected { selection = .entry(entry) }
      } else {
        // History off, or nothing to keep: the result stays in the queue for this session.
        update(id) { $0.state = .done(transcript) }
      }
      let elapsed = started.duration(to: .now)
      log.info(
        "File of \(duration, format: .fixed(precision: 0)) s transcribed in \(elapsed.description, privacy: .public)"
      )
    } catch {
      if Task.isCancelled || error is CancellationError {
        update(id) { $0.state = .cancelled }
      } else {
        update(id) { $0.state = .failed(String(describing: error)) }
      }
    }
  }

  private func noteProgress(
    _ id: FileJob.ID, processed: Double, total: Double, since started: ContinuousClock.Instant
  ) {
    let elapsed = started.duration(to: .now)
    let seconds =
      Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
    update(id) {
      // A late callback must not bring a finished file back to "running".
      guard case .running = $0.state else { return }
      $0.state = .running(ProgressEstimate(processed: processed, total: total, elapsed: seconds))
    }
  }

  private func update(_ id: FileJob.ID, _ change: (inout FileJob) -> Void) {
    guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
    change(&jobs[index])
  }
}
