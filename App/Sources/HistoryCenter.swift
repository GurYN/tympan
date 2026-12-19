import Foundation
import OSLog
import Observation
import TympanCore
import TympanHistory

/// The history as the app sees it: the store, the retention setting, and a change counter the
/// windows watch to reload (F5).
@MainActor
@Observable
final class HistoryCenter {
  /// Bumped at every change.
  private(set) var revision = 0
  /// Set when the history file cannot be opened or written.
  private(set) var lastError: String?

  @ObservationIgnored private let settings: AppSettings
  @ObservationIgnored private let store: HistoryStore?
  @ObservationIgnored private let log = Logger(
    subsystem: "com.vincidev.tympan", category: "history")

  init(settings: AppSettings) {
    self.settings = settings
    do {
      // TYMPAN_HISTORY_PATH points the app at another history file, for demonstrations.
      let custom = ProcessInfo.processInfo.environment["TYMPAN_HISTORY_PATH"]
      store = try HistoryStore(
        url: custom.map { URL(fileURLWithPath: $0) } ?? HistoryStore.defaultURL)
    } catch {
      store = nil
      lastError = String(describing: error)
    }
    applyRetention()
  }

  /// Keeps a transcription, unless the history is off. Returns its identifier.
  @discardableResult
  func record(source: HistorySource, name: String = "", duration: Double, transcript: Transcript)
    -> Int64?
  {
    guard settings.historyRetention != .none, !transcript.text.isEmpty else { return nil }
    let id = run {
      try $0.add(source: source, sourceName: name, duration: duration, transcript: transcript)
    }
    applyRetention()
    return id
  }

  /// Removes what is older than the retention setting (F5.3).
  func applyRetention() {
    guard let days = settings.historyRetention.days else { return }
    let limit = Date.now.addingTimeInterval(-Double(days) * 86_400)
    if let removed = run({ try $0.purge(olderThan: limit) }), removed > 0 {
      log.info("History: \(removed) entries past the retention removed")
    }
  }

  func summaries(matching query: String) -> [HistorySummary] {
    (try? store?.summaries(matching: query)) ?? []
  }

  func entry(id: Int64) -> HistoryEntry? {
    (try? store?.entry(id: id)) ?? nil
  }

  var count: Int {
    (try? store?.count()) ?? 0
  }

  func delete(id: Int64) {
    run { try $0.delete(id: id) }
  }

  func deleteAll() {
    run { try $0.deleteAll() }
  }

  /// Runs a change on the store, records a failure and tells the windows to reload.
  @discardableResult
  private func run<Value>(_ change: (HistoryStore) throws -> Value) -> Value? {
    guard let store else { return nil }
    defer { revision += 1 }
    do {
      let value = try change(store)
      lastError = nil
      return value
    } catch {
      lastError = String(describing: error)
      log.error("History: \(String(describing: error), privacy: .public)")
      return nil
    }
  }
}
