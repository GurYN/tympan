import NaturalLanguage
import SwiftUI
import Translation
import TympanCore

/// Translates the sentences of transcripts of the history, with macOS and on this Mac, one
/// transcript after the other.
///
/// From macOS 26, and for languages that are installed, the translator makes its own
/// session and works with the window closed. Otherwise macOS only lends a session to a view:
/// the translator says which languages it needs, and the window's `translationTask` hands
/// the session to `run`.
@MainActor
@Observable
final class Translator {
  /// What the translator is doing about one entry.
  enum State: Equatable {
    case idle
    case waiting(language: String)
    case working(language: String)
    case stopping
    case failed(String)
  }

  /// A transcript to translate into a language.
  private struct Job {
    var entry: Int64
    var target: Locale.Language
    /// Its sentences, in order.
    var sentences: [String]
    /// The translations it has when its turn comes; nil when the entry is gone.
    var kept: () -> [String: String]?
    /// Words to leave as they are: the glossary.
    var terms: [String]
    var keep: ([String: String]) -> Void
  }

  /// The languages macOS translates, each once, by name.
  private(set) var languages: [Locale.Language] = []
  /// The sentences of the entry being translated, by their text, and how far it is.
  private(set) var lines: [String: String] = [:]
  /// The sentences macOS is working on.
  private(set) var atWork: Set<String> = []
  private(set) var total = 0
  private(set) var done = 0
  /// Set to ask macOS for a session; the view watches it.
  private(set) var configuration: TranslationSession.Configuration?

  private var current: Job?
  private var waiting: [Job] = []
  /// What is left of the current job: its sentences, one language they are in at a time.
  /// `installed` when the languages are on this Mac: no window is then needed to translate.
  private var passes: [(source: Locale.Language, sentences: [String], installed: Bool)] = []
  /// True once the current job got a sentence it did not have.
  private var gained = false
  private var failures: [Int64: String] = [:]
  /// Set to end the current job after the sentences macOS is working on.
  private var isStopping = false
  /// True while a session works on the current job: a second one is turned away.
  private var isRunning = false
  /// How many windows can lend a session.
  var windows = 0

  /// How far the current job is, from 0 to 1.
  var share: Double { total > 0 ? Double(done) / Double(total) : 0 }
  /// Changes when the current job ends, so that a late answer is dropped.
  private var generation = 0

  /// "French", or "Chinese (Traditional)" where the script tells two languages apart.
  static func name(_ language: Locale.Language) -> String {
    let english = Locale(identifier: "en")
    let code = language.languageCode?.identifier ?? language.minimalIdentifier
    let name = english.localizedString(forLanguageCode: code) ?? code
    guard code == "zh", let script = language.script?.identifier,
      let scriptName = english.localizedString(forScriptCode: script)
    else { return name }
    return "\(name) (\(scriptName))"
  }

  static func name(of identifier: String) -> String {
    name(Locale.Language(identifier: identifier))
  }

  func loadLanguages() async {
    guard languages.isEmpty else { return }
    // macOS lists a language once per country: one is enough to translate into it. The
    // shortest identifier is the plain language.
    var byName: [String: Locale.Language] = [:]
    for language in await Self.supported() {
      let name = Self.name(language)
      if let kept = byName[name],
        kept.minimalIdentifier.count <= language.minimalIdentifier.count
      {
        continue
      }
      byName[name] = language
    }
    languages = byName.sorted {
      $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending
    }.map(\.value)
  }

  func state(of entry: Int64?) -> State {
    guard let entry else { return .idle }
    if let current, current.entry == entry {
      return isStopping ? .stopping : .working(language: Self.name(current.target))
    }
    if let job = waiting.first(where: { $0.entry == entry }) {
      return .waiting(language: Self.name(job.target))
    }
    return failures[entry].map(State.failed) ?? .idle
  }

  /// The language an entry is being translated into, when it is the one at work.
  func workingLanguage(of entry: Int64?) -> String? {
    current.flatMap { $0.entry == entry ? $0.target.minimalIdentifier : nil }
  }

  /// A failure is told once: it goes when its transcript leaves the screen.
  func forgetFailure(of entry: Int64?) {
    if let entry { failures[entry] = nil }
  }

  /// Translates the sentences of an entry that `kept` does not hold yet, then hands every
  /// sentence of the entry to `keep`. Waits its turn when another entry is being translated.
  func translate(
    entry: Int64, segments: [Segment], into target: Locale.Language, leaving terms: [String],
    kept: @escaping () -> [String: String]?, keep: @escaping ([String: String]) -> Void
  ) {
    failures[entry] = nil
    // Asked again for the entry: the last language asked for is the one wanted.
    stop(entry)
    let job = Job(
      entry: entry, target: target, sentences: Sentences.sentences(of: segments).map(\.text),
      kept: kept, terms: terms, keep: keep)
    if current == nil {
      // Taken at once: a second request in the same turn waits behind this one.
      current = job
      Task { await start(job) }
    } else {
      waiting.append(job)
    }
  }

  /// Stops translating an entry. The sentences already done are kept, unless the
  /// translation is being deleted.
  ///
  /// macOS does not take back sentences it was given, and a session started meanwhile waits
  /// for ever: the job ends by itself after the few sentences at work.
  func stop(_ entry: Int64, keeping: Bool = true) {
    waiting.removeAll { $0.entry == entry }
    guard current?.entry == entry else { return }
    if !keeping { current?.keep = { _ in } }
    isStopping = true
  }

  /// The language an entry is being translated into, or waits to be.
  func language(of entry: Int64?) -> String? {
    if let current, current.entry == entry { return current.target.minimalIdentifier }
    return waiting.first { $0.entry == entry }?.target.minimalIdentifier
  }

  /// Ends the current job and starts the next one.
  private func end(failure: String? = nil) {
    // A job that was stopped has nothing to say: another was asked for in its place.
    if let current, let failure, !isStopping { failures[current.entry] = failure }
    generation += 1
    current = nil
    isStopping = false
    isRunning = false
    passes = []
    lines = [:]
    atWork = []
    total = 0
    done = 0
    gained = false
    if !waiting.isEmpty {
      let next = waiting.removeFirst()
      current = next
      Task { await start(next) }
    }
  }

  /// Sorts the sentences still to translate by the language they are in.
  private func start(_ job: Job) async {
    let generation = generation
    await loadLanguages()
    // Languages are told from the whole transcript: a sentence alone is often too short.
    let codes = await Self.languages(of: job.sentences)
    guard generation == self.generation else { return }
    // Read now rather than when it was asked for: the entry may have been translated
    // further, or deleted, while this one waited. Sentences the transcript no longer has
    // are kept too: they come back if the text does.
    guard let kept = job.kept() else { return end() }
    let target = Self.name(job.target)
    let plan = TranslationPlan.plan(
      sentences: job.sentences, kept: kept, codes: codes, target: Self.code(of: job.target))
    guard !(plan.already.isEmpty && plan.groups.isEmpty), !isStopping else { return end() }

    var planned: [(source: Locale.Language, sentences: [String], installed: Bool)] = []
    var refused: [String] = []
    for group in plan.groups {
      guard let code = group.code,
        let source = languages.first(where: { Self.code(of: $0) == code })
      else {
        refused.append(group.code.map(Self.name(of:)) ?? "an unknown language")
        continue
      }
      let availability = await Self.availability(from: source, to: job.target)
      guard generation == self.generation else { return }
      if availability == .unsupported {
        refused.append(Self.name(source))
      } else {
        planned.append((source, group.sentences, availability == .installed))
      }
    }
    guard !isStopping else { return end() }
    guard !planned.isEmpty else {
      return end(
        failure: refused.isEmpty
          ? "This transcript is already in \(target)."
          : "macOS does not translate \(refused.formatted(.list(type: .and))) into \(target).")
    }
    // Set in one go: until now no session could take this job for a ready one.
    lines = kept
    // Said in the language asked for: kept as it is.
    for sentence in plan.already { lines[sentence] = sentence }
    gained = !plan.already.isEmpty
    if !refused.isEmpty {
      failures[job.entry] =
        "macOS does not translate \(refused.formatted(.list(type: .and))) into \(target): "
        + "those sentences stay as they were said."
    }
    total = planned.reduce(0) { $0 + $1.sentences.count }
    passes = planned
    ask()
  }

  /// Asks macOS for a session from the language of the next sentences.
  private func ask() {
    guard let current, let pass = passes.first else { return }
    // From macOS 26 a session can be made here when the languages are installed: the
    // translation then goes on with the window closed. Otherwise the window lends one, and
    // asks to download the languages.
    if #available(macOS 26.0, *), pass.installed {
      let (source, target) = (pass.source, current.target)
      Task { await run(TranslationSession(installedSource: source, target: target)) }
      return
    }
    guard windows > 0 else {
      return end(
        failure:
          "Open this transcript again to translate it: macOS has to download a language, and asks in the window."
      )
    }
    let wanted = TranslationSession.Configuration(source: pass.source, target: current.target)
    // The same pair as last time would not start the task again by itself.
    if configuration == wanted {
      configuration?.invalidate()
    } else {
      configuration = wanted
    }
  }

  /// Translates the next sentences with the session macOS lent.
  func run(_ session: TranslationSession) async {
    let generation = generation
    // Only the session asked for, and one at a time: the window also hands over a session
    // when it opens, for whatever was asked last.
    guard !isRunning, let current, let first = passes.first,
      session.sourceLanguage?.languageCode == first.source.languageCode,
      session.targetLanguage?.languageCode == current.target.languageCode
    else { return }
    let pass = (source: first.source, sentences: first.sentences.filter { lines[$0] == nil })
    // A session lent by the window for languages that needed none: not the one to use.
    if #available(macOS 26.0, *), first.installed, session.canRequestDownloads { return }
    // The session is lent for this call alone and used from here only.
    nonisolated(unsafe) let session = session
    isRunning = true
    do {
      // Asks to download the languages when they are not on this Mac yet; a session made
      // here is for languages that are.
      var asks = true
      if #available(macOS 26.0, *) { asks = session.canRequestDownloads }
      if asks { try await session.prepareTranslation() }
      // A few sentences at a time, so that a stop is heard between two lots.
      var next = 0
      while next < pass.sentences.count {
        guard generation == self.generation else { return }
        // Stopped, or its entry was deleted meanwhile.
        guard !isStopping, current.kept() != nil else {
          if gained { self.current?.keep(lines) }
          return end()
        }
        let lot = next..<min(next + Self.lot, pass.sentences.count)
        next = lot.upperBound
        var left = Array(pass.sentences[lot])
        atWork = Set(left.prefix(1))
        let requests = lot.map { index in
          Self.request(pass.sentences[index], leaving: current.terms, identifier: String(index))
        }
        for try await response in session.translate(batch: requests) {
          guard generation == self.generation else { return }
          let index = response.clientIdentifier.flatMap(Int.init)
          let sentence = index.flatMap {
            pass.sentences.indices.contains($0) ? pass.sentences[$0] : nil
          }
          lines[sentence ?? response.sourceText] = response.targetText
          left.removeAll { $0 == sentence }
          atWork = Set(left.prefix(1))
          gained = true
          done = min(done + 1, total)
        }
      }
      guard generation == self.generation else { return }
      atWork = []
      isRunning = false
      passes.removeFirst()
      if passes.isEmpty || isStopping {
        self.current?.keep(lines)
        end()
      } else {
        ask()
      }
    } catch {
      guard generation == self.generation else { return }
      atWork = []
      if gained { self.current?.keep(lines) }
      end(
        failure: error is CancellationError || Task.isCancelled
          ? "The translation stopped when the window was closed."
          : "Not translated: \(error.localizedDescription)")
    }
  }

  /// What tells two languages apart: the language, and for Chinese its script too. The
  /// recognizer says "zh-Hans" where macOS lists "zh".
  nonisolated static func code(of language: Locale.Language) -> String {
    let code = language.languageCode?.identifier ?? language.minimalIdentifier
    return code == "zh" ? "zh-\(language.script?.identifier ?? "Hans")" : code
  }

  /// How many sentences macOS is given at once.
  private static let lot = 6

  /// A sentence to translate. Where macOS allows it, the terms of the glossary found in it
  /// are marked to be left as they are.
  private static func request(_ sentence: String, leaving terms: [String], identifier: String)
    -> TranslationSession.Request
  {
    guard #available(macOS 26.4, *), !terms.isEmpty else {
      return TranslationSession.Request(sourceText: sentence, clientIdentifier: identifier)
    }
    var text = AttributedString(sentence)
    var marked = false
    for found in TranslationPlan.ranges(of: terms, in: sentence) {
      guard let range = Range(found, in: text) else { continue }
      text[range].skipsTranslation = true
      marked = true
    }
    return marked
      ? TranslationSession.Request(sourceText: text, clientIdentifier: identifier)
      : TranslationSession.Request(sourceText: sentence, clientIdentifier: identifier)
  }

  // macOS's answers are asked for away from the main actor, which its object cannot leave.
  private nonisolated static func supported() async -> [Locale.Language] {
    await LanguageAvailability().supportedLanguages
  }

  private nonisolated static func availability(
    from source: Locale.Language, to target: Locale.Language
  ) async -> LanguageAvailability.Status {
    await LanguageAvailability().status(from: source, to: target)
  }

  /// The language each sentence is in, as a code ("fr"); nil when nothing tells.
  ///
  /// A transcript can be in several languages. The long sentences say which ones; a short
  /// one, too short to tell, is taken to be in the language of the sentence before it.
  nonisolated static func languages(of sentences: [String]) async -> [String?] {
    let recognizer = NLLanguageRecognizer()
    // The recognizer's own name for each code, to ask it to choose among them.
    var raw: [String: String] = [:]
    func guess(_ text: String, among constraints: [NLLanguage] = []) -> (code: String, sure: Bool)?
    {
      recognizer.reset()
      recognizer.languageConstraints = constraints
      recognizer.processString(text)
      guard let language = recognizer.dominantLanguage else { return nil }
      let probability = recognizer.languageHypotheses(withMaximum: 1)[language] ?? 0
      // Among every language a few words say little; between the two or three of the
      // transcript, "D'accord." is told from "Great.".
      // Five words, or their length where words are not set apart.
      let words = text.split(whereSeparator: \.isWhitespace).count
      let isLong = words >= 5 || (words == 1 && text.count >= 12)
      let sure = constraints.isEmpty ? isLong && probability >= 0.8 : probability >= 0.9
      let code = Self.code(of: Locale.Language(identifier: language.rawValue))
      raw[code] = language.rawValue
      return (code, sure)
    }
    let whole = guess(String(sentences.joined(separator: " ").prefix(8000)))?.code
    // The languages of the transcript: those of enough of its long sentences.
    var words: [String: Int] = [:]
    for sentence in sentences {
      if let found = guess(sentence), found.sure {
        words[found.code, default: 0] += sentence.split(whereSeparator: \.isWhitespace).count
      }
    }
    let sum = words.values.reduce(0, +)
    let spoken = words.filter { $0.value * 10 >= sum }.map(\.key)
    guard spoken.count > 1 else {
      return Array(repeating: spoken.first ?? whole, count: sentences.count)
    }
    let constraints = raw.filter { spoken.contains($0.key) }.map { NLLanguage(rawValue: $0.value) }
    return TranslationPlan.smoothed(
      sentences.map { sentence in
        guess(sentence, among: constraints).flatMap { $0.sure ? $0.code : nil }
      })
  }
}

/// A translation ready to be exported: the transcript in that language, a sentence a segment.
struct ExportedTranslation {
  let language: String
  let name: String
  let segments: [Segment]
  let speakerNames: [Int: String]
}

/// The languages a transcript can be translated into, and what to do with the one shown.
struct TranslateMenu: View {
  let translator: Translator
  /// The languages the entry is kept in; nil when no entry of the history is shown.
  let kept: [String]?
  /// The language shown under the transcript.
  let shown: String?
  let choose: (Locale.Language) -> Void
  let copy: () -> Void
  let showOriginal: () -> Void
  let delete: () -> Void

  var body: some View {
    Menu {
      if shown != nil {
        Button("Copy the Translation", action: copy)
        Button("Show the Original Only", action: showOriginal)
        Button("Delete This Translation", role: .destructive, action: delete)
        Divider()
      }
      let made = translator.languages.filter { kept?.contains($0.minimalIdentifier) == true }
      if !made.isEmpty {
        Section("Translated") {
          ForEach(made, id: \.self) { language in
            Toggle(
              Translator.name(language),
              isOn: Binding(
                get: { shown == language.minimalIdentifier }, set: { _ in choose(language) }))
          }
        }
      }
      Section("Translate Into") {
        ForEach(translator.languages.filter { !made.contains($0) }, id: \.self) { language in
          Button(Translator.name(language)) { choose(language) }
        }
      }
    } label: {
      Label("Translate", systemImage: "translate")
        .font(.system(size: 12.5, weight: .medium))
        .foregroundStyle(shown == nil ? Theme.text : Theme.accent)
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .fixedSize()
    .tint(Theme.text)
    .padding(.horizontal, 11)
    .frame(height: 30)
    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.stroke))
    .opacity(kept == nil ? 0.35 : 1)
    .disabled(kept == nil)
    .help("Translate the transcript, on this Mac")
    .task { await translator.loadLanguages() }
  }
}

/// What the translation is doing, above the transcript.
struct TranslationLine: View {
  let translator: Translator
  /// The entry shown.
  let entry: Int64?
  /// The language shown, and how many sentences of the transcript it lacks.
  let shown: String?
  let missing: Int

  var body: some View {
    switch translator.state(of: entry) {
    case .working(let language):
      let share = translator.share
      line("Translating into \(language)…", symbol: "translate", tint: Theme.accent) {
        Capsule().fill(Theme.stroke)
          .frame(width: 80, height: 4)
          .overlay(alignment: .leading) {
            Capsule().fill(Theme.accent).frame(width: 80 * share)
          }
          .animation(.easeOut(duration: 0.3), value: share)
          .accessibilityHidden(true)
        Text("\(Int((share * 100).rounded())) %")
          .font(.system(size: 12, weight: .medium).monospacedDigit())
          .foregroundStyle(Theme.accent)
          .frame(width: 42, alignment: .trailing)
        stopButton
      }
    case .stopping:
      line("Stopping…", symbol: "translate", tint: Theme.textSecondary)
    case .waiting(let language):
      line(
        "Waiting to be translated into \(language), after another transcript.",
        symbol: "clock", tint: Theme.textSecondary
      ) { stopButton }
    case .failed(let reason):
      line(reason, symbol: "exclamationmark.triangle", tint: Theme.danger)
    case .idle:
      if let shown {
        let name = Translator.name(of: shown)
        line(
          missing == 0
            ? "In \(name), translated by macOS on this Mac."
            : "In \(name), but \(missing) sentence\(missing == 1 ? " is" : "s are") not "
              + "translated: choose \(name) again to translate \(missing == 1 ? "it" : "them").",
          symbol: "translate", tint: Theme.accent)
      }
    }
  }

  private var stopButton: some View {
    Button {
      if let entry { translator.stop(entry) }
    } label: {
      Image(systemName: "xmark.circle.fill")
        .font(.system(size: 13))
        .foregroundStyle(Theme.textSecondary)
    }
    .buttonStyle(.plain)
    .help("Stop translating; what is done is kept")
    .accessibilityLabel("Stop translating")
  }

  private func line(_ text: String, symbol: String, tint: Color) -> some View {
    line(text, symbol: symbol, tint: tint) { EmptyView() }
  }

  /// A line with something at its right end: the progress of a translation.
  private func line(
    _ text: String, symbol: String, tint: Color, @ViewBuilder trailing: () -> some View
  ) -> some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        Label(text, systemImage: symbol)
          .font(.system(size: 12))
          .foregroundStyle(tint)
          .frame(maxWidth: .infinity, alignment: .leading)
        trailing()
      }
      .padding(.horizontal, 28)
      .padding(.vertical, 9)
      Rectangle().fill(Theme.stroke).frame(height: 1)
    }
  }
}
