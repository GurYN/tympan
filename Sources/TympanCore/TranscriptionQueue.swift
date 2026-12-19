import Foundation

/// Lets one operation use the engine at a time, dictation first (PRD, section 5).
///
/// Waiting dictation work always runs before waiting file or application audio work. A file
/// is transcribed chunk by chunk, so a dictation waits for one chunk at most.
public actor TranscriptionQueue {
  public enum Priority: Sendable, Equatable {
    case dictation
    case background
  }

  private var busy = false
  private var dictationWaiters: [CheckedContinuation<Void, Never>] = []
  private var backgroundWaiters: [CheckedContinuation<Void, Never>] = []

  public init() {}

  /// Operations waiting for the engine.
  var waitingCount: Int { dictationWaiters.count + backgroundWaiters.count }

  /// Runs `operation` once every earlier or higher-priority operation has finished.
  public func run<Value: Sendable>(
    priority: Priority,
    _ operation: @Sendable () async throws -> Value
  ) async throws -> Value {
    await acquire(priority)
    defer { release() }
    try Task.checkCancellation()
    return try await operation()
  }

  private func acquire(_ priority: Priority) async {
    guard busy else {
      busy = true
      return
    }
    await withCheckedContinuation { continuation in
      switch priority {
      case .dictation: dictationWaiters.append(continuation)
      case .background: backgroundWaiters.append(continuation)
      }
    }
  }

  /// Hands the engine to the next waiter, which keeps `busy` set.
  private func release() {
    if !dictationWaiters.isEmpty {
      dictationWaiters.removeFirst().resume()
    } else if !backgroundWaiters.isEmpty {
      backgroundWaiters.removeFirst().resume()
    } else {
      busy = false
    }
  }
}

/// An engine whose calls go through a `TranscriptionQueue` at a fixed priority.
public struct QueuedEngine: SpeechEngine {
  public let engine: any SpeechEngine
  public let queue: TranscriptionQueue
  public let priority: TranscriptionQueue.Priority

  public init(
    _ engine: any SpeechEngine, queue: TranscriptionQueue, priority: TranscriptionQueue.Priority
  ) {
    self.engine = engine
    self.queue = queue
    self.priority = priority
  }

  public var info: EngineInfo { engine.info }

  public func transcribe(_ pcm16kMono: [Float]) async throws -> Transcript {
    try await queue.run(priority: priority) { try await engine.transcribe(pcm16kMono) }
  }
}
