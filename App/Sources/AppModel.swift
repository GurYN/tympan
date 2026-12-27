import AppKit
import KeyboardShortcuts
import OSLog
import Observation
import TympanAudio
import TympanCore
import TympanEngine

/// State of the app and the dictation flow: shortcut, microphone, engine, insertion (F1).
@MainActor
@Observable
final class AppModel {
  static let shared = AppModel()

  enum Status: Equatable {
    case idle
    case listening
    case transcribing
    case error(String)
  }

  typealias Setup = ModelManager.Setup
  typealias WindowState = ModelManager.WindowState
  typealias EngineSummary = ModelManager.EngineSummary

  /// What the last dictation cost, to check N1 by hand.
  struct Measurement: Equatable {
    var speechSeconds: Double
    var delayMilliseconds: Int
    var outcome: TextInserter.Outcome?
  }

  private(set) var status: Status = .idle {
    didSet { if status != oldValue { statusChanged() } }
  }
  /// The last microphone levels, 0 to 1, oldest first: what the on-screen indicator draws.
  private(set) var audioLevels = [Float](repeating: 0, count: AppModel.levelCount)
  static let levelCount = 14
  private(set) var lastMeasurement: Measurement?
  private(set) var isAccessibilityGranted = TextInserter.isAccessibilityGranted
  private(set) var microphoneAuthorized = MicrophoneCapture.authorization == .authorized
  private(set) var isScreenRecordingGranted = ApplicationAudioCapture.hasPermission
  var settings: AppSettings
  let models: ModelManager
  let history: HistoryCenter
  /// Translates transcripts of the history; it outlives the window that asks.
  let translator = Translator()
  let files: FileTranscriptionCenter
  let capture: CaptureSession
  let updates: UpdateChecker
  /// Translates what is being said, in a floating window.
  let live: LiveTranslation
  @ObservationIgnored private(set) lazy var livePanel = LiveTranslationPanel(model: self)
  /// Opens one of the app's windows; set by the menu bar label, the only view alive from launch.
  @ObservationIgnored var openWindow: (String) -> Void = { _ in }
  /// The translation the main window shows of an entry whose subtitle editor is asked for:
  /// the editor opens in that language, and takes the request away.
  var subtitleLanguages: [Int64: String] = [:]
  /// Plays the transcript shown in the main window; the window of its video shows it too.
  let transcriptPlayer = TranscriptPlayer()

  /// While the first-run window shows its test field, dictated text goes there.
  var onboardingText = ""
  var isOnboardingTestActive = false

  @ObservationIgnored private let queue = TranscriptionQueue()
  @ObservationIgnored private let microphone = MicrophoneCapture()
  @ObservationIgnored private let speakers = SpeakerMute()
  @ObservationIgnored private lazy var overlay = DictationOverlay(model: self)
  @ObservationIgnored private lazy var capturePill = CapturePill(model: self)
  @ObservationIgnored private var levelTask: Task<Void, Never>?
  @ObservationIgnored private let log = Logger(
    subsystem: "com.vincidev.tympan", category: "dictation")

  /// An utterance shorter than this is an accidental press.
  private static let minimumSpeechSeconds = 0.3

  private init() {
    let settings = AppSettings()
    let models = ModelManager(settings: settings)
    let history = HistoryCenter(settings: settings)
    self.settings = settings
    self.models = models
    self.history = history
    let speakers = SpeakerLabeler()
    files = FileTranscriptionCenter(
      models: models, history: history, queue: queue, speakers: speakers, settings: settings)
    capture = CaptureSession(
      models: models, history: history, queue: queue, speakers: speakers, settings: settings)
    updates = UpdateChecker(settings: settings)
    live = LiveTranslation(
      models: models, queue: queue, settings: settings, translator: translator,
      history: history)
    registerShortcuts()
    updates.start()
    #if DEBUG
      // With a sound file in place of the microphone, the window it is tried in opens by itself.
      if ProcessInfo.processInfo.environment["TYMPAN_LIVE_FILE"] != nil {
        Task { self.livePanel.show() }
      }
    #endif
    capture.onFinished = { [weak self] name, duration, transcript, entry in
      self?.showCapture(name: name, duration: duration, transcript: transcript, entry: entry)
    }
    watchCapture()
  }

  /// Shows the recording pill for as long as a capture is active.
  private func watchCapture() {
    withObservationTracking {
      if capture.isActive { capturePill.show() } else { capturePill.hide() }
    } onChange: { [weak self] in
      Task { @MainActor in self?.watchCapture() }
    }
  }

  /// Opens the main window on the transcript of the recording that just ended.
  private func showCapture(name: String, duration: Double, transcript: Transcript, entry: Int64?) {
    if let entry {
      showInHistory(entry)
    } else {
      // The history is off: the transcript is shown for this session only.
      files.addFinished(name: name, duration: duration, transcript: transcript)
      openWindow(WindowID.library)
      WindowPresenter.bringForward()
    }
  }

  var setup: Setup { models.setup }
  var engineSummary: EngineSummary? { models.summary }
  var setupStarted: Date? { models.setupStarted }

  /// Opens the main window on this history entry.
  func showInHistory(_ entry: Int64) {
    files.selection = .entry(entry)
    openWindow(WindowID.library)
    WindowPresenter.bringForward()
  }

  /// Opens the file window and queues these files (F2.2).
  func transcribeFiles(_ urls: [URL]) {
    guard !urls.isEmpty else { return }
    // Dropped on the menu bar icon: nowhere to ask, the last answer stands.
    files.add(urls, tellsSpeakersApart: settings.tellsSpeakersApart)
    openWindow(WindowID.library)
    WindowPresenter.bringForward()
  }

  // MARK: Derived state

  var needsOnboarding: Bool { !settings.onboardingCompleted || setup == .missingModel }

  /// True while dictating or transcribing: the model cannot be changed then.
  var isWorking: Bool {
    status == .listening || status == .transcribing || files.isRunning || capture.isActive
  }

  var canToggleDictation: Bool {
    models.canTranscribe && status != .transcribing
  }

  static let modelNotReady = "The model is not ready yet."

  /// The status as shown: "the model is not ready" stops being true by itself, when the model
  /// becomes ready, and must not stay on the icon after that.
  private var shownStatus: Status {
    status == .error(Self.modelNotReady) && models.canTranscribe ? .idle : status
  }

  var statusIcon: StatusIcon {
    switch shownStatus {
    case .idle:
      // A file being transcribed shows as "transcribing" too (F4.3).
      files.isRunning || capture.isActive
        ? .transcribing : models.canTranscribe ? .idle : .preparing
    case .listening: .listening
    case .transcribing: .transcribing
    case .error: .error
    }
  }

  var statusDescription: String {
    switch shownStatus {
    case .idle:
      files.isRunning
        ? "Tympan, transcribing a file"
        : models.canTranscribe ? "Tympan, idle" : "Tympan, preparing"
    case .listening: "Tympan, listening"
    case .transcribing: "Tympan, transcribing"
    case .error(let message): "Tympan, error: \(message)"
    }
  }

  /// A line shown at the top of the menu when something needs the user's attention.
  var menuNotice: String? {
    if case .error(let message) = shownStatus { return message }
    switch setup {
    case .missingModel: return "The model is not installed. Open the welcome window."
    case .downloading(let fraction): return "Downloading the model: \(Int(fraction * 100)) %"
    case .preparing(let message): return message
    case .failed(let message): return message
    case .ready, .unloaded: return nil
    }
  }

  // MARK: Permissions

  func refreshPermissions() {
    isAccessibilityGranted = TextInserter.isAccessibilityGranted
    microphoneAuthorized = MicrophoneCapture.authorization == .authorized
    isScreenRecordingGranted = ApplicationAudioCapture.hasPermission
  }

  // MARK: Shortcuts

  private func registerShortcuts() {
    KeyboardShortcuts.onKeyDown(for: .dictation) { [weak self] in self?.shortcutPressed() }
    KeyboardShortcuts.onKeyUp(for: .dictation) { [weak self] in self?.shortcutReleased() }
    KeyboardShortcuts.onKeyDown(for: .cancelDictation) { [weak self] in self?.cancelDictation() }
    // Escape must reach other applications unless Tympan is listening.
    KeyboardShortcuts.disable(.cancelDictation)
  }

  private func shortcutPressed() {
    switch settings.dictationMode {
    case .hold: beginDictation()
    case .toggle: toggleDictation()
    }
  }

  private func shortcutReleased() {
    if settings.dictationMode == .hold { endDictation() }
  }

  // MARK: Dictation

  /// True while a dictation started from the menu is listening: no key is held to end it, so
  /// the pill on screen carries a Stop button.
  private(set) var dictationShowsStop = false

  /// - Parameter fromMenu: Started with the pointer, and so ended with it.
  func toggleDictation(fromMenu: Bool = false) {
    if status == .listening {
      endDictation()
    } else {
      beginDictation(showsStop: fromMenu)
    }
  }

  func beginDictation(showsStop: Bool = false) {
    guard status != .listening, status != .transcribing else { return }
    dictationShowsStop = showsStop
    guard models.canTranscribe else {
      status = .error(Self.modelNotReady)
      return
    }
    // If the model was unloaded, it loads while the user speaks.
    models.warmUp()
    switch MicrophoneCapture.authorization {
    case .authorized:
      startListening()
    case .notDetermined:
      // The system prompt takes the focus: the user dictates again once it is answered.
      Task {
        let granted = await MicrophoneCapture.requestAccess()
        refreshPermissions()
        status = granted ? .idle : .error(Self.microphoneDenied)
      }
    default:
      status = .error(Self.microphoneDenied)
    }
  }

  private static let microphoneDenied =
    "Microphone access is off. Allow Tympan in System Settings › Privacy & Security › Microphone."

  /// Shows the on-screen indicator while listening or transcribing, and feeds it the levels.
  private func statusChanged() {
    levelTask?.cancel()
    levelTask = nil
    switch status {
    case .listening:
      audioLevels = [Float](repeating: 0, count: Self.levelCount)
      levelTask = Task { [weak self] in
        while !Task.isCancelled, let self {
          self.audioLevels = Array(self.audioLevels.dropFirst()) + [self.microphone.level]
          try? await Task.sleep(for: .milliseconds(60))
        }
      }
      if settings.overlayEnabled { overlay.show() }
    case .transcribing:
      if settings.overlayEnabled { overlay.show() }
    case .idle, .error:
      dictationShowsStop = false
      overlay.hide()
    }
  }

  private func startListening() {
    let uid = settings.microphoneUID.isEmpty ? nil : settings.microphoneUID
    do {
      do {
        try microphone.start(
          deviceUID: uid)
      } catch MicrophoneError.deviceUnavailable {
        // The chosen microphone is unplugged: fall back to the system input.
        try microphone.start(
          deviceUID: nil)
      }
    } catch {
      status = .error(String(describing: error))
      return
    }
    status = .listening
    KeyboardShortcuts.enable(.cancelDictation)
    play("Tink")
    if settings.muteSpeakers {
      // After the start sound, which would otherwise be silenced too.
      Task {
        try? await Task.sleep(for: .milliseconds(180))
        if status == .listening { speakers.mute() }
      }
    }
  }

  /// Gives the speakers back when the app quits in the middle of a dictation.
  func restoreSpeakers() {
    speakers.restore()
  }

  /// Escape while listening: stop without inserting anything (F1.3).
  func cancelDictation() {
    guard status == .listening else { return }
    microphone.cancel()
    speakers.restore()
    KeyboardShortcuts.disable(.cancelDictation)
    status = .idle
  }

  func endDictation() {
    guard status == .listening else { return }
    let released = ContinuousClock.now
    KeyboardShortcuts.disable(.cancelDictation)

    let samples: [Float]
    do {
      defer { speakers.restore() }
      samples = try microphone.stop()
    } catch {
      status = .error(String(describing: error))
      return
    }
    play("Pop")

    let speechSeconds = Double(samples.count) / engineSampleRate
    guard speechSeconds >= Self.minimumSpeechSeconds else {
      status = .idle
      return
    }
    status = .transcribing

    Task {
      do {
        // Longer than the engine window: cut at silences, transcribed chunk by chunk, then
        // inserted in one go (F1.7).
        let heard = try await models.withEngine { engine in
          let queued = QueuedEngine(engine, queue: self.queue, priority: .dictation)
          return try await ChunkedTranscriber(engine: queued).transcribe(samples)
        }
        let transcript = Glossary(settings.glossary).apply(to: heard)
        let text = transcript.text
        let outcome = text.isEmpty ? nil : deliver(text)
        let delay = released.duration(to: .now)
        let milliseconds =
          Int(delay.components.seconds * 1000)
          + Int(delay.components.attoseconds / 1_000_000_000_000_000)
        lastMeasurement = Measurement(
          speechSeconds: speechSeconds, delayMilliseconds: milliseconds, outcome: outcome)
        log.info(
          "Dictation of \(speechSeconds, format: .fixed(precision: 1)) s inserted in \(milliseconds) ms"
        )
        if !isOnboardingTestActive, settings.historyKeepsDictations {
          history.record(source: .dictation, duration: speechSeconds, transcript: transcript)
        }
        status = .idle
      } catch {
        status = .error(String(describing: error))
      }
    }
  }

  private func deliver(_ text: String) -> TextInserter.Outcome? {
    if isOnboardingTestActive {
      onboardingText += onboardingText.isEmpty ? text : " " + text
      return nil
    }
    refreshPermissions()
    return TextInserter.insert(text, mode: settings.insertionMode)
  }

  private func play(_ sound: String) {
    guard settings.soundsEnabled else { return }
    NSSound(named: sound)?.play()
  }
}
