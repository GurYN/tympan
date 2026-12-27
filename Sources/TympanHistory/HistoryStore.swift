import Foundation
import GRDB
import TympanCore

/// Where a transcription came from.
public enum HistorySource: String, Sendable, CaseIterable, Codable {
  case dictation
  case file
  case application
  /// What was said during a live translation.
  case live
}

/// One line of the history list: everything but the full text and the words.
public struct HistorySummary: Identifiable, Sendable, Equatable {
  public var id: Int64
  public var date: Date
  public var source: HistorySource
  /// File or application name; empty for a dictation.
  public var sourceName: String
  /// Seconds of audio.
  public var duration: Double
  /// The start of the text.
  public var preview: String
}

/// A stored transcription (F5.1).
public struct HistoryEntry: Identifiable, Sendable, Equatable {
  public var id: Int64
  public var date: Date
  public var source: HistorySource
  public var sourceName: String
  public var duration: Double
  public var transcript: Transcript
  /// Its translations, by language identifier ("fr"): the translation of each sentence, by
  /// the sentence's text.
  public var translations: [String: [String: String]] = [:]
  /// Where the file that was transcribed is, as a bookmark: it still finds a file that was
  /// moved or renamed. Nil for what did not come from a file.
  public var sourceFile: Data?
  /// The colors chosen for its speakers, by number; the others have the color of their turn.
  public var speakerColors: [Int: SubtitleColor] = [:]
}

public enum HistoryError: Error, Equatable, CustomStringConvertible {
  case cannotOpen(path: String, reason: String)
  case database(reason: String)

  public var description: String {
    switch self {
    case .cannotOpen(let path, let reason): "Cannot open the history at \(path): \(reason)"
    case .database(let reason): "History error: \(reason)"
    }
  }
}

/// The transcription history, in a local SQLite file (F5).
///
/// Every change is one transaction: quitting in the middle of a write leaves the file as it was
/// before that write (N10).
public final class HistoryStore: Sendable {
  private let database: DatabaseQueue

  /// `~/Library/Application Support/Tympan/history.sqlite` (PRD, section 7).
  public static var defaultURL: URL {
    let base =
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(
        "Library/Application Support")
    return base.appendingPathComponent("Tympan/history.sqlite")
  }

  /// Opens the history file, creating it and its folder if needed.
  /// What was said is private: only the owner of the file may read it, not the other accounts
  /// of the Mac.
  private static func restrictAccess(to url: URL) {
    for suffix in ["", "-wal", "-shm"] {
      try? FileManager.default.setAttributes(
        [.posixPermissions: 0o600], ofItemAtPath: url.path + suffix)
    }
  }

  public init(url: URL) throws(HistoryError) {
    do {
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      database = try DatabaseQueue(path: url.path)
      try Self.migrator.migrate(database)
      Self.restrictAccess(to: url)
    } catch {
      throw .cannotOpen(path: url.path, reason: String(describing: error))
    }
  }

  /// A history kept in memory, for tests.
  public init() throws(HistoryError) {
    do {
      database = try DatabaseQueue()
      try Self.migrator.migrate(database)
    } catch {
      throw .cannotOpen(path: ":memory:", reason: String(describing: error))
    }
  }

  private static var migrator: DatabaseMigrator {
    var migrator = DatabaseMigrator()
    migrator.registerMigration("v1") { db in
      try db.execute(
        sql: """
          CREATE TABLE entry (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            date DATETIME NOT NULL,
            source TEXT NOT NULL,
            sourceName TEXT NOT NULL,
            duration DOUBLE NOT NULL,
            text TEXT NOT NULL,
            words BLOB NOT NULL
          );
          CREATE INDEX entry_date ON entry(date);

          -- Full-text index over the text and the source name, kept in step by triggers.
          CREATE VIRTUAL TABLE entry_fts USING fts5(
            text, sourceName, content='entry', content_rowid='id',
            tokenize='unicode61 remove_diacritics 2'
          );
          CREATE TRIGGER entry_ai AFTER INSERT ON entry BEGIN
            INSERT INTO entry_fts(rowid, text, sourceName)
            VALUES (new.id, new.text, new.sourceName);
          END;
          CREATE TRIGGER entry_ad AFTER DELETE ON entry BEGIN
            INSERT INTO entry_fts(entry_fts, rowid, text, sourceName)
            VALUES ('delete', old.id, old.text, old.sourceName);
          END;
          """)
    }
    migrator.registerMigration("v2") { db in
      try db.execute(
        sql: """
          -- The names given to the speakers, as JSON: {"1": "John"}.
          ALTER TABLE entry ADD COLUMN speakers TEXT NOT NULL DEFAULT '{}';

          -- A transcript can now be corrected: the index follows.
          CREATE TRIGGER entry_au AFTER UPDATE ON entry BEGIN
            INSERT INTO entry_fts(entry_fts, rowid, text, sourceName)
            VALUES ('delete', old.id, old.text, old.sourceName);
            INSERT INTO entry_fts(rowid, text, sourceName)
            VALUES (new.id, new.text, new.sourceName);
          END;
          """)
    }
    migrator.registerMigration("v3") { db in
      try db.execute(
        sql: """
          -- A translation of an entry: {"A sentence.": "Une phrase."}, one row a language.
          CREATE TABLE translation (
            entry INTEGER NOT NULL REFERENCES entry(id) ON DELETE CASCADE,
            language TEXT NOT NULL,
            lines TEXT NOT NULL,
            PRIMARY KEY (entry, language)
          );
          """)
    }
    migrator.registerMigration("v4") { db in
      try db.execute(
        sql: """
          -- Full-text index over the translations, one row a translation, so that the
          -- history is also found by what it says in another language.
          CREATE VIRTUAL TABLE translation_fts USING fts5(
            text, entry UNINDEXED, language UNINDEXED,
            tokenize='unicode61 remove_diacritics 2'
          );
          INSERT INTO translation_fts(text, entry, language)
          SELECT (SELECT group_concat(value, char(10)) FROM json_each(translation.lines)),
            entry, language
          FROM translation WHERE json_valid(lines);
          -- Also when the entry goes, and its translations with it.
          CREATE TRIGGER translation_ad AFTER DELETE ON translation BEGIN
            DELETE FROM translation_fts WHERE entry = old.entry AND language = old.language;
          END;
          """)
    }
    migrator.registerMigration("v5") { db in
      try db.execute(
        sql: """
          -- Where the transcribed file is, as a bookmark, to open its video again.
          ALTER TABLE entry ADD COLUMN sourceFile BLOB;

          -- The subtitles laid over the video of an entry and their look, as JSON.
          CREATE TABLE subtitles (
            entry INTEGER PRIMARY KEY REFERENCES entry(id) ON DELETE CASCADE,
            document TEXT NOT NULL
          );
          """)
    }
    migrator.registerMigration("v6") { db in
      try db.execute(
        sql: """
          -- The colors chosen for the speakers, as JSON: {"1": {"red": 1, "green": 0, …}}.
          ALTER TABLE entry ADD COLUMN speakerColors TEXT NOT NULL DEFAULT '{}';
          """)
    }
    return migrator
  }

  /// Keeps the colors chosen for the speakers of an entry.
  public func setSpeakerColors(id: Int64, to colors: [Int: SubtitleColor]) throws(HistoryError) {
    try perform { database in
      let json = String(decoding: try JSONEncoder().encode(colors), as: UTF8.self)
      try database.write { db in
        try db.execute(
          sql: "UPDATE entry SET speakerColors = ? WHERE id = ?", arguments: [json, id])
      }
    }
  }

  /// Keeps where the file of an entry is, in place of an earlier location.
  public func setSourceFile(id: Int64, to bookmark: Data?) throws(HistoryError) {
    try perform { database in
      try database.write { db in
        try db.execute(
          sql: "UPDATE entry SET sourceFile = ? WHERE id = ?", arguments: [bookmark, id])
      }
    }
  }

  /// Keeps the subtitles of an entry, in place of earlier ones.
  public func saveSubtitles(id: Int64, _ document: SubtitleDocument) throws(HistoryError) {
    try perform { database in
      let json = String(decoding: try JSONEncoder().encode(document), as: UTF8.self)
      try database.write { db in
        try db.execute(
          // Nothing is kept for an entry that was deleted meanwhile.
          sql: """
            INSERT OR REPLACE INTO subtitles (entry, document)
            SELECT ?, ? WHERE EXISTS (SELECT 1 FROM entry WHERE id = ?)
            """,
          arguments: [id, json, id])
      }
    }
  }

  /// The subtitles kept for an entry; nil when it has none, or none that can be read.
  public func subtitles(id: Int64) throws(HistoryError) -> SubtitleDocument? {
    try perform { database in
      try database.read { db in
        guard
          let json = try String.fetchOne(
            db, sql: "SELECT document FROM subtitles WHERE entry = ?", arguments: [id])
        else { return nil }
        return try? JSONDecoder().decode(SubtitleDocument.self, from: Data(json.utf8))
      }
    }
  }

  /// Keeps the translation of an entry into a language, in place of an earlier one.
  public func saveTranslation(id: Int64, language: String, lines: [String: String])
    throws(HistoryError)
  {
    try perform { database in
      let json = String(decoding: try JSONEncoder().encode(lines), as: UTF8.self)
      try database.write { db in
        try db.execute(
          // Nothing is kept for an entry that was deleted meanwhile.
          sql: """
            INSERT OR REPLACE INTO translation (entry, language, lines)
            SELECT ?, ?, ? WHERE EXISTS (SELECT 1 FROM entry WHERE id = ?)
            """,
          arguments: [id, language, json, id])
        // The index follows. Replacing a row does not run its triggers.
        try db.execute(
          sql: "DELETE FROM translation_fts WHERE entry = ? AND language = ?",
          arguments: [id, language])
        try db.execute(
          sql: """
            INSERT INTO translation_fts(text, entry, language)
            SELECT (SELECT group_concat(value, char(10)) FROM json_each(lines)), entry, language
            FROM translation WHERE entry = ? AND language = ?
            """,
          arguments: [id, language])
      }
    }
  }

  /// The translation of an entry into a language, empty when it has none; nil when the
  /// entry is gone.
  public func translation(id: Int64, language: String) throws(HistoryError) -> [String: String]? {
    try perform { database in
      try database.read { db in
        guard
          try Bool.fetchOne(db, sql: "SELECT 1 FROM entry WHERE id = ?", arguments: [id])
            != nil
        else { return nil }
        guard
          let lines = try String.fetchOne(
            db, sql: "SELECT lines FROM translation WHERE entry = ? AND language = ?",
            arguments: [id, language])
        else { return [:] }
        return try JSONDecoder().decode([String: String].self, from: Data(lines.utf8))
      }
    }
  }

  public func deleteTranslation(id: Int64, language: String) throws(HistoryError) {
    try perform { database in
      try database.write { db in
        try db.execute(
          sql: "DELETE FROM translation WHERE entry = ? AND language = ?",
          arguments: [id, language])
      }
    }
  }

  /// Stores a transcription and returns its identifier.
  @discardableResult
  public func add(
    date: Date = .now, source: HistorySource, sourceName: String = "", duration: Double,
    transcript: Transcript, sourceFile: Data? = nil
  ) throws(HistoryError) -> Int64 {
    try perform { database in
      let words = try JSONEncoder().encode(transcript.words)
      let speakers = try Self.json(transcript.speakerNames)
      return try database.write { db in
        try db.execute(
          sql: """
            INSERT INTO entry
              (date, source, sourceName, duration, text, words, speakers, sourceFile)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """,
          arguments: [
            date, source.rawValue, sourceName, duration, transcript.text, words, speakers,
            sourceFile,
          ])
        return db.lastInsertedRowID
      }
    }
  }

  /// Replaces the transcript of an entry, after its speakers were corrected or named.
  public func update(id: Int64, transcript: Transcript) throws(HistoryError) {
    try perform { database in
      let words = try JSONEncoder().encode(transcript.words)
      let speakers = try Self.json(transcript.speakerNames)
      try database.write { db in
        try db.execute(
          sql: "UPDATE entry SET text = ?, words = ?, speakers = ? WHERE id = ?",
          arguments: [transcript.text, words, speakers, id])
      }
    }
  }

  /// Gives an entry another title. An empty one brings back the name of its kind.
  public func rename(id: Int64, to name: String) throws(HistoryError) {
    try perform { database in
      try database.write { db in
        try db.execute(
          sql: "UPDATE entry SET sourceName = ? WHERE id = ?",
          arguments: [name.trimmingCharacters(in: .whitespacesAndNewlines), id])
      }
    }
  }

  private static func json(_ names: [Int: String]) throws -> String {
    String(decoding: try JSONEncoder().encode(names), as: UTF8.self)
  }

  /// The languages in which the translations of an entry contain every word of a query.
  public func translations(of id: Int64, matching query: String) throws(HistoryError) -> [String] {
    guard let pattern = Self.matchPattern(for: query) else { return [] }
    return try perform { database in
      try database.read { db in
        try String.fetchAll(
          db,
          sql: """
            SELECT language FROM translation_fts
            WHERE translation_fts MATCH ? AND entry = ? ORDER BY language
            """, arguments: [pattern, id])
      }
    }
  }

  /// The entries, newest first. With a query, only those whose text, source name or one
  /// translation contains every word of it; the last word may be a beginning (F5.2).
  public func summaries(matching query: String = "", limit: Int = 500) throws(HistoryError)
    -> [HistorySummary]
  {
    try perform { database in
      try database.read { db in
        let columns = "id, date, source, sourceName, duration, substr(text, 1, 240) AS preview"
        let rows: [Row]
        if let pattern = Self.matchPattern(for: query) {
          rows = try Row.fetchAll(
            db,
            sql: """
              SELECT \(columns) FROM entry
              WHERE id IN (SELECT rowid FROM entry_fts WHERE entry_fts MATCH ?)
                OR id IN (SELECT entry FROM translation_fts WHERE translation_fts MATCH ?)
              ORDER BY date DESC, id DESC LIMIT ?
              """, arguments: [pattern, pattern, limit])
        } else {
          rows = try Row.fetchAll(
            db, sql: "SELECT \(columns) FROM entry ORDER BY date DESC, id DESC LIMIT ?",
            arguments: [limit])
        }
        return rows.map { row in
          HistorySummary(
            id: row["id"], date: row["date"],
            source: HistorySource(rawValue: row["source"]) ?? .file,
            sourceName: row["sourceName"], duration: row["duration"], preview: row["preview"])
        }
      }
    }
  }

  /// The full entry, with its words, or nil if it was deleted.
  public func entry(id: Int64) throws(HistoryError) -> HistoryEntry? {
    try perform { database in
      try database.read { db in
        guard
          let row = try Row.fetchOne(db, sql: "SELECT * FROM entry WHERE id = ?", arguments: [id])
        else { return nil }
        let words = try JSONDecoder().decode([Word].self, from: row["words"] as Data)
        let names = try JSONDecoder().decode(
          [Int: String].self, from: Data((row["speakers"] as String).utf8))
        var translations: [String: [String: String]] = [:]
        for kept in try Row.fetchAll(
          db, sql: "SELECT language, lines FROM translation WHERE entry = ?", arguments: [id])
        {
          // A translation that cannot be read is left out: the transcript is still shown.
          translations[kept["language"]] = try? JSONDecoder().decode(
            [String: String].self, from: Data((kept["lines"] as String).utf8))
        }
        // Colors that cannot be read are the ones of their turn again.
        let colors =
          (try? JSONDecoder().decode(
            [Int: SubtitleColor].self, from: Data((row["speakerColors"] as String).utf8))) ?? [:]
        return HistoryEntry(
          id: row["id"], date: row["date"],
          source: HistorySource(rawValue: row["source"]) ?? .file,
          sourceName: row["sourceName"], duration: row["duration"],
          transcript: Transcript(text: row["text"], words: words, speakerNames: names),
          translations: translations, sourceFile: row["sourceFile"], speakerColors: colors)
      }
    }
  }

  public func delete(id: Int64) throws(HistoryError) {
    try perform { database in
      try database.write { db in
        try db.execute(sql: "DELETE FROM entry WHERE id = ?", arguments: [id])
      }
    }
  }

  /// Removes every entry (F5.2).
  public func deleteAll() throws(HistoryError) {
    try perform { database in
      try database.write { db in try db.execute(sql: "DELETE FROM entry") }
      // Outside the transaction: gives the freed pages back to the file system.
      try database.writeWithoutTransaction { db in try db.execute(sql: "VACUUM") }
    }
  }

  /// Removes the entries older than `date` and returns how many (F5.3).
  @discardableResult
  public func purge(olderThan date: Date) throws(HistoryError) -> Int {
    try perform { database in
      try database.write { db in
        try db.execute(sql: "DELETE FROM entry WHERE date < ?", arguments: [date])
        return db.changesCount
      }
    }
  }

  /// The identifiers of every entry, to tell which kept recordings still have one.
  public func identifiers() throws(HistoryError) -> Set<Int64> {
    try perform { database in
      try database.read { db in try Set(Int64.fetchAll(db, sql: "SELECT id FROM entry")) }
    }
  }

  public func count() throws(HistoryError) -> Int {
    try perform { database in
      try database.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM entry") ?? 0 }
    }
  }

  /// The full-text pattern for what the user typed: every word required, as a prefix.
  /// Words are quoted, so nothing typed is read as search syntax.
  static func matchPattern(for query: String) -> String? {
    let words = query.split { !($0.isLetter || $0.isNumber) }
    guard !words.isEmpty else { return nil }
    return words.map { "\"\($0)\"*" }.joined(separator: " ")
  }

  private func perform<Value>(_ work: (DatabaseQueue) throws -> Value) throws(HistoryError)
    -> Value
  {
    do {
      return try work(database)
    } catch {
      throw .database(reason: String(describing: error))
    }
  }
}
