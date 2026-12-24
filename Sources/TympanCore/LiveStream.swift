import Accelerate
import Foundation

/// The sound handed to the engine for one pass of a live transcription.
public struct LivePass: Sendable, Equatable {
  public var samples: [Float]
  /// Where the samples start, in samples since the stream began.
  public var startSample: Int
  /// True when the speaker paused after these words: what the engine reads is kept as it is.
  public var isFinal: Bool
}

/// What a pass taught: the words that will not change any more, and those that still may.
public struct LiveUpdate: Sendable, Equatable {
  /// Words with their times in seconds since the stream began.
  public var confirmed: [Word]
  public var tentative: [String]
  /// True when the speaker paused after the confirmed words.
  public var paused: Bool
}

/// Transcribes speech while it is being said.
///
/// The sound being said is read again and again, a little longer each time. A word is kept once
/// two passes in a row agree on it: until then it is shown as a guess. The sound of the words
/// kept is let go, save a moment of it that gives the engine its bearings, so a pass stays
/// short however long the speaker goes on. Nothing is ever cut blindly in the middle of a word.
public struct LiveStream: Sendable {
  public struct Configuration: Sendable {
    public var sampleRate: Double = engineSampleRate
    /// New sound needed before the engine reads again.
    public var stepSeconds: Double = 0.35
    /// The silence after which the speaker is taken to have paused.
    public var pauseSeconds: Double = 0.4
    /// From this length on, the sound of the words kept is let go.
    public var trimAfterSeconds: Double = 3.5
    /// Kept before the first word still in doubt.
    public var contextSeconds: Double = 1
    /// The longest sound the engine is given.
    public var maxSeconds: Double = 8
    /// Silence kept around speech.
    public var padSeconds: Double = 0.2
    public var blockSeconds: Double = 0.05
    /// Under this level, a block is silence whatever the rest sounds like.
    public var noiseFloor: Float = 0.004
    /// A block is speech from this share of the loudest sound heard lately.
    public var relativeThreshold: Float = 0.12

    public init() {}

    public init(maxSeconds: Double) {
      self.maxSeconds = maxSeconds
      trimAfterSeconds = min(trimAfterSeconds, maxSeconds - 1.5)
    }
  }

  public let configuration: Configuration
  private var buffer: [Float] = []
  private var bufferStart = 0
  /// Up to where the loudness of the buffer was measured.
  private var scanned = 0
  private var peak: Float = 0
  /// The end of the last block of speech still in the buffer.
  private var lastLoudEnd: Int?
  private var loudBlocks = 0
  /// The end of the sound given to the last pass.
  private var passedTo = 0
  /// The end of the last word kept, in seconds.
  private var confirmedTo: Double = 0
  /// What the pass before read.
  private var previous: [Word] = []
  /// Where the sound may be let go: after a word kept, and whether that word ended a sentence.
  private var boundaries: [(time: Double, endsSentence: Bool)] = []
  /// The last words kept, without case or punctuation: where a new reading takes up.
  private var tail: [String] = []
  /// True when the buffer starts in the middle of a sentence.
  private var startsMidSentence = false

  public init(configuration: Configuration = .init()) {
    self.configuration = configuration
  }

  private func samples(in seconds: Double) -> Int { Int(seconds * configuration.sampleRate) }
  private var end: Int { bufferStart + buffer.count }

  public mutating func append(_ samples: [Float]) {
    buffer.append(contentsOf: samples)
    let block = max(1, self.samples(in: configuration.blockSeconds))
    scanned = max(scanned, bufferStart)
    while scanned + block <= end {
      var energy: Float = 0
      buffer.withUnsafeBufferPointer { pointer in
        guard let base = pointer.baseAddress else { return }
        vDSP_rmsqv(base + (scanned - bufferStart), 1, &energy, vDSP_Length(block))
      }
      // The loudest sound fades, so a quiet speaker after a loud one is still heard.
      peak = max(peak * 0.9995, energy)
      if energy >= max(configuration.noiseFloor, configuration.relativeThreshold * peak) {
        lastLoudEnd = scanned + block
        loudBlocks += 1
      }
      scanned += block
    }
    if lastLoudEnd == nil { keepOnlyTheEnd() }
  }

  /// Nothing but silence: only the end of it is kept, in case speech starts in it.
  private mutating func keepOnlyTheEnd() {
    drop(to: end - samples(in: configuration.padSeconds))
  }

  private mutating func drop(to sample: Int) {
    let count = min(buffer.count, sample - bufferStart)
    guard count > 0 else { return }
    buffer.removeFirst(count)
    bufferStart += count
  }

  /// The sound the engine should read now, if there is enough that is new.
  public mutating func nextPass() -> LivePass? {
    guard let lastLoudEnd else { return nil }
    let limit = samples(in: configuration.maxSeconds)
    if end - lastLoudEnd >= samples(in: configuration.pauseSeconds) {
      // A click, not a word: nothing was being said.
      if loudBlocks < 3, previous.isEmpty, !startsMidSentence {
        reset(to: end)
        return nil
      }
      return lastPass(upTo: lastLoudEnd)
    }
    guard end - passedTo >= samples(in: configuration.stepSeconds) else { return nil }
    passedTo = end
    let from = max(0, buffer.count - limit)
    return LivePass(
      samples: Array(buffer[from...]), startSample: bufferStart + from, isFinal: false)
  }

  /// The sound of the words not kept yet, when the listening stops in the middle of them.
  public mutating func finish() -> LivePass? {
    guard let lastLoudEnd, loudBlocks >= 3 || !previous.isEmpty || startsMidSentence else {
      return nil
    }
    return lastPass(upTo: lastLoudEnd)
  }

  /// What is left to read, up to the last sound of speech and a little silence after it.
  private mutating func lastPass(upTo lastLoudEnd: Int) -> LivePass {
    let limit = samples(in: configuration.maxSeconds)
    let count = min(
      buffer.count, lastLoudEnd + samples(in: configuration.padSeconds) - bufferStart)
    passedTo = bufferStart + count
    return LivePass(
      samples: Array(buffer[max(0, count - limit)..<count]),
      startSample: bufferStart + max(0, count - limit), isFinal: true)
  }

  /// Takes what the engine read in a pass, with its times counted from the start of the pass.
  public mutating func apply(_ words: [Word], to pass: LivePass) -> LiveUpdate {
    let offset = Double(pass.startSample) / configuration.sampleRate
    var heard = words.map {
      Word(text: $0.text, start: $0.start + offset, end: $0.end + offset)
    }
    // The engine starts what it reads with a capital, also in the middle of a sentence.
    if startsMidSentence, let first = heard.first?.text, first != "I", !first.hasPrefix("I'"),
      let letter = first.first, letter.isUppercase,
      !first.dropFirst().contains(where: \.isUppercase)
    {
      heard[0].text = letter.lowercased() + first.dropFirst()
    }
    let fresh = Array(heard[firstNew(in: heard)...])

    if pass.isFinal {
      reset(to: pass.startSample + pass.samples.count)
      return LiveUpdate(confirmed: fresh, tentative: [], paused: true)
    }

    // Two passes agree on a word: it is kept. Never the last one, which may be half said and
    // carries a full stop that is the engine's.
    let old = previous[firstNew(in: previous)...].map(\.text)
    var kept = 0
    while kept < min(fresh.count - 1, old.count),
      Self.plain(fresh[kept].text) == Self.plain(old[kept])
    {
      kept += 1
    }
    previous = heard
    keep(fresh, upTo: kept)

    let duration = { [configuration] (count: Int) in Double(count) / configuration.sampleRate }
    if duration(buffer.count) > configuration.trimAfterSeconds {
      // Let go of what was kept, save a moment before the first word in doubt.
      let latest = confirmedTo - configuration.contextSeconds
      if let boundary = boundaries.last(where: { $0.time <= latest }) { letGo(at: boundary) }
    }
    if duration(buffer.count) >= configuration.maxSeconds - 1 {
      // The passes never agree, and the sound cannot grow any more.
      if fresh.count - kept >= 2 {
        keep(fresh, upTo: fresh.count - 1, from: kept)
        kept = fresh.count - 1
        if let boundary = boundaries.last { letGo(at: boundary) }
      } else {
        // Nothing that reads as words: music, noise.
        let from = end - samples(in: configuration.contextSeconds)
        drop(to: from)
        confirmedTo = max(confirmedTo, duration(from))
        previous = []
        boundaries = []
        tail = []
        return LiveUpdate(confirmed: [], tentative: [], paused: false)
      }
    }
    return LiveUpdate(
      confirmed: Array(fresh[..<kept]), tentative: fresh[kept...].map(\.text), paused: false)
  }

  private mutating func keep(_ fresh: [Word], upTo count: Int, from start: Int = 0) {
    for index in start..<count {
      let word = fresh[index]
      let next = index + 1 < fresh.count ? fresh[index + 1].start : word.end
      boundaries.append(
        ((word.end + max(word.end, next)) / 2, SubtitleSegmenter.endsSentence(word.text)))
      confirmedTo = max(confirmedTo, word.end)
      tail.append(Self.plain(word.text))
    }
    tail = Array(tail.suffix(4))
  }

  /// Where the words not yet kept start in a reading.
  ///
  /// The clock says about where; the words kept say exactly. The engine does not put a word
  /// at the same instant from one reading to the next, and the clock alone would now and then
  /// say a word twice or skip one.
  private func firstNew(in words: [Word]) -> Int {
    let byClock =
      words.firstIndex { ($0.start + $0.end) / 2 > confirmedTo } ?? words.count
    guard !tail.isEmpty else { return byClock }
    var best = (index: byClock, score: 0)
    for shift in [0, 1, -1, 2, -2] {
      let index = byClock + shift
      guard index >= 0, index <= words.count else { continue }
      var score = 0
      while score < min(index, tail.count),
        Self.plain(words[index - 1 - score].text) == tail[tail.count - 1 - score]
      {
        score += 1
      }
      if score > best.score { best = (index, score) }
    }
    return best.index
  }

  private mutating func letGo(at boundary: (time: Double, endsSentence: Bool)) {
    let sample = Int(boundary.time * configuration.sampleRate)
    guard sample > bufferStart else { return }
    drop(to: sample)
    startsMidSentence = !boundary.endsSentence
    boundaries.removeAll { $0.time <= boundary.time }
  }

  /// After a pause: what was said is over, and what follows starts afresh.
  private mutating func reset(to sample: Int) {
    drop(to: sample)
    confirmedTo = max(confirmedTo, Double(sample) / configuration.sampleRate)
    previous = []
    boundaries = []
    tail = []
    startsMidSentence = false
    if let loud = lastLoudEnd, loud > sample {
      // The speaker took up again while the engine was reading.
      loudBlocks = 3
    } else {
      lastLoudEnd = nil
      loudBlocks = 0
      keepOnlyTheEnd()
    }
  }

  /// A word without its case and punctuation, to compare two readings.
  static func plain(_ word: String) -> String {
    String(word.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains))
  }

  /// True when a word closes a sentence.
  public static func endsSentence(_ word: String) -> Bool {
    SubtitleSegmenter.endsSentence(word)
  }
}

/// Puts the words kept by a live transcription into lines to show and translate.
///
/// A line ends with its sentence, with the speaker's pause, or at a comma when the sentence
/// runs on: a reader follows lines, not paragraphs.
public struct LiveSentences: Sendable {
  /// A comma closes a line from this length on; any word does from the second.
  static let comfortableCharacters = 100
  static let maxCharacters = 180

  /// The words kept of the sentence being said.
  public private(set) var open = ""

  public init() {}

  /// Adds what a pass taught and returns the lines it completes.
  public mutating func add(_ update: LiveUpdate) -> [String] {
    var lines: [String] = []
    for word in update.confirmed {
      open += open.isEmpty ? word.text : " " + word.text
      let breathes = word.text.hasSuffix(",") || word.text.hasSuffix(";")
      if SubtitleSegmenter.endsSentence(word.text) || open.count >= Self.maxCharacters
        || (breathes && open.count >= Self.comfortableCharacters)
      {
        lines.append(open)
        open = ""
      }
    }
    if update.paused, !open.isEmpty {
      lines.append(open)
      open = ""
    }
    return lines
  }

  /// The words still in doubt, as they are shown after the line being said.
  public static func guess(_ update: LiveUpdate) -> String {
    var text = update.tentative.joined(separator: " ")
    // The engine closes whatever it reads with a full stop, which is not the speaker's.
    if text.hasSuffix("."), !text.hasSuffix("..") { text.removeLast() }
    return text
  }
}
