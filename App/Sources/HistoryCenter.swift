import Foundation
import OSLog
import Observation
import TympanAudio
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
  /// The recordings kept to listen again, one file per entry, beside the history file.
  @ObservationIgnored private let audioDirectory: URL
  @ObservationIgnored private let log = Logger(
    subsystem: "com.vincidev.tympan", category: "history")

  /// The history file. TYMPAN_HISTORY_PATH points the app at another one, for demonstrations.
  /// A debug build keeps its own, in `Tympan Dev`, so that a format still being worked on never
  /// reaches the history of the installed app, and the two never write the same file.
  nonisolated static var historyURL: URL {
    if let path = ProcessInfo.processInfo.environment["TYMPAN_HISTORY_PATH"] {
      return URL(fileURLWithPath: path)
    }
    #if DEBUG
      return HistoryStore.defaultURL.deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Tympan Dev/history.sqlite")
    #else
      return HistoryStore.defaultURL
    #endif
  }

  init(settings: AppSettings) {
    self.settings = settings
    audioDirectory = Self.historyURL.deletingLastPathComponent()
      .appendingPathComponent("audio", isDirectory: true)
    do {
      store = try HistoryStore(url: Self.historyURL)
    } catch {
      store = nil
      lastError = String(describing: error)
    }
    applyRetention()
  }

  /// Keeps a transcription, unless the history is off. Returns its identifier.
  @discardableResult
  /// `file` is the file that was transcribed: its location is kept, to open its video again.
  func record(
    source: HistorySource, name: String = "", duration: Double, transcript: Transcript,
    file: URL? = nil
  ) -> Int64? {
    guard settings.historyRetention != .none, !transcript.text.isEmpty else { return nil }
    let id = run {
      try $0.add(
        source: source, sourceName: name, duration: duration, transcript: transcript,
        sourceFile: file.flatMap(Self.bookmark))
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
      removeOrphanAudio()
    }
  }

  // MARK: Transcribed files and their subtitles

  /// A bookmark still finds a file that was moved or renamed, which a path does not.
  private static func bookmark(of url: URL) -> Data? {
    try? url.bookmarkData()
  }

  /// Where the file of an entry is now; nil when Tympan was never told, or the file is gone.
  func sourceFile(of entry: HistoryEntry) -> URL? {
    guard let bookmark = entry.sourceFile else { return nil }
    var isStale = false
    guard
      let url = try? URL(
        resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
        bookmarkDataIsStale: &isStale),
      FileManager.default.fileExists(atPath: url.path)
    else { return nil }
    // The file moved: the bookmark is made again from where it is now, once.
    if isStale, let renewed = Self.bookmark(of: url), renewed != bookmark {
      run { try $0.setSourceFile(id: entry.id, to: renewed) }
    }
    return url
  }

  /// True when the file of an entry is a video, going by its name: the file as it is called
  /// now, or, for one transcribed before Tympan kept its location, as it was called then.
  func isVideo(_ entry: HistoryEntry) -> Bool {
    guard entry.source == .file else { return false }
    let name = sourceFile(of: entry)?.lastPathComponent ?? entry.sourceName
    return ["mp4", "mov", "m4v"].contains((name as NSString).pathExtension.lowercased())
  }

  func setSourceFile(_ url: URL, of id: Int64) {
    // A location that cannot be kept does not erase the one that was.
    guard let bookmark = Self.bookmark(of: url) else { return }
    run { try $0.setSourceFile(id: id, to: bookmark) }
  }

  func subtitles(of id: Int64) -> SubtitleDocument? {
    (try? store?.subtitles(id: id)) ?? nil
  }

  /// Keeps the subtitles of an entry. The windows are not told: none of them shows subtitles
  /// but the editor that keeps them.
  func saveSubtitles(_ document: SubtitleDocument, of id: Int64) {
    do {
      try store?.saveSubtitles(id: id, document)
    } catch {
      log.error("Subtitles not kept: \(String(describing: error), privacy: .public)")
    }
  }

  // MARK: Kept recordings

  /// The recording of an entry, when its sound was kept.
  func audioURL(for id: Int64) -> URL? {
    let url = audioFile(for: id)
    return FileManager.default.fileExists(atPath: url.path) ? url : nil
  }

  /// Keeps the sound of an entry, 16 kHz mono, to listen to it again. Like the history, only
  /// the owner of the file may read it.
  func keepAudio(_ samples: [Float], for id: Int64) async {
    let url = audioFile(for: id)
    let directory = audioDirectory
    // Encoding an hour of sound takes seconds: away from the interface.
    let failure = await Task.detached(priority: .utility) { () -> String? in
      do {
        try FileManager.default.createDirectory(
          at: directory, withIntermediateDirectories: true,
          attributes: [.posixPermissions: 0o700])
        // Created empty and private first, so the sound is never readable by others.
        FileManager.default.createFile(
          atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        try AudioFileWriter.writeM4A(samples, to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return nil
      } catch {
        try? FileManager.default.removeItem(at: url)
        if case .cannotWrite(_, let reason) = error as? AudioEncodingError { return reason }
        return error.localizedDescription
      }
    }.value
    if let failure {
      log.error("Recording not kept: \(failure, privacy: .public)")
    } else if entry(id: id) == nil {
      // Deleted while its sound was being written.
      try? FileManager.default.removeItem(at: url)
    }
  }

  private func audioFile(for id: Int64) -> URL {
    audioDirectory.appendingPathComponent("\(id).m4a")
  }

  /// Removes the recordings whose entry is gone: deleted, or past the retention.
  private func removeOrphanAudio() {
    guard let store, let kept = try? store.identifiers(),
      let files = try? FileManager.default.contentsOfDirectory(
        at: audioDirectory, includingPropertiesForKeys: nil)
    else { return }
    for file in files where file.pathExtension == "m4a" {
      // Only the files Tympan names, "12.m4a": anything else in the folder is not its own.
      guard let id = Int64(file.deletingPathExtension().lastPathComponent), !kept.contains(id)
      else { continue }
      try? FileManager.default.removeItem(at: file)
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

  /// Keeps a transcript whose speakers were corrected or named.
  func update(id: Int64, transcript: Transcript) {
    run { try $0.update(id: id, transcript: transcript) }
  }

  func saveTranslation(id: Int64, language: String, lines: [String: String]) {
    run { try $0.saveTranslation(id: id, language: language, lines: lines) }
  }

  /// The translation of an entry into a language; nil when the entry is gone.
  func translation(id: Int64, language: String) -> [String: String]? {
    (try? store?.translation(id: id, language: language)) ?? nil
  }

  /// The languages in which the translations of an entry say what is searched.
  func translations(of id: Int64, matching query: String) -> [String] {
    (try? store?.translations(of: id, matching: query)) ?? []
  }

  func deleteTranslation(id: Int64, language: String) {
    run { try $0.deleteTranslation(id: id, language: language) }
  }

  /// Gives a speaker of an entry a color, in the transcript and in the subtitles alike.
  func setSpeakerColor(_ color: SubtitleColor, of speaker: Int, in id: Int64) {
    guard var colors = entry(id: id)?.speakerColors, colors[speaker] != color else { return }
    colors[speaker] = color
    run { try $0.setSpeakerColors(id: id, to: colors) }
  }

  func rename(id: Int64, to name: String) {
    run { try $0.rename(id: id, to: name) }
  }

  func delete(id: Int64) {
    run { try $0.delete(id: id) }
    removeOrphanAudio()
  }

  func deleteAll() {
    run { try $0.deleteAll() }
    removeOrphanAudio()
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
