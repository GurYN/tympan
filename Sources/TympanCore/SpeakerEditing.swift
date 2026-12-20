import Foundation

/// The speakers of a transcript, and the corrections a reader makes to them.
extension Transcript {
  /// The numbers of the speakers, in ascending order; empty when nobody told them apart.
  public var speakers: [Int] {
    Set(words.compactMap(\.speaker)).sorted()
  }

  public func name(of speaker: Int) -> String {
    speakerNames[speaker] ?? "Speaker \(speaker)"
  }

  /// Names a speaker everywhere they talk; an empty name gives "Speaker 2" back.
  public mutating func renameSpeaker(_ speaker: Int, to name: String) {
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    speakerNames[speaker] = name.isEmpty ? nil : name
    writeText()
  }

  /// Says that someone else talks from the word at `index`, until the speaker next changes.
  ///
  /// - Parameter speaker: One of `speakers`, or nil for someone new. In a transcript without
  ///   speakers, everything said so far goes to speaker 1.
  public mutating func setSpeaker(_ speaker: Int?, fromWord index: Int) {
    guard words.indices.contains(index) else { return }
    if speakers.isEmpty {
      for position in words.indices { words[position].speaker = 1 }
    }
    let target = speaker ?? (speakers.last ?? 0) + 1
    let current = words[index].speaker
    var position = index
    while position < words.count, words[position].speaker == current {
      words[position].speaker = target
      position += 1
    }
    writeText()
  }

  /// Gives everything `speaker` says to `other`: the two were one person.
  public mutating func mergeSpeaker(_ speaker: Int, into other: Int) {
    guard speaker != other, speakers.contains(speaker) else { return }
    for position in words.indices where words[position].speaker == speaker {
      words[position].speaker = other
    }
    speakerNames[speaker] = nil
    writeText()
  }

  /// How long each speaker talks, in seconds: the length of their words.
  public var speakingTime: [Int: Double] {
    var time: [Int: Double] = [:]
    for word in words {
      if let speaker = word.speaker { time[speaker, default: 0] += max(0, word.end - word.start) }
    }
    return time
  }

  /// The text follows the words once they have speakers: "John: …".
  /// A speaker who no longer talks loses their name, so that a new one does not inherit it,
  /// and a single speaker left without a name is no longer labelled.
  private mutating func writeText() {
    let speakers = speakers
    guard !speakers.isEmpty else { return }
    speakerNames = speakerNames.filter { speakers.contains($0.key) }
    if speakers.count == 1, speakerNames.isEmpty {
      for position in words.indices { words[position].speaker = nil }
    }
    text = SpeakerAttribution.text(of: words, names: speakerNames)
  }
}
