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
  }
}

/// The subtitles of a video and their look, as the editor keeps them with a history entry.
public struct SubtitleDocument: Codable, Sendable, Equatable {
  /// In the order they are shown.
  public var cues: [SubtitleCue]
  public var style: SubtitleStyle

  public init(cues: [SubtitleCue], style: SubtitleStyle = SubtitleStyle()) {
    self.cues = cues
    self.style = style
  }

  /// The subtitles a transcript starts with: two lines at most, cut at the ends of sentences,
  /// at silences and where the speaker changes. A sentence too long for one subtitle is cut
  /// after a comma where it has one.
  public init(transcript: Transcript, style: SubtitleStyle = SubtitleStyle()) {
    var limits = SubtitleSegmenter.Limits()
    limits.breaksAtClause = true
    self.init(
      cues: SubtitleSegmenter.segments(from: transcript.words, limits: limits).map {
        SubtitleCue(text: $0.text, start: $0.start, end: $0.end, speaker: $0.speaker)
      }, style: style)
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
