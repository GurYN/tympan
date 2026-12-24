import AppKit
import FoundationModels
import NaturalLanguage
import OSLog
import Observation
import SwiftUI
import Translation
import TympanAudio
import TympanCore
import TympanEngine

/// Translates what is being said, from the microphone or from an application, a moment
/// behind the speaker. The sound is thrown away once transcribed; the words go to the history
/// when the session ends, unless the settings say otherwise.
///
/// The sound being said is read again and again by the engine, and the words it settles on
/// are translated by macOS, on this Mac.
@MainActor
@Observable
final class LiveTranslation {
  enum Source: Hashable {
    case microphone
    case application(CaptureSession.Target)

    var name: String {
      switch self {
      case .microphone: "Microphone"
      case .application(let target): target.name
      }
    }
  }

  enum State: Equatable {
    case idle
    case starting
    case running
    case failed(String)
  }

  struct Line: Identifiable, Equatable {
    let id: Int
    var original: String
    /// Nil until macOS has translated the sentence.
    var translation: String?
    /// Why the sentence stays as it was said, when it does.
    var note: String?
    /// True while the sentence is still being said: its end will follow.
    var isOpen = false
    /// The words after `original` that the engine may still read otherwise.
    var tentative = ""
    /// What `translation` is the translation of.
    var translated: String?
  }

  /// What the speaker said, as it comes out of the engine.
  private struct Said {
    var text: String
    /// The words that follow, still in doubt.
    var tentative = ""
    /// False for the beginning of a sentence that is still being said.
    var isWhole: Bool
    /// When the first and the last of the newest words were said, in seconds of sound.
    var from: Double
    var to: Double
  }

  private(set) var state: State = .idle
  private(set) var source: Source?
  private(set) var target: Locale.Language?
  /// The last sentences, oldest first.
  private(set) var lines: [Line] = []
  /// How far behind the speaker the newest words were shown, in seconds: the last of them,
  /// the first of them, and the first on average.
  private(set) var lastDelay: ClosedRange<Double>?
  private(set) var averageDelay: Double?
  /// Loudness of the sound heard, 0 to 1.
  private(set) var level: Float = 0

  static let keptLines = 40

  @ObservationIgnored private let models: ModelManager
  @ObservationIgnored private let queue: TranscriptionQueue
  @ObservationIgnored private let settings: AppSettings
  @ObservationIgnored private let translator: Translator
  @ObservationIgnored private let history: HistoryCenter
  /// The words kept since the session started, for the history.
  @ObservationIgnored private var words: [Word] = []
  @ObservationIgnored private let microphone = MicrophoneCapture()
  @ObservationIgnored private let capture = ApplicationAudioCapture()
  @ObservationIgnored private var worker: Task<Void, Never>?
  /// The sound received and not yet taken by the transcription.
  @ObservationIgnored private var waiting: [Float] = []
  /// How many beginnings of sentences were handed to the translation.
  @ObservationIgnored private var beginnings = 0
  @ObservationIgnored private var poll: Task<Void, Never>?
  @ObservationIgnored private var generation = 0
  /// The delays measured so far: how many, and their sum.
  @ObservationIgnored private var delays = (count: 0, sum: 0.0)
  /// True from the moment the session is asked to stop: the last words are read, then it ends.
  @ObservationIgnored private var stopping = false
  /// True while the transcription is at work.
  @ObservationIgnored private var following = false
  @ObservationIgnored private var nextLine = 0
  /// The moment the first sample was heard: the clock the delays are measured on.
  @ObservationIgnored private var heardAt: Date?
  /// The moment of the last sound received, and how much was received in all.
  @ObservationIgnored private var lastHeardAt: Date?
  @ObservationIgnored private var heardSamples = 0
  /// Two languages macOS has to download before it translates one into the other.
  struct Missing: Equatable {
    /// The language heard, once it is: before anything is said it is not known.
    var source: Locale.Language?
    let target: Locale.Language
    /// The languages that may be spoken, to choose the one to download with the target.
    var sources: [Locale.Language] = []
  }
  /// What macOS lacks to translate the language being heard, if anything: said once, with
  /// a way to get it, rather than under every sentence.
  private(set) var missing: Missing?
  /// Raised when languages were downloaded: what was refused for want of them is tried again.
  @ObservationIgnored private var downloads = 0
  @ObservationIgnored private let log = Logger(subsystem: "com.vincidev.tympan", category: "live")

  init(
    models: ModelManager, queue: TranscriptionQueue, settings: AppSettings, translator: Translator,
    history: HistoryCenter
  ) {
    self.history = history
    self.models = models
    self.queue = queue
    self.settings = settings
    self.translator = translator
  }

  var isActive: Bool { state == .starting || state == .running }

  /// Starts listening to a source and translating into a language.
  func start(_ source: Source, into target: Locale.Language) async {
    guard !isActive else { return }
    guard models.canTranscribe else {
      state = .failed("The model is not ready yet.")
      return
    }
    guard #available(macOS 26.0, *) else {
      // Before it, macOS only lends a translation to a window, one pair of languages at a time.
      state = .failed("Live translation needs macOS 26 or later.")
      return
    }
    generation += 1
    self.source = source
    self.target = target
    state = .starting
    lines = []
    delays = (0, 0)
    stopping = false
    missing = nil
    lastDelay = nil
    averageDelay = nil
    heardAt = nil
    lastHeardAt = nil
    heardSamples = 0
    waiting = []
    beginnings = 0
    words = []
    do {
      switch source {
      #if DEBUG
        // To try the whole chain without a sound in the room: a file read at the speed it
        // would be said, in place of the microphone.
        case .microphone where ProcessInfo.processInfo.environment["TYMPAN_LIVE_FILE"] != nil:
          let path = ProcessInfo.processInfo.environment["TYMPAN_LIVE_FILE"] ?? ""
          let samples = try await AudioFileReader.open(URL(fileURLWithPath: path)).readAll()
          poll = Task { [weak self] in
            let started = ContinuousClock.now
            // And stopped after so many seconds, as a click on Stop would.
            let stopAfter = ProcessInfo.processInfo.environment["TYMPAN_LIVE_STOP_AFTER"]
              .flatMap(Double.init)
            for start in stride(from: 0, to: samples.count, by: 1600) {
              if let stopAfter, Double(start) / engineSampleRate >= stopAfter {
                Task { await self?.stop() }
                return
              }
              let due = started + .milliseconds(100 * (start / 1600 + 1))
              try? await Task.sleep(until: due)
              guard let self, !Task.isCancelled else { return }
              self.hear(Array(samples[start..<min(start + 1600, samples.count)]))
            }
          }
      #endif
      case .microphone:
        guard await MicrophoneCapture.requestAccess() else {
          return fail("Tympan is not allowed to use the microphone.")
        }
        try microphone.start(
          deviceUID: settings.microphoneUID.isEmpty ? nil : settings.microphoneUID)
        poll = Task { [weak self] in
          while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
            guard let self, !Task.isCancelled else { return }
            guard self.microphone.isRunning else {
              // Unplugged, or taken away by the system: better said than left waiting.
              return self.fail("The microphone stopped.")
            }
            if let samples = try? self.microphone.drain(), !samples.isEmpty {
              self.hear(samples)
            }
          }
        }
      case .application(let application):
        guard ApplicationAudioCapture.hasPermission || ApplicationAudioCapture.requestPermission()
        else {
          return fail("Tympan is not allowed to record the screen and the system's sound.")
        }
        let audio = try await capture.start(
          application.processID.map { .application(processID: $0) } ?? .system)
        poll = Task { [weak self] in
          // An application that is silent may send nothing at all: the silence is then made
          // up, or the last words would wait for the next ones to be shown.
          let quiet = Task { [weak self] in
            while !Task.isCancelled {
              try? await Task.sleep(for: .milliseconds(100))
              guard let self, let last = self.lastHeardAt else { continue }
              let missing = Date.now.timeIntervalSince(last)
              if missing > 0.25 {
                self.hear([Float](repeating: 0, count: Int(missing * engineSampleRate)))
              }
            }
          }
          defer { quiet.cancel() }
          do {
            for try await block in audio { self?.hear(block) }
            // The application quit, or the system ended the capture.
            if !Task.isCancelled { self?.fail("The sound of the application ended.") }
          } catch {
            self?.fail(String(describing: error))
          }
        }
      }
    } catch {
      return fail(String(describing: error))
    }
    state = .running
    let generation = generation
    worker = Task { await self.follow(generation: generation) }
  }

  /// Stops listening. What was shown stays until the next session.
  func stop() async {
    guard isActive else { return }
    await end()
    state = .idle
  }

  private func fail(_ reason: String) {
    Task {
      await end()
      state = .failed(reason)
    }
  }

  private func end() async {
    poll?.cancel()
    poll = nil
    microphone.cancel()
    await capture.stop()
    // The words being said are read a last time, so that what is kept ends where the speaker
    // was; not for long, should the engine be busy elsewhere.
    stopping = true
    for _ in 0..<60 where following {
      try? await Task.sleep(for: .milliseconds(50))
    }
    generation += 1
    worker?.cancel()
    worker = nil
    level = 0
    keep()
  }

  /// Whether macOS translates one language into another, and has what it needs to.
  private func availability(
    from source: Locale.Language, to target: Locale.Language
  ) async -> LanguageAvailability.Status {
    #if DEBUG
      // TYMPAN_MISSING_LANGUAGE names a language to treat as not downloaded, to see what the
      // window says then on a Mac that has them all.
      if let missing = ProcessInfo.processInfo.environment["TYMPAN_MISSING_LANGUAGE"],
        missing == Translator.code(of: target)
      {
        return .supported
      }
    #endif
    return await Translator.availability(from: source, to: target)
  }

  /// Called once macOS has downloaded languages: what follows is translated.
  func languagesChanged() {
    downloads += 1
    missing = nil
  }

  /// What macOS has to download before anything can be translated into a language: nothing
  /// if it already translates into it from some language, since the one that will be spoken
  /// is not known before it is heard.
  func missing(before target: Locale.Language) async -> Missing? {
    let code = Translator.code(of: target)
    let others = translator.languages.filter { Translator.code(of: $0) != code }
    var downloadable: [Locale.Language] = []
    for source in others {
      switch await availability(from: source, to: target) {
      case .installed: return nil
      case .supported: downloadable.append(source)
      default: break
      }
    }
    guard !downloadable.isEmpty else { return nil }
    // English is the likeliest to be heard, then the language of this Mac, then the others.
    let likely = ["en", Locale.current.language.languageCode?.identifier ?? "en"]
    func rank(_ language: Locale.Language) -> Int {
      likely.firstIndex(of: Translator.code(of: language)) ?? likely.count
    }
    let sources = downloadable.sorted {
      (rank($0), Translator.name($0)) < (rank($1), Translator.name($1))
    }
    return Missing(target: target, sources: sources)
  }

  /// The app quits while words are being followed: they are kept all the same.
  func keepBeforeQuitting() {
    if isActive { keep() }
  }

  /// Keeps what was said in the history, where it can be read again, translated and exported.
  private func keep() {
    defer { words = [] }
    guard settings.historyKeepsLive, !words.isEmpty else { return }
    let said = Glossary(settings.glossary).apply(to: words)
    history.record(
      source: .live, name: source?.name ?? "",
      duration: Double(heardSamples) / engineSampleRate,
      transcript: Transcript(text: said.map(\.text).joined(separator: " "), words: said))
  }

  private func hear(_ samples: [Float]) {
    if heardAt == nil { heardAt = .now }
    lastHeardAt = .now
    heardSamples += samples.count
    var energy: Float = 0
    for sample in samples { energy += sample * sample }
    level = MicrophoneCapture.level(
      rootMeanSquare: samples.isEmpty ? 0 : (energy / Float(samples.count)).squareRoot())
    waiting.append(contentsOf: samples)
    // The engine may be loading: a minute of sound waits for it, not more.
    let limit = Int(60 * engineSampleRate)
    if waiting.count > limit { waiting.removeFirst(waiting.count - limit) }
  }

  /// Reads the sound again and again while it is said, and hands the words to the translation:
  /// those the engine no longer changes, and after them those still in doubt.
  private func follow(generation: Int) async {
    let (said, saying) = AsyncStream.makeStream(of: Said.self)
    let translating = Task { await self.translate(said, generation: generation) }
    following = true
    defer { following = false }
    do {
      try await models.withEngine { engine in
        // Ahead of files and recordings: someone is waiting for these words.
        let queued = QueuedEngine(engine, queue: self.queue, priority: .dictation)
        var stream = LiveStream(
          configuration: .init(maxSeconds: min(8, engine.info.maxChunkSeconds)))
        let glossary = Glossary(self.settings.glossary)
        var sentences = LiveSentences()
        while generation == self.generation {
          try Task.checkCancellation()
          if !self.waiting.isEmpty {
            stream.append(self.waiting)
            self.waiting.removeAll(keepingCapacity: true)
          }
          let stopping = self.stopping
          guard let pass = stopping ? stream.finish() : stream.nextPass() else {
            if stopping { break }
            try await Task.sleep(for: .milliseconds(40))
            continue
          }
          let started = Date.now
          let read = try await queued.transcribe(pass.samples).words
          // Stopped, and maybe started again, while the engine was reading.
          guard generation == self.generation else { break }
          let update = stream.apply(read, to: pass)
          self.log.debug(
            "Live pass of \(Double(pass.samples.count) / engineSampleRate, format: .fixed(precision: 1)) s read in \(Date.now.timeIntervalSince(started), format: .fixed(precision: 2)) s"
          )

          self.words += update.confirmed
          var pieces = sentences.add(update).map {
            Said(text: glossary.apply(to: $0), isWhole: true, from: 0, to: 0)
          }
          let guess = LiveSentences.guess(update)
          if !sentences.open.isEmpty || !guess.isEmpty || update.paused {
            // After a pause nothing is left in doubt: the guess shown is taken away.
            self.beginnings += 1
            pieces.append(
              Said(
                text: glossary.apply(to: sentences.open), tentative: guess, isWhole: false,
                from: 0, to: 0))
          }
          // The delay is that of the words just kept, counted once.
          if let first = update.confirmed.first, let last = update.confirmed.last,
            let index = pieces.lastIndex(where: { !$0.text.isEmpty })
          {
            pieces[index].from = first.start
            pieces[index].to = last.end
          }
          for piece in pieces { saying.yield(piece) }
          if stopping { break }
        }
      }
    } catch is CancellationError {
    } catch {
      if generation == self.generation { fail(String(describing: error)) }
    }
    saying.finish()
    await translating.value
  }

  /// Shows what was said, then its translation. The beginning of a sentence is shown and
  /// translated as far as its words are kept; the whole sentence replaces it when it ends.
  private func translate(_ said: AsyncStream<Said>, generation: Int) async {
    await translator.loadLanguages()
    guard let target else { return }
    var sessions: [String: TranslationSession] = [:]
    var refused: [String: String] = [:]
    var downloads = self.downloads
    var speaker = LiveLanguage()
    /// The line of the sentence still being said.
    var open: Int?
    /// How many beginnings of sentences were received.
    var received = 0
    for await piece in said {
      guard generation == self.generation else { return }
      if !piece.isWhole { received += 1 }
      if !piece.isWhole, piece.text.isEmpty, piece.tentative.isEmpty {
        // Nothing is being said any more: a guess that was never kept goes away.
        if let line = open, let index = lines.firstIndex(where: { $0.id == line }),
          lines[index].original.isEmpty
        {
          lines.remove(at: index)
        }
        open = nil
        continue
      }
      let id: Int
      if let line = open, let index = lines.firstIndex(where: { $0.id == line }) {
        id = line
        lines[index].original = piece.text
        lines[index].tentative = piece.tentative
        lines[index].isOpen = !piece.isWhole
      } else {
        id = nextLine
        nextLine += 1
        lines.append(
          Line(id: id, original: piece.text, isOpen: !piece.isWhole, tentative: piece.tentative))
        if lines.count > Self.keptLines { lines.removeFirst(lines.count - Self.keptLines) }
      }
      open = piece.isWhole ? nil : id
      // Only the words kept are translated: a translation that follows every guess would
      // rewrite itself under the reader's eyes. A beginning already outrun is not translated.
      let text = piece.text
      guard !text.isEmpty, piece.isWhole || received == beginnings else { continue }
      // A word or two say too little to be translated: "Any" is not "Any questions?".
      if !piece.isWhole, text.split(whereSeparator: \.isWhitespace).count < 3 { continue }
      if let index = lines.firstIndex(where: { $0.id == id }),
        lines[index].translated == text
      {
        continue
      }

      if downloads != self.downloads {
        downloads = self.downloads
        refused = [:]
      }
      let code = speaker.language(of: text)
      var translation: String?
      var note: String?
      if let code, code == Translator.code(of: target) {
        translation = text
      } else if let code, let reason = refused[code] {
        note = reason
      } else if let code,
        let from = translator.languages.first(where: { Translator.code(of: $0) == code })
      {
        if sessions[code] == nil {
          let availability = await availability(from: from, to: target)
          if #available(macOS 26.0, *), availability == .installed {
            sessions[code] = TranslationSession(installedSource: from, target: target)
          } else if availability == .unsupported {
            refused[code] =
              "macOS does not translate \(Translator.name(from)) into \(Translator.name(target))."
          } else {
            // Said by the window, once: nothing is written under the sentences.
            refused[code] = ""
            missing = Missing(source: from, target: target)
          }
        }
        if let session = sessions[code] {
          nonisolated(unsafe) let session = session
          translation = try? await session.translate(text).targetText
          if translation == nil { note = "Not translated." }
        } else {
          note = refused[code]
        }
      } else {
        note = "macOS does not translate this language."
      }
      guard generation == self.generation else { return }
      if let index = lines.firstIndex(where: { $0.id == id }) {
        // A sentence that went on meanwhile keeps this translation until its own comes.
        if lines[index].original == text || lines[index].isOpen {
          lines[index].translation = translation
          lines[index].translated = text
          lines[index].note = note
        }
      }
      if let heardAt, piece.to > piece.from {
        let now = Date.now.timeIntervalSince(heardAt)
        lastDelay = max(0, now - piece.to)...max(0, now - piece.from)
        delays = (delays.count + 1, delays.sum + max(0, now - piece.from))
        averageDelay = delays.sum / Double(delays.count)
        log.debug(
          "Live words shown \(now - piece.to, format: .fixed(precision: 1)) to \(now - piece.from, format: .fixed(precision: 1)) s after they were said"
        )
      }
    }
  }
}

/// Follows the language being spoken, one sentence after the other.
///
/// A long sentence says its language by itself, so a speaker who changes language is
/// followed at once. A short one says little: it is told among the languages already heard,
/// and otherwise taken to be in the language of the sentence before it.
struct LiveLanguage {
  private let recognizer = NLLanguageRecognizer()
  private var heard: [String: NLLanguage] = [:]
  private var current: String?

  mutating func language(of text: String) -> String? {
    func guess(among constraints: [NLLanguage]) -> (language: NLLanguage, probability: Double)? {
      recognizer.reset()
      recognizer.languageConstraints = constraints
      recognizer.processString(text)
      guard let language = recognizer.dominantLanguage else { return nil }
      return (language, recognizer.languageHypotheses(withMaximum: 1)[language] ?? 0)
    }
    let code = { (language: NLLanguage) in
      Translator.code(of: Locale.Language(identifier: language.rawValue))
    }
    let words = text.split(whereSeparator: \.isWhitespace).count
    guard let alone = guess(among: []) else { return current }
    if alone.probability >= 0.8, words >= 5 || (words == 1 && text.count >= 12) {
      heard[code(alone.language)] = alone.language
      current = code(alone.language)
      return current
    }
    if heard.count > 1, let among = guess(among: Array(heard.values)), among.probability >= 0.9 {
      current = code(among.language)
      return current
    }
    // A few words: when they are plainly in a language, they are, whatever was spoken
    // before. They say nothing of what follows: a guess made on the first words of a talk,
    // heard wrong, would otherwise stay until a long sentence came.
    if words >= 2, alone.probability >= 0.9 { return code(alone.language) }
    return current ?? code(alone.language)
  }
}

/// The floating window of a live translation: it stays above the other windows, on every
/// desktop, and can be shared in a call like any window.
@MainActor
@Observable
final class LiveTranslationPanel: NSObject, NSWindowDelegate {
  @ObservationIgnored private let model: AppModel
  @ObservationIgnored private var panel: NSPanel?
  /// True while the pointer is over the window: its controls are shown only then, so that
  /// nothing but the words is on screen for those who read them.
  private(set) var isPointerInside = false {
    didSet { showButtons() }
  }

  init(model: AppModel) {
    self.model = model
  }

  func show() {
    let panel = panel ?? makePanel()
    self.panel = panel
    panel.orderFrontRegardless()
    panel.makeKey()
    isPointerInside = panel.frame.contains(NSEvent.mouseLocation)
    setBackground(seeThrough: background.seeThrough, blur: background.blur)
  }

  /// The width of the window, as a share of the screen it is on.
  var widthShare: Double {
    guard let panel, let area = (panel.screen ?? NSScreen.main)?.visibleFrame else { return 0.5 }
    return panel.frame.width / area.width
  }

  static let firstSize = NSSize(width: 720, height: 300)
  /// The width the window has at first: half of its screen.
  static let firstShare = 0.5

  /// Gives the window the width it had at first, around its middle.
  func resetWidth() {
    guard let panel, let area = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
    var frame = panel.frame
    let centre = frame.midX
    frame.size.width = max(panel.minSize.width, (area.width * Self.firstShare).rounded())
    frame.origin.x = min(
      max(area.minX, (centre - frame.width / 2).rounded()), area.maxX - frame.width)
    panel.setFrame(frame, display: true, animate: true)
  }

  /// The middle of the window when its width started to change.
  @ObservationIgnored private var centre: CGFloat?

  /// The width slider is taken, or let go. While it is held the window grows from its right
  /// edge; let go, it slides back around the middle it had.
  func widthChanges(_ changing: Bool) {
    guard let panel else { return }
    guard !changing else {
      centre = panel.frame.midX
      return
    }
    guard let centre, let area = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
    self.centre = nil
    var frame = panel.frame
    frame.origin.x = min(
      max(area.minX, (centre - frame.width / 2).rounded()), area.maxX - frame.width)
    panel.setFrame(frame, display: true, animate: true)
  }

  /// Gives the window a share of its screen's width, at the height it has. Its right edge
  /// stays where it is, as long as the screen has room: the slider that sets the width hangs
  /// from that side, and must not slip from under the pointer.
  func resize(toShare share: Double) {
    guard let panel, let area = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
    var frame = panel.frame
    let right = frame.maxX
    frame.size.width = min(area.width, max(panel.minSize.width, (area.width * share).rounded()))
    frame.origin.x = min(max(area.minX, right - frame.width), area.maxX - frame.width)
    panel.setFrame(frame, display: true)
  }

  // The names AppKit calls on the owner of a tracking area.
  @objc(mouseEntered:) func mouseEntered(with event: NSEvent) { isPointerInside = true }
  @objc(mouseExited:) func mouseExited(with event: NSEvent) { isPointerInside = false }

  @ObservationIgnored private var background = (seeThrough: false, blur: 0.0)
  /// True when the system blurs what lies behind the window by the amount asked.
  private(set) var blursByItself = false

  /// A see-through window casts no shadow, as the system would draw one around every word,
  /// and blurs what lies behind it, more or less.
  func setBackground(seeThrough: Bool, blur: Double) {
    // The view may ask before the window is there: it is done again when the window shows.
    background = (seeThrough, blur)
    guard let panel else { return }
    panel.hasShadow = !seeThrough
    let radius = seeThrough ? Int((blur * 40).rounded()) : 0
    blursByItself = WindowBlur.set(radius: radius, of: panel)
    Logger(subsystem: "com.vincidev.tympan", category: "live").debug(
      "Window blur of \(radius) set by the system: \(self.blursByItself)")
  }

  /// The window's own buttons follow the controls.
  func showButtons() {
    let shown = isPointerInside || !model.live.isActive
    for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
      panel?.standardWindowButton(kind)?.animator().alphaValue = shown ? 1 : 0
    }
  }

  func windowWillClose(_ notification: Notification) {
    Task { await model.live.stop() }
  }

  private func makePanel() -> NSPanel {
    let size = Self.firstSize
    let panel = NSPanel(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
      backing: .buffered, defer: false)
    panel.title = "Live Translation"
    panel.titleVisibility = .hidden
    panel.titlebarAppearsTransparent = true
    panel.isMovableByWindowBackground = true
    panel.level = .floating
    panel.isFloatingPanel = true
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.becomesKeyOnlyIfNeeded = true
    // The view paints the background, more or less see-through as chosen.
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.minSize = NSSize(width: 560, height: 140)
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.delegate = self
    let content = NSHostingView(rootView: LiveTranslationView(model: model))
    content.addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
        owner: self))
    panel.contentView = content
    // Where it was left; the first time, at the bottom of the screen the pointer is on.
    if !panel.setFrameUsingName("LiveTranslation") {
      let pointer = NSEvent.mouseLocation
      let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
      if let area = screen?.visibleFrame {
        let width = max(panel.minSize.width, (area.width * Self.firstShare).rounded())
        panel.setFrame(
          NSRect(x: area.midX - width / 2, y: area.minY + 90, width: width, height: size.height),
          display: false)
      }
    }
    panel.setFrameAutosaveName("LiveTranslation")
    return panel
  }
}

private struct LiveTranslationView: View {
  let model: AppModel
  @State private var source = LiveTranslation.Source.microphone
  @State private var sources: [LiveTranslation.Source] = [.microphone]
  @AppStorage("liveLanguage") private var language = ""
  @AppStorage("liveSource") private var sourceName = ""
  @AppStorage("liveShowsOriginal") private var showsOriginal = true
  @AppStorage("liveTextSize") private var textSize = LiveLook.textSize
  /// How much of what lies behind the window its background hides, 0 to 1.
  @AppStorage("liveOpacity") private var opacity = LiveLook.opacity

  private var live: LiveTranslation { model.live }
  private var languages: [Locale.Language] { model.translator.languages }
  /// How much what shows through is blurred, 0 to 1.
  @AppStorage("liveBlur") private var blur = LiveLook.blur
  /// Whether the bar says how far behind the speaker the words are shown.
  @AppStorage("liveShowsDelay") private var showsDelay = true
  @State private var showsBackground = false
  /// What macOS lacks to translate into the language chosen, known before starting.
  @State private var missingBefore: LiveTranslation.Missing?
  /// Set to have macOS offer the download of two languages.
  @State private var download: TranslationSession.Configuration?
  /// What macOS has to download, as found before starting or while listening.
  private var missing: LiveTranslation.Missing? { live.missing ?? missingBefore }
  /// The width of the window as a share of its screen, while the slider sets it.
  @State private var width = 0.5
  /// The opacity in use.
  private var shade: Double { min(1, max(0.2, opacity)) }
  /// While words are shown, the controls leave the screen with the pointer.
  private var showsControls: Bool { !live.isActive || model.livePanel.isPointerInside }

  var body: some View {
    // The controls lie over the words rather than above them: while words come and the
    // pointer is away, the whole window is theirs.
    ZStack(alignment: .top) {
      VStack(spacing: 0) {
        transcript
        if let missing { downloadNotice(missing) }
      }
      .padding(.top, live.isActive ? 0 : 39)
      VStack(spacing: 0) {
        controls
          .padding(.leading, 78)
          .padding(.trailing, 14)
          .frame(height: 38)
        Rectangle().fill(Theme.stroke).frame(height: 1)
      }
      .background(Theme.background)
      .opacity(showsControls ? 1 : 0)
      .allowsHitTesting(showsControls)
    }
    // Up to the top edge: the window's title bar is empty, and its buttons sit in the controls.
    .ignoresSafeArea()
    // Over a see-through background the words keep an edge of their own.
    .shadow(color: .black.opacity(shade < 1 ? 0.8 : 0), radius: 2, y: 1)
    .animation(.easeOut(duration: 0.2), value: showsControls)
    .onChange(of: live.isActive) { model.livePanel.showButtons() }
    .onChange(of: shade, initial: true) { applyBackground() }
    .onChange(of: blur) { applyBackground() }
    .onChange(of: width) {
      // Not when the slider only follows the window, after a reset.
      if showsBackground, abs(width - model.livePanel.widthShare) > 0.002 {
        model.livePanel.resize(toShare: width)
      }
    }
    // What lies behind is blurred before it shows through, so the words stand out of it.
    .background(
      ZStack {
        // Only where the system would not blur the window itself by the amount asked.
        if shade < 1, !model.livePanel.blursByItself { BehindWindowBlur() }
        Theme.background.opacity(shade)
      }
      .ignoresSafeArea()
    )
    .preferredColorScheme(.dark)
    // Again once the languages macOS translates are known.
    .task(id: "\(language) \(languages.count)") { await checkLanguages() }
    // Back from System Settings, where languages or Apple Intelligence may have been added.
    .onReceive(
      NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
    ) { _ in
      guard missing != nil else { return }
      live.languagesChanged()
      Task { await checkLanguages() }
    }
    .translationTask(download) { session in
      // macOS shows what it will download and asks; nothing is translated here.
      nonisolated(unsafe) let session = session
      try? await session.prepareTranslation()
      download = nil
      live.languagesChanged()
      await checkLanguages()
    }
    .task {
      await model.translator.loadLanguages()
      if !languages.contains(where: { $0.minimalIdentifier == language }) {
        // The language of the Mac is the one most likely wanted.
        let preferred = Locale.current.language.languageCode?.identifier
        language =
          (languages.first { $0.languageCode?.identifier == preferred } ?? languages.first)?
          .minimalIdentifier ?? ""
      }
      refreshSources()
    }
  }

  private func applyBackground() {
    model.livePanel.setBackground(seeThrough: shade < 1, blur: blur)
  }

  private func checkLanguages() async {
    guard let target = languages.first(where: { $0.minimalIdentifier == language }) else {
      missingBefore = nil
      return
    }
    missingBefore = await live.missing(before: target)
  }

  /// Says what macOS has to download, and offers it.
  private func downloadNotice(_ missing: LiveTranslation.Missing) -> some View {
    HStack(spacing: 10) {
      Image(systemName: "arrow.down.circle").foregroundStyle(Theme.accent)
      Text(
        (missing.source.map {
          "macOS has to download \(Translator.name($0)) and \(Translator.name(missing.target))"
            + " before it can translate."
        }
          ?? "To translate into \(Translator.name(missing.target)), macOS has to download it"
          + " along with the language that will be spoken.")
          + " It does so once, and translates on this Mac afterwards."
          + (AppleIntelligence.canBeTurnedOn ? " Turning on Apple Intelligence works too." : "")
      )
      .font(.system(size: 12))
      .foregroundStyle(Theme.textSecondary)
      .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 8)
      if AppleIntelligence.canBeTurnedOn {
        Button("Apple Intelligence…") { AppleIntelligence.openSettings() }
          .help("With Apple Intelligence on, macOS translates without these downloads")
      }
      if let source = missing.source {
        Button("Download…") {
          download = TranslationSession.Configuration(source: source, target: missing.target)
        }
      } else {
        // Which language will be spoken is the user's to say.
        Menu("Download…") {
          Section("Language Spoken") {
            ForEach(missing.sources, id: \.self) { source in
              Button(Translator.name(source)) {
                download = TranslationSession.Configuration(
                  source: source, target: missing.target)
              }
            }
          }
        }
        .fixedSize()
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10))
    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.stroke))
    .padding(.horizontal, 16)
    .padding(.bottom, 12)
  }

  private func refreshSources() {
    sources =
      [.microphone] + CaptureSession.availableTargets().map(LiveTranslation.Source.application)
    if !sources.contains(source) {
      // The one chosen last time, when it is there.
      source = sources.first { $0.name == sourceName } ?? .microphone
    }
  }

  /// What is shown and kept, changed before or while the words come: each choice is a button
  /// of its own, lit when it is on.
  private var display: some View {
    HStack(spacing: 12) {
      option(
        "text.bubble", isOn: showsOriginal,
        help: showsOriginal ? "Hide What Was Said" : "Show What Was Said"
      ) { showsOriginal.toggle() }
      option(
        "clock.arrow.circlepath", isOn: model.settings.historyKeepsLive,
        help: model.settings.historyKeepsLive
          ? "What Was Said Is Kept in the History" : "What Was Said Is Not Kept"
      ) { model.settings.historyKeepsLive.toggle() }
      .disabled(model.settings.historyRetention == .none)
      Button {
        width = model.livePanel.widthShare
        showsBackground.toggle()
      } label: {
        Image(systemName: "slider.horizontal.3")
      }
      .buttonStyle(.borderless)
      .help("Appearance")
      .popover(isPresented: $showsBackground, arrowEdge: .bottom) {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
          GridRow {
            Text("Text Size")
            Slider(value: $textSize, in: 14...48)
            Text("\(Int(textSize.rounded())) pt").monospacedDigit().frame(width: 44)
          }
          GridRow {
            Text("Width")
            Slider(value: $width, in: 0.3...1) { dragging in
              model.livePanel.widthChanges(dragging)
            }
            Text("\(Int((width * 100).rounded())) %").monospacedDigit().frame(width: 44)
          }
          GridRow {
            Text("Opacity")
            Slider(value: $opacity, in: 0.2...1)
            Text("\(Int((shade * 100).rounded())) %").monospacedDigit().frame(width: 44)
          }
          // Without the system's call the blur has one strength: there is nothing to set.
          if WindowBlur.isAdjustable {
            GridRow {
              Text("Blur")
              Slider(value: $blur, in: 0...1)
              Text("\(Int((blur * 100).rounded())) %").monospacedDigit().frame(width: 44)
            }
            .disabled(shade >= 1)
          }
          GridRow {
            Toggle("Show translation delay", isOn: $showsDelay)
              .toggleStyle(.checkbox)
              .gridCellColumns(3)
          }
          GridRow {
            Button("Reset") {
              textSize = LiveLook.textSize
              opacity = LiveLook.opacity
              blur = LiveLook.blur
              model.livePanel.resetWidth()
              width = model.livePanel.widthShare
            }
            .gridCellColumns(3)
            .gridCellAnchor(.trailing)
            .help("Back to the Look the Window Had at First")
          }
        }
        .font(.system(size: 12))
        .controlSize(.small)
        .padding(14)
        .frame(width: 280)
      }
    }
  }

  private func option(
    _ symbol: String, isOn: Bool, help: String, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .foregroundStyle(isOn ? Theme.accent : Theme.textTertiary)
    }
    .buttonStyle(.borderless)
    .help(help)
    .accessibilityLabel(help)
  }

  @ViewBuilder private var controls: some View {
    HStack(spacing: 10) {
      if live.isActive {
        Image(systemName: "waveform")
          .foregroundStyle(Theme.accent)
          .opacity(0.35 + 0.65 * Double(live.level))
        Text("\(live.source?.name ?? "") → \(live.target.map(Translator.name) ?? "")")
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(Theme.textSecondary)
          .lineLimit(1)
        Spacer(minLength: 8)
        // How far behind the speaker the words are shown, for those who want to know.
        if showsDelay, let last = live.lastDelay, let average = live.averageDelay {
          Text(
            verbatim: String(
              format: "%.1f–%.1f s behind · %.1f s on average",
              last.lowerBound, last.upperBound, average)
          )
          .font(.system(size: 11).monospacedDigit())
          .foregroundStyle(Theme.textTertiary)
          .lineLimit(1)
        }
        display
        Button("Stop") { Task { await live.stop() } }
      } else {
        Picker("Source", selection: $source) {
          ForEach(sources, id: \.self) { Text($0.name).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
        Image(systemName: "arrow.right").foregroundStyle(Theme.textTertiary)
        Picker("Language", selection: $language) {
          ForEach(languages, id: \.minimalIdentifier) {
            Text(Translator.name($0)).tag($0.minimalIdentifier)
          }
        }
        .labelsHidden()
        .fixedSize()
        Spacer(minLength: 8)
        display
        Button("Start") {
          guard let target = languages.first(where: { $0.minimalIdentifier == language })
          else { return }
          sourceName = source.name
          Task { await live.start(source, into: target) }
        }
        .keyboardShortcut(.defaultAction)
        .disabled(language.isEmpty || live.state == .starting)
      }
    }
    .controlSize(.small)
    .onHover { inside in if inside, !live.isActive { refreshSources() } }
  }

  @ViewBuilder private var transcript: some View {
    if case .failed(let reason) = live.state {
      message(reason, symbol: "exclamationmark.triangle", tint: Theme.danger)
    } else if live.lines.isEmpty {
      message(
        live.isActive
          ? "Listening… The words appear a moment after they are said."
          : "Choose what to listen to and a language, then Start.",
        symbol: "translate", tint: Theme.textTertiary)
    } else {
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: textSize * 0.55) {
            ForEach(live.lines) { line in
              LiveLine(
                line: line, showsOriginal: showsOriginal, textSize: textSize,
                isLast: line.id == live.lines.last?.id
              )
              .id(line.id)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 22)
          .padding(.top, 16)
          // The last line is read whole: the view is brought to what follows it.
          Color.clear.frame(height: 16).id("end")
        }
        .scrollIndicators(.hidden)
        // The lines leave by the top without being cut through.
        .mask(
          LinearGradient(
            stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12)],
            startPoint: .top, endPoint: .bottom)
        )
        .onChange(of: live.lines) {
          withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("end", anchor: .bottom) }
        }
      }
    }
  }

  private func message(_ text: String, symbol: String, tint: Color) -> some View {
    VStack(spacing: 10) {
      Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(tint)
      Text(text)
        .font(.system(size: 13))
        .foregroundStyle(Theme.textSecondary)
        .multilineTextAlignment(.center)
    }
    .padding(24)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

/// Apple Intelligence, which lets macOS translate without downloading languages one by one.
enum AppleIntelligence {
  /// True on a Mac that can run it and where it is switched off.
  @MainActor static var canBeTurnedOn: Bool {
    #if DEBUG
      if ProcessInfo.processInfo.environment["TYMPAN_MISSING_LANGUAGE"] != nil { return true }
    #endif
    guard #available(macOS 26.0, *) else { return false }
    if case .unavailable(.appleIntelligenceNotEnabled) = SystemLanguageModel.default.availability {
      return true
    }
    return false
  }

  @MainActor static func openSettings() {
    if let address = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension") {
      NSWorkspace.shared.open(address)
    }
  }
}

/// The look the live window has at first, and gets back with Reset.
private enum LiveLook {
  static let textSize = 22.0
  static let opacity = 0.8
  static let blur = 0.6
}

/// Blurs what lies behind a window by a chosen radius.
///
/// AppKit only offers a blur of one strength. The window server has a call that takes a
/// radius, which AppKit does not publish: it is looked up when the app runs, and where it is
/// missing the view below blurs at its only strength.
private enum WindowBlur {
  private typealias Connection = @convention(c) () -> Int32
  private typealias SetRadius = @convention(c) (Int32, Int32, Int32) -> Int32

  // Two addresses in the system's code, found once and never changed.
  private nonisolated(unsafe) static let calls:
    (connection: UnsafeMutableRawPointer, set: UnsafeMutableRawPointer)? = {
      #if DEBUG
        // To see the window as it is on a macOS without the call.
        if ProcessInfo.processInfo.environment["TYMPAN_NO_WINDOW_BLUR"] != nil { return nil }
      #endif
      let handle = dlopen(nil, RTLD_LAZY)
      guard let connection = dlsym(handle, "CGSMainConnectionID"),
        let setRadius = dlsym(handle, "CGSSetWindowBackgroundBlurRadius")
      else { return nil }
      return (connection, setRadius)
    }()

  /// True when this macOS has the call: the strength of the blur can then be chosen.
  static var isAdjustable: Bool { calls != nil }

  @MainActor static func set(radius: Int, of window: NSWindow) -> Bool {
    guard let (connection, setRadius) = calls else { return false }
    let id = unsafeBitCast(connection, to: Connection.self)()
    return unsafeBitCast(setRadius, to: SetRadius.self)(
      id, Int32(window.windowNumber), Int32(radius)) == 0
  }
}

/// Blurs what lies behind the window, at the one strength AppKit has.
private struct BehindWindowBlur: NSViewRepresentable {
  func makeNSView(context: Context) -> NSVisualEffectView {
    let view = NSVisualEffectView()
    view.material = .hudWindow
    view.blendingMode = .behindWindow
    view.state = .active
    return view
  }

  func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private struct LiveLine: View {
  let line: LiveTranslation.Line
  let showsOriginal: Bool
  let textSize: Double
  let isLast: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      let said = Text(line.original).foregroundStyle(Theme.textTertiary)
      // The words still in doubt, fainter: the engine may read them otherwise.
      let guess = Text(
        line.original.isEmpty || line.tentative.isEmpty ? line.tentative : " " + line.tentative
      )
      .foregroundStyle(Theme.textTertiary.opacity(0.55))
      if showsOriginal, line.note == nil,
        line.translation != line.original || !line.tentative.isEmpty
      {
        (said + guess).font(.system(size: max(11, textSize * 0.6)))
      }
      if let translation = line.translation {
        Text(translation)
          .font(.system(size: textSize, weight: .medium))
          .foregroundStyle(isLast ? Theme.text : Theme.textSecondary)
      } else if let note = line.note {
        // Not translated: what was said is shown rather than nothing.
        Text(line.original)
          .font(.system(size: textSize, weight: .medium))
          .foregroundStyle(Theme.textSecondary)
        if !note.isEmpty { Text(note).font(.system(size: 11)).foregroundStyle(Theme.danger) }
      } else if !showsOriginal {
        Text("…").font(.system(size: textSize)).foregroundStyle(Theme.textTertiary)
      }
    }
    .textSelection(.enabled)
  }
}
