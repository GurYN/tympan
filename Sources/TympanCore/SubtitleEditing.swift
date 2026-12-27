import Foundation

/// What the timeline of the editor does to subtitles. Whatever is asked, they stay in order
/// and never run into one another.
extension SubtitleDocument {
  /// A subtitle is never shorter than this: it could not be read, nor taken with the pointer.
  public static let shortest = 0.2

  private func index(of id: SubtitleCue.ID) -> Int? {
    cues.firstIndex { $0.id == id }
  }

  /// The time a subtitle may start from and the time it must end by: its neighbours, or the
  /// two ends of a video of `duration` seconds.
  private func room(around index: Int, duration: Double) -> ClosedRange<Double> {
    let low = index > 0 ? cues[index - 1].end : 0
    let high = index < cues.count - 1 ? cues[index + 1].start : max(duration, cues[index].end)
    return low...max(low, high)
  }

  /// Shows a subtitle earlier or later, as long as it was: `start` is where it is asked to
  /// begin. It stops against its neighbours.
  public mutating func move(_ id: SubtitleCue.ID, to start: Double, duration: Double) {
    guard let index = index(of: id) else { return }
    let room = room(around: index, duration: duration)
    let length = cues[index].end - cues[index].start
    let begin = min(max(start, room.lowerBound), max(room.lowerBound, room.upperBound - length))
    cues[index].start = begin
    cues[index].end = begin + length
  }

  /// Makes a subtitle begin at another time, without moving its end.
  public mutating func trim(_ id: SubtitleCue.ID, start: Double, duration: Double) {
    guard let index = index(of: id) else { return }
    let room = room(around: index, duration: duration)
    cues[index].start = min(
      max(start, room.lowerBound), max(room.lowerBound, cues[index].end - Self.shortest))
  }

  /// Makes a subtitle end at another time, without moving its start.
  public mutating func trim(_ id: SubtitleCue.ID, end: Double, duration: Double) {
    guard let index = index(of: id) else { return }
    let room = room(around: index, duration: duration)
    cues[index].end = max(
      min(end, room.upperBound), min(room.upperBound, cues[index].start + Self.shortest))
  }

  /// Cuts a subtitle in two at `time`, and its text with it. `words` are the words of the
  /// transcript: where they tell how much was said before `time`, the text is cut there;
  /// otherwise in proportion to the time. Returns the second half, or nil when `time` is too
  /// near an end to cut.
  @discardableResult
  public mutating func split(_ id: SubtitleCue.ID, at time: Double, words: [Word] = [])
    -> SubtitleCue.ID?
  {
    guard let index = index(of: id) else { return nil }
    let cue = cues[index]
    guard time - cue.start >= Self.shortest, cue.end - time >= Self.shortest else { return nil }

    let said = words.filter { word in
      let middle = (word.start + word.end) / 2
      return middle >= cue.start && middle < cue.end
    }
    let before = said.count { ($0.start + $0.end) / 2 < time }
    let share =
      said.isEmpty
      ? (time - cue.start) / (cue.end - cue.start) : Double(before) / Double(said.count)
    let written = cue.text.split(whereSeparator: \.isWhitespace)
    // Each half keeps a word when there are two to share.
    let kept =
      written.count < 2
      ? written.count
      : min(max(Int((Double(written.count) * share).rounded()), 1), written.count - 1)

    let second = SubtitleCue(
      text: written[kept...].joined(separator: " "), start: time, end: cue.end,
      speaker: cue.speaker)
    cues[index].text = written[..<kept].joined(separator: " ")
    cues[index].end = time
    cues.insert(second, at: index + 1)
    return second.id
  }

  /// Makes one subtitle of this one and the next: it lasts from the start of the first to
  /// the end of the second. Nothing happens for the last subtitle.
  public mutating func merge(_ id: SubtitleCue.ID) {
    guard let index = index(of: id), index < cues.count - 1 else { return }
    let next = cues.remove(at: index + 1)
    cues[index].text = [cues[index].text, next.text]
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }.joined(separator: " ")
    cues[index].end = next.end
  }

  public mutating func remove(_ id: SubtitleCue.ID) {
    cues.removeAll { $0.id == id }
  }

  /// Adds an empty subtitle at `time`, two seconds long or as long as the room before the
  /// next one allows. Returns it, or nil where a subtitle is shown already or there is no
  /// room.
  @discardableResult
  public mutating func add(at time: Double, duration: Double) -> SubtitleCue.ID? {
    guard time >= 0, cue(at: time) == nil else { return nil }
    let index = cues.firstIndex { $0.start > time } ?? cues.count
    let limit = index < cues.count ? cues[index].start : max(duration, time)
    let end = min(time + 2, limit)
    guard end - time >= Self.shortest else { return nil }
    let cue = SubtitleCue(text: "", start: time, end: end)
    cues.insert(cue, at: index)
    return cue.id
  }

  /// `time`, or the nearest of `points` when one is within `tolerance` of it. `points` are
  /// in order.
  public static func snapped(_ time: Double, to points: [Double], within tolerance: Double)
    -> Double
  {
    var (low, high) = (0, points.count)
    while low < high {
      let middle = (low + high) / 2
      if points[middle] < time { low = middle + 1 } else { high = middle }
    }
    let near = [low - 1, low].filter(points.indices.contains).map { points[$0] }
    guard let nearest = near.min(by: { abs($0 - time) < abs($1 - time) }),
      abs(nearest - time) <= tolerance
    else { return time }
    return nearest
  }
}
