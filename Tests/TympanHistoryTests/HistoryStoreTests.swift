import Foundation
import Testing
import TympanCore

@testable import TympanHistory

@Suite struct HistoryStoreTests {
  private func transcript(_ text: String) -> Transcript {
    let words = text.split(separator: " ").enumerated().map { index, word in
      Word(text: String(word), start: Double(index), end: Double(index) + 0.5)
    }
    return Transcript(text: text, words: words)
  }

  private func day(_ offset: Int) -> Date {
    Date(timeIntervalSince1970: 1_800_000_000 + Double(offset) * 86_400)
  }

  @Test func theLocationOfTheFileIsKeptAndCanBeReplaced() throws {
    let store = try HistoryStore()
    let id = try store.add(
      source: .file, sourceName: "talk.mp4", duration: 2, transcript: transcript("Good day."),
      sourceFile: Data([1, 2, 3]))
    let dictation = try store.add(
      source: .dictation, duration: 2, transcript: transcript("Good day."))

    #expect(try store.entry(id: id)?.sourceFile == Data([1, 2, 3]))
    #expect(try store.entry(id: dictation)?.sourceFile == nil)

    try store.setSourceFile(id: id, to: Data([4]))
    #expect(try store.entry(id: id)?.sourceFile == Data([4]))
  }

  @Test func theColorsOfTheSpeakersAreKept() throws {
    let store = try HistoryStore()
    let id = try store.add(source: .file, duration: 2, transcript: transcript("Good day."))
    #expect(try store.entry(id: id)?.speakerColors == [:])

    let red = SubtitleColor(red: 1, green: 0, blue: 0)
    try store.setSpeakerColors(id: id, to: [2: red])
    #expect(try store.entry(id: id)?.speakerColors == [2: red])
    // The transcript can still be corrected without losing them.
    try store.update(id: id, transcript: transcript("Good day to you."))
    #expect(try store.entry(id: id)?.speakerColors == [2: red])
  }

  @Test func subtitlesAreKeptWithTheirEntryAndGoWithIt() throws {
    let store = try HistoryStore()
    let id = try store.add(source: .file, duration: 2, transcript: transcript("Good day."))
    #expect(try store.subtitles(id: id) == nil)

    var document = SubtitleDocument(cues: [SubtitleCue(text: "Good day.", start: 0, end: 1.5)])
    try store.saveSubtitles(id: id, document)
    document.style.fontSize = 0.08
    try store.saveSubtitles(id: id, document)
    #expect(try store.subtitles(id: id) == document)

    try store.delete(id: id)
    #expect(try store.subtitles(id: id) == nil)
    // Kept for an entry that is gone: nothing happens.
    try store.saveSubtitles(id: id, document)
    #expect(try store.subtitles(id: id) == nil)
  }

  @Test func aTranslationIsKeptByLanguageAndGoesWithItsEntry() throws {
    let store = try HistoryStore()
    let id = try store.add(source: .dictation, duration: 2, transcript: transcript("Good day."))
    #expect(try store.entry(id: id)?.translations == [:])

    try store.saveTranslation(id: id, language: "fr", lines: ["Good day.": "Bonne journée."])
    try store.saveTranslation(id: id, language: "de", lines: ["Good day.": "Guten Tag."])
    try store.saveTranslation(id: id, language: "fr", lines: ["Good day.": "Bonjour."])
    #expect(
      try store.entry(id: id)?.translations == [
        "fr": ["Good day.": "Bonjour."], "de": ["Good day.": "Guten Tag."],
      ])

    try store.deleteTranslation(id: id, language: "de")
    #expect(try store.entry(id: id)?.translations.keys.sorted() == ["fr"])

    #expect(try store.translation(id: id, language: "fr") == ["Good day.": "Bonjour."])
    #expect(try store.translation(id: id, language: "de") == [:])

    try store.delete(id: id)
    // Kept for an entry that is gone: nothing happens.
    try store.saveTranslation(id: id, language: "fr", lines: ["Good day.": "Bonjour."])
    #expect(try store.translation(id: id, language: "fr") == nil)
    let other = try store.add(source: .dictation, duration: 2, transcript: transcript("Hello."))
    #expect(try store.entry(id: other)?.translations == [:])
  }

  @Test func keepsDateSourceDurationTextAndWords() throws {
    let store = try HistoryStore()
    let spoken = transcript("Bonjour à tous, ceci est un essai.")
    let id = try store.add(
      date: day(0), source: .file, sourceName: "réunion.m4a", duration: 12.5, transcript: spoken)

    let entry = try #require(try store.entry(id: id))
    #expect(entry.date == day(0))
    #expect(entry.source == .file)
    #expect(entry.sourceName == "réunion.m4a")
    #expect(entry.duration == 12.5)
    #expect(entry.transcript == spoken)
    #expect(try store.count() == 1)
  }

  @Test func keepsCorrectedSpeakersAndTheirNamesSearchable() throws {
    let store = try HistoryStore()
    var spoken = transcript("Bonjour à tous")
    let id = try store.add(source: .application, duration: 3, transcript: spoken)

    spoken.setSpeaker(nil, fromWord: 1)
    spoken.renameSpeaker(2, to: "Margaux")
    try store.update(id: id, transcript: spoken)

    let entry = try #require(try store.entry(id: id))
    #expect(entry.transcript == spoken)
    #expect(entry.transcript.text == "Speaker 1: Bonjour\n\nMargaux: à tous")
    #expect(try store.summaries(matching: "margaux").map(\.id) == [id])
    #expect(try store.count() == 1)
  }

  @Test func aRenamedEntryIsFoundByItsNewTitleOnly() throws {
    let store = try HistoryStore()
    let id = try store.add(
      source: .file, sourceName: "réunion.m4a", duration: 3, transcript: transcript("Bonjour"))

    try store.rename(id: id, to: "  Comité de pilotage \n")

    let entry = try #require(try store.entry(id: id))
    #expect(entry.sourceName == "Comité de pilotage")
    #expect(entry.transcript == transcript("Bonjour"))
    #expect(try store.summaries(matching: "pilotage").map(\.id) == [id])
    #expect(try store.summaries(matching: "réunion").isEmpty)
  }

  @Test func theFileIsReadableByItsOwnerOnly() throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("tympan-history-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("history.sqlite")
    let store = try HistoryStore(url: url)
    try store.add(
      source: .dictation, sourceName: "", duration: 1, transcript: transcript("Bonjour"))

    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    #expect(attributes[.posixPermissions] as? Int == 0o600)
  }

  @Test func listsNewestFirst() throws {
    let store = try HistoryStore()
    try store.add(date: day(0), source: .dictation, duration: 1, transcript: transcript("first"))
    try store.add(date: day(2), source: .dictation, duration: 1, transcript: transcript("third"))
    try store.add(date: day(1), source: .dictation, duration: 1, transcript: transcript("second"))

    #expect(try store.summaries().map(\.preview) == ["third", "second", "first"])
    #expect(try store.summaries(limit: 2).count == 2)
  }

  @Test func searchesTextAndSourceNameIgnoringCaseAndAccents() throws {
    let store = try HistoryStore()
    try store.add(
      date: day(0), source: .dictation, duration: 3,
      transcript: transcript("Le soleil se lève sur la ville."))
    try store.add(
      date: day(1), source: .file, sourceName: "interview.mp3", duration: 60,
      transcript: transcript("The bakeries open their doors."))

    #expect(try store.summaries(matching: "SOLEIL").count == 1)
    #expect(try store.summaries(matching: "leve").count == 1)
    #expect(try store.summaries(matching: "baker").count == 1)
    #expect(try store.summaries(matching: "interview").first?.sourceName == "interview.mp3")
    // Every word is required.
    #expect(try store.summaries(matching: "soleil doors").isEmpty)
    #expect(try store.summaries(matching: "soleil ville").count == 1)
    #expect(try store.summaries(matching: "   ").count == 2)
  }

  @Test func aTranslationIsSearchedWithItsEntry() throws {
    let store = try HistoryStore()
    let id = try store.add(source: .dictation, duration: 2, transcript: transcript("Good day."))
    let other = try store.add(source: .dictation, duration: 2, transcript: transcript("Night."))
    try store.saveTranslation(id: id, language: "fr", lines: ["Good day.": "Bonne journée."])
    try store.saveTranslation(id: id, language: "de", lines: ["Good day.": "Guten Tag."])

    #expect(try store.summaries(matching: "journee").map(\.id) == [id])
    #expect(try store.summaries(matching: "guten ta").map(\.id) == [id])
    #expect(try store.summaries(matching: "good").map(\.id) == [id])
    #expect(try store.translations(of: id, matching: "tag") == ["de"])
    #expect(try store.translations(of: other, matching: "tag").isEmpty)
    #expect(try store.translations(of: id, matching: " ").isEmpty)

    // Translated again: only what it says now is found.
    try store.saveTranslation(id: id, language: "fr", lines: ["Good day.": "Bonjour."])
    #expect(try store.summaries(matching: "journee").isEmpty)
    #expect(try store.summaries(matching: "bonjour").map(\.id) == [id])

    try store.deleteTranslation(id: id, language: "fr")
    #expect(try store.summaries(matching: "bonjour").isEmpty)
    try store.delete(id: id)
    #expect(try store.summaries(matching: "guten").isEmpty)
    try store.saveTranslation(id: id, language: "de", lines: ["Good day.": "Guten Tag."])
    #expect(try store.summaries(matching: "guten").isEmpty)
  }

  @Test func searchTextIsNeverReadAsSyntax() throws {
    let store = try HistoryStore()
    try store.add(date: day(0), source: .dictation, duration: 1, transcript: transcript("a b"))
    for query in ["\"", "a OR", "NEAR(", "text:a", "a*", "-", "(a"] {
      _ = try store.summaries(matching: query)
    }
    #expect(HistoryStore.matchPattern(for: "l'été \"chaud\"") == "\"l\"* \"été\"* \"chaud\"*")
    #expect(HistoryStore.matchPattern(for: "?!") == nil)
  }

  @Test func deletesOneEntryAndItsIndex() throws {
    let store = try HistoryStore()
    let kept = try store.add(source: .dictation, duration: 1, transcript: transcript("keep me"))
    let removed = try store.add(source: .dictation, duration: 1, transcript: transcript("drop me"))

    try store.delete(id: removed)

    #expect(try store.entry(id: removed) == nil)
    #expect(try store.summaries().map(\.id) == [kept])
    #expect(try store.summaries(matching: "drop").isEmpty)
    #expect(try store.summaries(matching: "keep").count == 1)
  }

  @Test func purgesByAgeAndCompletely() throws {
    let store = try HistoryStore()
    try store.add(date: day(0), source: .dictation, duration: 1, transcript: transcript("old"))
    try store.add(date: day(10), source: .dictation, duration: 1, transcript: transcript("recent"))

    #expect(try store.purge(olderThan: day(5)) == 1)
    #expect(try store.summaries().map(\.preview) == ["recent"])
    #expect(try store.summaries(matching: "old").isEmpty)

    try store.deleteAll()
    #expect(try store.count() == 0)
    #expect(try store.summaries(matching: "recent").isEmpty)
  }

  @Test func survivesReopeningTheFile() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
      "tympan-history-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("nested/history.sqlite")

    var id: Int64 = 0
    do {
      let store = try HistoryStore(url: url)
      id = try store.add(
        source: .file, sourceName: "a.wav", duration: 2, transcript: transcript("still here"))
    }
    let reopened = try HistoryStore(url: url)
    #expect(try reopened.entry(id: id)?.transcript.text == "still here")
    #expect(try reopened.summaries(matching: "still").count == 1)
  }

  @Test func reportsAnUnusableFile() {
    let url = URL(fileURLWithPath: "/dev/null/history.sqlite")
    #expect(throws: HistoryError.self) { _ = try HistoryStore(url: url) }
  }
}
