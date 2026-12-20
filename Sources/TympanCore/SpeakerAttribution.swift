import Foundation

/// A stretch of audio where one speaker talks, as a diarizer reports it.
public struct SpeakerTurn: Codable, Sendable, Equatable {
  /// Speakers are numbered from 1, in the order they first talk.
  public var speaker: Int
  public var start: Double
  public var end: Double

  public init(speaker: Int, start: Double, end: Double) {
    self.speaker = speaker
    self.start = start
    self.end = end
  }
}

public enum SpeakerAttribution {
  /// Leaves out the speakers who talk less than `minimum` seconds in all, and numbers the
  /// others again in the order they first talk. A diarizer tuned to tell close voices apart
  /// also hears a new voice in a cough or a few words: those go to their neighbours.
  public static func withoutBriefSpeakers(_ turns: [SpeakerTurn], minimum: Double)
    -> [SpeakerTurn]
  {
    var spoken: [Int: Double] = [:]
    for turn in turns { spoken[turn.speaker, default: 0] += turn.end - turn.start }
    let kept = turns.filter { spoken[$0.speaker, default: 0] >= minimum }
    // Everyone is brief in a very short recording: nothing to fold into.
    guard !kept.isEmpty else { return turns }
    var numbers: [Int: Int] = [:]
    return kept.map { turn in
      let number = numbers[turn.speaker] ?? numbers.count + 1
      numbers[turn.speaker] = number
      return SpeakerTurn(speaker: number, start: turn.start, end: turn.end)
    }
  }

  /// A sentence goes whole to a speaker who says at least this share of it.
  static let sentenceShare = 0.7

  /// Gives each word the speaker whose turns cover it most, the nearest turn when none does.
  ///
  /// A turn rarely starts exactly between two words: a sentence that is mostly one speaker's
  /// goes to that speaker whole, so its first or last words do not land with a neighbour.
  public static func assign(_ words: [Word], turns: [SpeakerTurn]) -> [Word] {
    guard !turns.isEmpty else { return words }
    var words = words
    for index in words.indices { words[index].speaker = speaker(of: words[index], in: turns) }

    var start = words.startIndex
    for index in words.indices {
      let isLast = index == words.index(before: words.endIndex)
      guard isLast || endsSentence(words[index]) || words[index + 1].start - words[index].end > 1
      else { continue }
      let sentence = start...index
      start = index + 1
      var spoken: [Int: Double] = [:]
      for word in words[sentence] {
        spoken[word.speaker ?? 0, default: 0] += max(word.end - word.start, 0.01)
      }
      let total = spoken.values.reduce(0, +)
      guard let main = spoken.max(by: { ($0.value, -$0.key) < ($1.value, -$1.key) }),
        main.value >= total * sentenceShare
      else { continue }
      for position in sentence { words[position].speaker = main.key }
    }
    return words
  }

  /// The transcript as paragraphs, one per stretch of a speaker: "Speaker 1: …", or the name
  /// given to that speaker.
  public static func text(of words: [Word], names: [Int: String] = [:]) -> String {
    var paragraphs: [(speaker: Int?, text: String)] = []
    for word in words {
      if let last = paragraphs.last, last.speaker == word.speaker {
        paragraphs[paragraphs.count - 1].text += " " + word.text
      } else {
        paragraphs.append((word.speaker, word.text))
      }
    }
    return paragraphs.map { paragraph in
      paragraph.speaker.map { "\(names[$0] ?? "Speaker \($0)"): \(paragraph.text)" }
        ?? paragraph.text
    }.joined(separator: "\n\n")
  }

  static func endsSentence(_ word: Word) -> Bool {
    word.text.last.map { ".?!…".contains($0) } ?? false
  }

  static func speaker(of word: Word, in turns: [SpeakerTurn]) -> Int {
    var covered: [Int: Double] = [:]
    for turn in turns {
      let overlap = min(word.end, turn.end) - max(word.start, turn.start)
      if overlap > 0 { covered[turn.speaker, default: 0] += overlap }
    }
    // Ties go to the lowest number, so the result does not depend on the order of the turns.
    if let best = covered.max(by: { ($0.value, -$0.key) < ($1.value, -$1.key) }) {
      return best.key
    }
    let middle = (word.start + word.end) / 2
    func distance(_ turn: SpeakerTurn) -> Double {
      middle < turn.start ? turn.start - middle : max(0, middle - turn.end)
    }
    return turns.min { distance($0) < distance($1) }?.speaker ?? 1
  }
}
