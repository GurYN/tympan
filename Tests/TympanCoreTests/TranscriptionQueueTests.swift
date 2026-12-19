import Foundation
import Testing

@testable import TympanCore

/// Records the order in which operations ran.
actor Journal {
  private(set) var entries: [String] = []
  private(set) var running = 0
  private(set) var maxRunning = 0

  func enter(_ name: String) {
    entries.append(name)
    running += 1
    maxRunning = max(maxRunning, running)
  }

  func leave() { running -= 1 }
}

@Suite struct TranscriptionQueueTests {
  /// Waits until `count` operations are queued behind the running one.
  private func waiting(_ count: Int, in queue: TranscriptionQueue) async throws {
    while await queue.waitingCount < count {
      try await Task.sleep(for: .milliseconds(2))
    }
  }

  @Test func dictationRunsBeforeWaitingBackgroundWork() async throws {
    let queue = TranscriptionQueue()
    let journal = Journal()
    let (gate, open) = AsyncStream.makeStream(of: Void.self)

    @Sendable func work(_ name: String, _ priority: TranscriptionQueue.Priority) async throws {
      try await queue.run(priority: priority) {
        await journal.enter(name)
        // The first chunk holds the engine until the others are all queued.
        if name == "file-1" { for await _ in gate { break } }
        await journal.leave()
      }
    }

    // A file chunk holds the engine; two more chunks wait, then a dictation arrives.
    async let first: Void = work("file-1", .background)
    while await journal.entries.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
    async let second: Void = work("file-2", .background)
    try await waiting(1, in: queue)
    async let third: Void = work("file-3", .background)
    try await waiting(2, in: queue)
    async let dictation: Void = work("dictation", .dictation)
    try await waiting(3, in: queue)
    open.yield()
    _ = try await (first, second, third, dictation)

    #expect(await journal.entries == ["file-1", "dictation", "file-2", "file-3"])
    #expect(await journal.maxRunning == 1)
  }

  @Test func returnsValuesAndPropagatesErrors() async throws {
    struct Failure: Error {}
    let queue = TranscriptionQueue()

    #expect(try await queue.run(priority: .dictation) { 42 } == 42)
    await #expect(throws: Failure.self) {
      try await queue.run(priority: .background) { throw Failure() }
    }
    // A failed operation releases the engine.
    #expect(try await queue.run(priority: .background) { "next" } == "next")
  }

  @Test func queuedEngineGoesThroughTheQueue() async throws {
    let engine = QueuedEngine(
      FakeEngine(text: "one two"), queue: TranscriptionQueue(), priority: .dictation)
    let transcript = try await engine.transcribe([Float](repeating: 0.1, count: 16_000))

    #expect(transcript.text == "one two")
    #expect(engine.info.name == "FakeEngine")
  }
}
