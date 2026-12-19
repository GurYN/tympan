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
  enum Status: Equatable {
    case idle
    case listening
    case transcribing
    case error(String)
  }

  /// Where the model stands, from first launch to ready.
  enum Setup: Equatable {
    case missingModel
    case downloading(Double)
    case preparing(String)
    case ready
    case failed(String)
  }

  enum WindowState: Equatable {
    case waiting
    case preparing
    case ready
  }

  /// One encoder window of the model and where the Neural Engine stands with it.
  struct WindowStatus: Equatable, Identifiable {
    var seconds: Int
    var state: WindowState
    var id: Int { seconds }
  }

  /// What the engine loaded, for the Model section of Settings.
  struct EngineSummary: Equatable {
    var name: String
    var loadSeconds: Double
    var windows: [WindowStatus]
    /// The longest piece of speech sent to the engine at once, with the windows ready now.
    var maxChunkSeconds: Double
  }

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
  private(set) var setup: Setup {
    didSet {
      if setup != oldValue {
        log.info("Setup: \(String(describing: self.setup), privacy: .public)")
      }
    }
  }
  private(set) var lastMeasurement: Measurement?
  private(set) var engineSummary: EngineSummary?
  /// When the current download or preparation started, to show the time elapsed.
  private(set) var setupStarted: Date?
  private(set) var isAccessibilityGranted = TextInserter.isAccessibilityGranted
  private(set) var microphoneAuthorized = MicrophoneCapture.authorization == .authorized
  var settings = AppSettings()

  /// While the first-run window shows its test field, dictated text goes there.
  var onboardingText = ""
  var isOnboardingTestActive = false

  @ObservationIgnored private var engine: PhononEngine?
  /// The window the Neural Engine is preparing in the background, if any.
  @ObservationIgnored private var preparingWindow: Int?
  @ObservationIgnored private let queue = TranscriptionQueue()
  @ObservationIgnored private let microphone = MicrophoneCapture()
  @ObservationIgnored private lazy var overlay = DictationOverlay(model: self)
  @ObservationIgnored private var levelTask: Task<Void, Never>?
  @ObservationIgnored private let modelDirectory = ModelLocation.resolve()
  @ObservationIgnored private let log = Logger(
    subsystem: "com.vincidev.tympan", category: "dictation")

  /// An utterance shorter than this is an accidental press.
  private static let minimumSpeechSeconds = 0.3

  init() {
    setup =
      PhononEngine.isModelPresent(at: modelDirectory)
      ? .preparing("Loading the model…") : .missingModel
    registerShortcuts()
    if setup != .missingModel {
      Task { await prepareEngine() }
    }
  }

  // MARK: Derived state

  var needsOnboarding: Bool { !settings.onboardingCompleted || setup == .missingModel }

  var canToggleDictation: Bool {
    setup == .ready && status != .transcribing
  }

  var statusIcon: StatusIcon {
    switch status {
    case .idle: setup == .ready ? .idle : .preparing
    case .listening: .listening
    case .transcribing: .transcribing
    case .error: .error
    }
  }

  var statusDescription: String {
    switch status {
    case .idle: setup == .ready ? "Tympan, idle" : "Tympan, preparing"
    case .listening: "Tympan, listening"
    case .transcribing: "Tympan, transcribing"
    case .error(let message): "Tympan, error: \(message)"
    }
  }

  /// A line shown at the top of the menu when something needs the user's attention.
  var menuNotice: String? {
    if case .error(let message) = status { return message }
    switch setup {
    case .missingModel: return "The model is not installed. Open the welcome window."
    case .downloading(let fraction): return "Downloading the model: \(Int(fraction * 100)) %"
    case .preparing(let message): return message
    case .failed(let message): return message
    case .ready: return nil
    }
  }

  // MARK: Model

  /// Downloads the model, then prepares it for the Neural Engine (F6.1, F6.2).
  func installModel() async {
    setup = .downloading(0)
    setupStarted = .now
    do {
      try await ModelDownloader().download(to: modelDirectory) { [weak self] fraction in
        Task { @MainActor in self?.noteDownload(fraction) }
      }
    } catch {
      setup = .failed(String(describing: error))
      setupStarted = nil
      return
    }
    await prepareEngine()
  }

  func prepareEngine() async {
    setup = .preparing("Loading the model…")
    setupStarted = .now
    engineSummary = nil
    do {
      let loaded = try await PhononEngine.load(
        modelDirectory: modelDirectory, windows: .allInBackground
      ) { [weak self] phase in
        Task { @MainActor in self?.noteLoad(phase) }
      }
      engine = loaded
      refreshEngineSummary()
      log.info("Model loaded in \(loaded.loadSeconds, format: .fixed(precision: 1)) s")
      setup = .ready
    } catch {
      setup = .failed(String(describing: error))
    }
    setupStarted = nil
  }

  private func noteDownload(_ fraction: Double) {
    guard case .downloading(let shown) = setup, fraction - shown >= 0.005 || fraction >= 1 else {
      return
    }
    setup = .downloading(fraction)
  }

  private func noteLoad(_ phase: PhononEngine.LoadPhase) {
    switch phase {
    case .compiling:
      if case .preparing = setup {
        setup = .preparing("Preparing the model for this Mac. This takes a minute or two, once.")
      }
    case .windowLoading(let seconds):
      preparingWindow = seconds
    case .windowReady(let seconds):
      if preparingWindow == seconds { preparingWindow = nil }
      log.info("Encoder window of \(seconds) s ready")
    case .ready:
      break
    }
    refreshEngineSummary()
  }

  /// Reads which windows are ready from the engine; called on load events and by Settings.
  func refreshEngineSummary() {
    guard let engine else { return }
    let ready = Set(engine.readyWindows)
    let summary = EngineSummary(
      name: engine.name, loadSeconds: engine.loadSeconds,
      windows: engine.windows.map { seconds in
        let state: WindowState =
          ready.contains(seconds) ? .ready : seconds == preparingWindow ? .preparing : .waiting
        return WindowStatus(seconds: seconds, state: state)
      },
      maxChunkSeconds: engine.info.maxChunkSeconds)
    if summary != engineSummary { engineSummary = summary }
  }

  // MARK: Permissions

  func refreshPermissions() {
    isAccessibilityGranted = TextInserter.isAccessibilityGranted
    microphoneAuthorized = MicrophoneCapture.authorization == .authorized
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

  func toggleDictation() {
    if status == .listening {
      endDictation()
    } else {
      beginDictation()
    }
  }

  func beginDictation() {
    guard status != .listening, status != .transcribing else { return }
    guard engine != nil else {
      status = .error("The model is not ready yet.")
      return
    }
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
      overlay.hide()
    }
  }

  private func startListening() {
    let uid = settings.microphoneUID.isEmpty ? nil : settings.microphoneUID
    do {
      do {
        try microphone.start(deviceUID: uid)
      } catch MicrophoneError.deviceUnavailable {
        // The chosen microphone is unplugged: fall back to the system input.
        try microphone.start(deviceUID: nil)
      }
    } catch {
      status = .error(String(describing: error))
      return
    }
    status = .listening
    KeyboardShortcuts.enable(.cancelDictation)
    play("Tink")
  }

  /// Escape while listening: stop without inserting anything (F1.3).
  func cancelDictation() {
    guard status == .listening else { return }
    microphone.cancel()
    KeyboardShortcuts.disable(.cancelDictation)
    status = .idle
  }

  func endDictation() {
    guard status == .listening else { return }
    let released = ContinuousClock.now
    KeyboardShortcuts.disable(.cancelDictation)

    let samples: [Float]
    do {
      samples = try microphone.stop()
    } catch {
      status = .error(String(describing: error))
      return
    }
    play("Pop")

    let speechSeconds = Double(samples.count) / engineSampleRate
    guard speechSeconds >= Self.minimumSpeechSeconds, let engine else {
      status = .idle
      return
    }
    status = .transcribing

    Task {
      do {
        // Longer than the engine window: cut at silences, transcribed chunk by chunk, then
        // inserted in one go (F1.7).
        let queued = QueuedEngine(engine, queue: queue, priority: .dictation)
        let text = try await ChunkedTranscriber(engine: queued).transcribe(samples).text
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
