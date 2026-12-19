import Foundation
import OSLog
import Observation
import TympanEngine

enum ModelError: Error, CustomStringConvertible {
  case notInstalled

  var description: String {
    switch self {
    case .notInstalled: "The model is not installed. Download it in Settings › Model."
    }
  }
}

/// The speech model: which one is chosen, its download, loading and unloading (F6).
///
/// One model is loaded at a time. Everything that transcribes goes through `withEngine`, which
/// loads the model again if it was unloaded.
@MainActor
@Observable
final class ModelManager {
  /// Where the model stands, from first launch to ready.
  enum Setup: Equatable {
    case missingModel
    case downloading(Double)
    case preparing(String)
    case ready
    /// Released after a period of inactivity; loads again on the next use (F6.3).
    case unloaded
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

  /// What the engine loaded, for the Model tab of Settings.
  struct EngineSummary: Equatable {
    var name: String
    var loadSeconds: Double
    var windows: [WindowStatus]
    /// The longest piece of speech sent to the engine at once, with the windows ready now.
    var maxChunkSeconds: Double
  }

  /// Whether some encoder windows are still to be prepared, once the engine is loaded.
  var isPreparingWindows: Bool {
    summary?.windows.contains { $0.state != .ready } ?? false
  }

  private(set) var setup: Setup {
    didSet {
      if setup != oldValue {
        log.info("Setup: \(String(describing: self.setup), privacy: .public)")
      }
    }
  }
  private(set) var summary: EngineSummary?
  /// When the current download or preparation started, to show the time elapsed.
  private(set) var setupStarted: Date?
  private(set) var choice: ModelChoice

  @ObservationIgnored private let settings: AppSettings
  @ObservationIgnored private var engine: PhononEngine?
  @ObservationIgnored private var loadTask: Task<PhononEngine, any Error>?
  /// Bumped when the model changes, so that a load of the previous one is thrown away.
  @ObservationIgnored private var generation = 0
  /// The window the Neural Engine is preparing in the background, if any.
  @ObservationIgnored private var preparingWindow: Int?
  @ObservationIgnored private var activeUses = 0
  @ObservationIgnored private var lastUse = ContinuousClock.now
  @ObservationIgnored private var unloadWatcher: Task<Void, Never>?
  @ObservationIgnored private let log = Logger(subsystem: "com.vincidev.tympan", category: "model")

  init(settings: AppSettings) {
    self.settings = settings
    choice = settings.modelChoice
    setup =
      PhononEngine.isModelPresent(at: Self.directory(for: settings.modelChoice))
      ? .preparing("Loading the model…") : .missingModel
    if setup != .missingModel {
      Task { _ = try? await self.load() }
    }
    unloadWatcher = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(20))
        self?.unloadIfIdle()
      }
    }
  }

  /// The multilingual model honours `TYMPAN_MODEL_DIR`, like the command-line tool.
  static func directory(for choice: ModelChoice) -> URL {
    switch choice {
    case .multilingual: ModelLocation.resolve()
    case .english: choice.descriptor.directory
    }
  }

  /// True when a transcription can start now, loading the model first if needed.
  var canTranscribe: Bool { setup == .ready || setup == .unloaded }

  var isBusy: Bool { activeUses > 0 }

  // MARK: Use

  /// Runs `body` with the loaded engine, loading it first if it was unloaded.
  func withEngine<Value: Sendable>(
    _ body: @MainActor (PhononEngine) async throws -> Value
  ) async throws -> Value {
    activeUses += 1
    defer {
      activeUses -= 1
      lastUse = .now
    }
    return try await body(try await loadedEngine())
  }

  /// Starts loading an unloaded model without waiting for it: called when dictation begins, so
  /// the model is back by the time the user stops speaking.
  func warmUp() {
    guard setup == .unloaded else { return }
    Task { _ = try? await self.loadedEngine() }
  }

  private func loadedEngine() async throws -> PhononEngine {
    if let engine { return engine }
    if let loadTask { return try await loadTask.value }
    guard PhononEngine.isModelPresent(at: Self.directory(for: choice)) else {
      setup = .missingModel
      throw ModelError.notInstalled
    }
    return try await load()
  }

  // MARK: Download and load

  /// Downloads the chosen model, then prepares it for the Neural Engine (F6.1, F6.2).
  func install() async {
    let installing = choice
    setup = .downloading(0)
    setupStarted = .now
    do {
      let downloader = ModelDownloader(descriptor: installing.descriptor)
      try await downloader.download(to: Self.directory(for: installing)) { [weak self] fraction in
        Task { @MainActor in self?.noteDownload(fraction, of: installing) }
      }
    } catch {
      if choice == installing {
        setup = .failed(String(describing: error))
        setupStarted = nil
      }
      return
    }
    guard choice == installing else { return }
    _ = try? await load()
  }

  /// Switches to another model (F6.4). The previous one is released first.
  func select(_ newChoice: ModelChoice) async {
    guard newChoice != choice else { return }
    choice = newChoice
    settings.modelChoice = newChoice
    generation += 1
    loadTask = nil
    engine = nil
    summary = nil
    preparingWindow = nil
    setupStarted = nil
    if PhononEngine.isModelPresent(at: Self.directory(for: newChoice)) {
      _ = try? await load()
    } else {
      setup = .missingModel
    }
  }

  @discardableResult
  private func load() async throws -> PhononEngine {
    let current = generation
    let directory = Self.directory(for: choice)
    setup = .preparing("Loading the model…")
    setupStarted = .now
    summary = nil

    let task = Task { [weak self] in
      // Preparations interrupted by an earlier quit left some 300 MB each behind.
      if let identifier = Bundle.main.bundleIdentifier {
        NeuralEngineCache.removeInterrupted(
          in: NeuralEngineCache.directory(bundleIdentifier: identifier))
      }
      return try await PhononEngine.load(modelDirectory: directory, windows: .allInBackground) {
        phase in
        Task { @MainActor in self?.noteLoad(phase, generation: current) }
      }
    }
    loadTask = task
    do {
      let loaded = try await task.value
      guard current == generation else { throw CancellationError() }
      engine = loaded
      loadTask = nil
      lastUse = .now
      setupStarted = nil
      refreshSummary()
      log.info("Model loaded in \(loaded.loadSeconds, format: .fixed(precision: 1)) s")
      setup = .ready
      return loaded
    } catch {
      if current == generation {
        loadTask = nil
        setupStarted = nil
        setup = .failed(String(describing: error))
      }
      throw error
    }
  }

  private func noteDownload(_ fraction: Double, of installing: ModelChoice) {
    guard installing == choice, case .downloading(let shown) = setup,
      fraction - shown >= 0.005 || fraction >= 1
    else { return }
    setup = .downloading(fraction)
  }

  private func noteLoad(_ phase: PhononEngine.LoadPhase, generation loading: Int) {
    guard loading == generation else { return }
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
    refreshSummary()
  }

  /// Reads which windows are ready from the engine; called on load events and by Settings.
  func refreshSummary() {
    guard let engine else { return }
    let ready = Set(engine.readyWindows)
    let fresh = EngineSummary(
      name: engine.name, loadSeconds: engine.loadSeconds,
      windows: engine.windows.map { seconds in
        let state: WindowState =
          ready.contains(seconds) ? .ready : seconds == preparingWindow ? .preparing : .waiting
        return WindowStatus(seconds: seconds, state: state)
      },
      maxChunkSeconds: engine.info.maxChunkSeconds)
    if fresh != summary { summary = fresh }
  }

  // MARK: Unloading

  /// Releases the model when nothing has used it for the time set in Settings (F6.3).
  private func unloadIfIdle() {
    let minutes = settings.unloadAfterMinutes
    guard minutes > 0, engine != nil, activeUses == 0, loadTask == nil,
      lastUse.duration(to: .now) >= .seconds(minutes * 60)
    else { return }
    engine = nil
    summary = nil
    preparingWindow = nil
    setup = .unloaded
    log.info("Model unloaded after \(minutes) min without use")
  }
}
