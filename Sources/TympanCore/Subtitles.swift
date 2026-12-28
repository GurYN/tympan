import Foundation

/// One subtitle laid over a video: what is written, and when.
public struct SubtitleCue: Codable, Sendable, Equatable, Identifiable {
  public var id: UUID
  public var text: String
  /// Seconds from the start of the video.
  public var start: Double
  public var end: Double
  /// Who talks, numbered from 1, when the speakers were told apart.
  public var speaker: Int?

  public init(
    id: UUID = UUID(), text: String, start: Double, end: Double, speaker: Int? = nil
  ) {
    self.id = id
    self.text = text
    self.start = start
    self.end = end
    self.speaker = speaker
  }
}

/// A color of a subtitle, each part from 0 to 1.
public struct SubtitleColor: Codable, Sendable, Equatable {
  public var red: Double
  public var green: Double
  public var blue: Double

  public init(red: Double, green: Double, blue: Double) {
    self.red = red
    self.green = green
    self.blue = blue
  }

  public static let white = SubtitleColor(red: 1, green: 1, blue: 1)
  public static let black = SubtitleColor(red: 0, green: 0, blue: 0)
}

/// How the subtitles of a video look. Sizes are fractions of the height of the picture, so
/// that a style looks the same on a small video and on a large one.
public struct SubtitleStyle: Codable, Sendable, Equatable {
  public enum Background: String, Codable, Sendable, CaseIterable {
    case none
    /// Around the text.
    case box
    /// Across the whole picture.
    case band
  }

  /// How a subtitle says who talks, when the speakers were told apart.
  public enum Speakers: String, Codable, Sendable, CaseIterable {
    case none
    /// Their name before what they say, where the speaker changes.
    case name
    /// A color of the text for each of them.
    case color
  }

  /// The colors of the speakers, in turn: the ones the transcript shows them in.
  public static let speakerColors = [
    SubtitleColor(red: 0.608, green: 0.482, blue: 1),
    SubtitleColor(red: 0.36, green: 0.82, blue: 0.76),
    SubtitleColor(red: 1, green: 0.69, blue: 0.36),
    SubtitleColor(red: 0.98, green: 0.52, blue: 0.72),
    SubtitleColor(red: 0.55, green: 0.8, blue: 0.4), SubtitleColor(red: 0.45, green: 0.7, blue: 1),
  ]

  public static func color(of speaker: Int) -> SubtitleColor {
    speakerColors[(max(speaker, 1) - 1) % speakerColors.count]
  }

  /// A font family; empty for the system font.
  public var fontFamily = ""
  /// The size of the letters.
  public var fontSize = 0.05
  public var isBold = true
  public var textColor = SubtitleColor.white
  /// The width of the dark line around the letters; 0 for none.
  public var outline = 0.0
  public var hasShadow = false
  /// The widest a line may be, as a fraction of the width of the picture.
  public var maxWidth = 0.8

  public var background = Background.box
  public var backgroundColor = SubtitleColor.black
  /// From 0, the picture shows through untouched, to 1, the color hides it.
  public var backgroundOpacity = 0.55
  /// How much the picture behind the background is blurred; 0 for not at all.
  public var backgroundBlur = 0.0
  /// From 0, square corners, to 1, fully rounded ends.
  public var cornerRadius = 0.3
  /// The room between the text and the edge of its background.
  public var padding = 0.018

  /// Where the subtitles sit, from 0 (left, top) to 1 (right, bottom). At 0.5 they are
  /// centered; at 1 their bottom edge touches the bottom of the picture.
  public var x = 0.5
  public var y = 0.92
  public var speakers = Speakers.none

  public init() {}

  /// A style written by an earlier version has fewer settings: the others keep their default.
  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    let base = SubtitleStyle()
    func value<Value: Decodable>(_ key: CodingKeys, _ fallback: Value) -> Value {
      (try? values.decodeIfPresent(Value.self, forKey: key)) ?? fallback
    }
    fontFamily = value(.fontFamily, base.fontFamily)
    fontSize = value(.fontSize, base.fontSize)
    isBold = value(.isBold, base.isBold)
    textColor = value(.textColor, base.textColor)
    outline = value(.outline, base.outline)
    hasShadow = value(.hasShadow, base.hasShadow)
    maxWidth = value(.maxWidth, base.maxWidth)
    background = value(.background, base.background)
    backgroundColor = value(.backgroundColor, base.backgroundColor)
    backgroundOpacity = value(.backgroundOpacity, base.backgroundOpacity)
    backgroundBlur = value(.backgroundBlur, base.backgroundBlur)
    cornerRadius = value(.cornerRadius, base.cornerRadius)
    padding = value(.padding, base.padding)
    x = value(.x, base.x)
    y = value(.y, base.y)
    speakers = value(.speakers, base.speakers)
  }
}

/// What is changed in the picture of the video itself, under its subtitles. Each goes from
/// -1 to 1, and 0 leaves the picture as it is.
public struct PictureAdjustment: Codable, Sendable, Equatable {
  public var brightness = 0.0
  public var contrast = 0.0
  /// The light parts of the picture alone, darker or lighter.
  public var highlights = 0.0
  /// The dark parts of the picture alone, darker or lighter.
  public var shadows = 0.0
  /// How vivid the colors are: -1 leaves only grays.
  public var saturation = 0.0
  /// Colder, toward blue, or warmer, toward orange.
  public var warmth = 0.0
  /// True when an upright video is made a wide one: the video stays whole in the middle,
  /// over itself made larger and blurred, which fills the sides.
  public var fillsLandscape = false

  /// True when the colors of the picture are left as they are.
  public var keepsColors: Bool {
    brightness == 0 && contrast == 0 && highlights == 0 && shadows == 0 && saturation == 0
      && warmth == 0
  }

  /// Leaves the colors of the picture as they are.
  public mutating func resetColors() {
    (brightness, contrast, highlights, shadows, saturation, warmth) = (0, 0, 0, 0, 0, 0)
  }

  public init() {}

  /// What is kept may be older or damaged: a value that cannot be read is left at 0.
  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    brightness = (try? values.decodeIfPresent(Double.self, forKey: .brightness)) ?? 0
    contrast = (try? values.decodeIfPresent(Double.self, forKey: .contrast)) ?? 0
    saturation = (try? values.decodeIfPresent(Double.self, forKey: .saturation)) ?? 0
    highlights = (try? values.decodeIfPresent(Double.self, forKey: .highlights)) ?? 0
    shadows = (try? values.decodeIfPresent(Double.self, forKey: .shadows)) ?? 0
    warmth = (try? values.decodeIfPresent(Double.self, forKey: .warmth)) ?? 0
    fillsLandscape = (try? values.decodeIfPresent(Bool.self, forKey: .fillsLandscape)) ?? false
  }
}

/// The subtitles of a video and their look, as the editor keeps them with a history entry.
public struct SubtitleDocument: Codable, Sendable, Equatable {
  /// In the order they are shown.
  public var cues: [SubtitleCue]
  public var style: SubtitleStyle
  /// The language the subtitles are in ("fr"); nil when they are as it was said.
  public var language: String?
  /// The subtitles of the other languages that were worked on, set aside by language; the
  /// ones as it was said are under the empty language.
  public var others: [String: [SubtitleCue]] = [:]
  /// The names given to the speakers, by number.
  public var speakerNames: [Int: String] = [:]
  /// The colors chosen for the speakers of the transcript, by number; the others have the
  /// color of their turn.
  public var speakerColors: [Int: SubtitleColor] = [:]
  /// The brightness, contrast and colors of the video under the subtitles.
  public var picture = PictureAdjustment()

  public init(cues: [SubtitleCue], style: SubtitleStyle = SubtitleStyle()) {
    self.cues = cues
    self.style = style
  }

  /// Subtitles kept by an earlier version have no language, which is as it was said. Apart
  /// from the subtitles themselves, what cannot be read starts again as it does for a new
  /// video, so that one damaged value does not lose the work on the others.
  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    cues = try values.decode([SubtitleCue].self, forKey: .cues)
    style = (try? values.decodeIfPresent(SubtitleStyle.self, forKey: .style)) ?? SubtitleStyle()
    language = (try? values.decodeIfPresent(String.self, forKey: .language)) ?? nil
    others = (try? values.decodeIfPresent([String: [SubtitleCue]].self, forKey: .others)) ?? [:]
    speakerNames = (try? values.decodeIfPresent([Int: String].self, forKey: .speakerNames)) ?? [:]
    speakerColors =
      (try? values.decodeIfPresent([Int: SubtitleColor].self, forKey: .speakerColors)) ?? [:]
    picture =
      (try? values.decodeIfPresent(PictureAdjustment.self, forKey: .picture))
      ?? PictureAdjustment()
  }

  /// The color of a speaker: the one chosen for them, or the one of their turn.
  public func color(of speaker: Int) -> SubtitleColor {
    speakerColors[speaker] ?? SubtitleStyle.color(of: speaker)
  }

  /// Shows the subtitles of another language. The ones shown are set aside as they are, to
  /// come back with their language; the others come back as they were left, or are made by
  /// `start` the first time.
  public mutating func show(_ language: String?, start: () -> [SubtitleCue]) {
    guard language != self.language else { return }
    others[self.language ?? ""] = cues
    cues = others.removeValue(forKey: language ?? "") ?? start()
    self.language = language
  }

  /// The subtitles of a translation. `segments` are its sentences, each with the time it
  /// was said in: a translation has no word timings, so a sentence too long for one
  /// subtitle is shared out and each part takes its share of the time.
  public static func cues(translated segments: [Segment]) -> [SubtitleCue] {
    var cues: [SubtitleCue] = []
    for segment in segments {
      let written = segment.text.split(whereSeparator: \.isWhitespace).map {
        Word(text: String($0), start: 0, end: 0)
      }
      let pieces = shared(written, maxCharacters: 84)
      let total = Double(max(1, written.reduce(0) { $0 + $1.text.count }))
      var done = 0.0
      for piece in pieces {
        let start = segment.start + (segment.end - segment.start) * done / total
        done += Double(written[piece].reduce(0) { $0 + $1.text.count })
        let end = segment.start + (segment.end - segment.start) * done / total
        cues.append(
          SubtitleCue(
            text: written[piece].map(\.text).joined(separator: " "), start: start,
            end: max(start, end), speaker: segment.speaker))
      }
    }
    for index in cues.indices.dropLast() where cues[index].end > cues[index + 1].start {
      cues[index].end = max(cues[index].start, cues[index + 1].start)
    }
    return cues
  }

  /// What a subtitle writes: its text, after the name of who talks where the look asks for
  /// names and the speaker is not the one of the subtitle before.
  public func written(_ cue: SubtitleCue) -> String {
    let text = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard style.speakers == .name, let speaker = cue.speaker, !text.isEmpty,
      let index = cues.firstIndex(where: { $0.id == cue.id }),
      index == 0 || cues[index - 1].speaker != speaker
    else { return text }
    return "\(speakerNames[speaker] ?? "Speaker \(speaker)"): \(text)"
  }

  /// The color of the text of a subtitle: the speaker's where the look asks for it.
  public func textColor(of cue: SubtitleCue) -> SubtitleColor {
    guard style.speakers == .color, let speaker = cue.speaker else { return style.textColor }
    return color(of: speaker)
  }

  /// The subtitles a transcript starts with: two lines at most, cut at the ends of sentences,
  /// at silences and where the speaker changes. A sentence too long for one subtitle is
  /// shared out between several of about the same length.
  public init(transcript: Transcript, style: SubtitleStyle = SubtitleStyle()) {
    let words = transcript.words
    // Whole sentences first, however long.
    var limits = SubtitleSegmenter.Limits()
    limits.maxCharacters = .max
    limits.maxDuration = .infinity
    var cues: [SubtitleCue] = []
    for sentence in SubtitleSegmenter.ranges(of: words, limits: limits) {
      for piece in Self.shared(Array(words[sentence]), maxCharacters: 84) {
        let said = words[
          (sentence.lowerBound + piece.lowerBound)..<(sentence.lowerBound + piece.upperBound)]
        guard let first = said.first, let last = said.last else { continue }
        cues.append(
          SubtitleCue(
            text: said.map(\.text).joined(separator: " "), start: first.start,
            end: max(last.end, first.start), speaker: first.speaker))
      }
    }
    // A subtitle never runs into the next one.
    for index in cues.indices.dropLast() where cues[index].end > cues[index + 1].start {
      cues[index].end = max(cues[index].start, cues[index + 1].start)
    }
    self.init(cues: cues, style: style)
  }

  /// Shares the words of a sentence out between as few subtitles as hold them, each of
  /// `maxCharacters` at most and all about as long, cut after a comma rather than in the
  /// middle of a clause: no subtitle is left with the last word alone.
  static func shared(_ words: [Word], maxCharacters: Int) -> [Range<Int>] {
    // Where each word ends in the sentence, in characters.
    var ends: [Int] = []
    for word in words { ends.append((ends.last.map { $0 + 1 } ?? 0) + word.text.count) }
    guard let total = ends.last, total > maxCharacters, words.count > 1 else {
      return words.isEmpty ? [] : [0..<words.count]
    }
    var pieces = (total + maxCharacters - 1) / maxCharacters
    while pieces < words.count {
      var cuts: [Int] = []
      for piece in 1..<pieces {
        let target = total * piece / pieces
        let from = (cuts.last ?? 0)
        // A cut after a comma is worth being a little further from the even share.
        let best = (from..<words.count - 1).min { one, other in
          score(ends[one], words[one], target, maxCharacters)
            < score(ends[other], words[other], target, maxCharacters)
        }
        guard let best else { break }
        cuts.append(best + 1)
      }
      let bounds = [0] + cuts + [words.count]
      let ranges = zip(bounds, bounds.dropFirst()).map { $0..<$1 }
      let fits = ranges.allSatisfy { range in
        range.isEmpty
          || ends[range.upperBound - 1]
            - (range.lowerBound > 0 ? ends[range.lowerBound - 1] + 1 : 0)
            <= maxCharacters
      }
      if fits, cuts.count == pieces - 1 { return ranges.filter { !$0.isEmpty } }
      pieces += 1
    }
    return words.indices.map { $0..<$0 + 1 }
  }

  private static func score(_ end: Int, _ word: Word, _ target: Int, _ maxCharacters: Int) -> Int {
    let endsClause = word.text.last.map(",;:".contains) ?? false
    return abs(end - target) - (endsClause ? maxCharacters / 3 : 0)
  }

  /// The subtitle on screen at `time`, if there is one.
  public func cue(at time: Double) -> SubtitleCue? {
    // The last one that started: the cues are in order.
    var (low, high) = (0, cues.count)
    while low < high {
      let middle = (low + high) / 2
      if cues[middle].start <= time { low = middle + 1 } else { high = middle }
    }
    guard low > 0, time < cues[low - 1].end else { return nil }
    return cues[low - 1]
  }
}
