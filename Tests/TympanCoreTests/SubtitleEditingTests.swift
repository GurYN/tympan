import Foundation
import Testing

@testable import TympanCore

@Suite struct SubtitleEditingTests {
  /// Three subtitles: 1–2, 3–5 and 8–9, in a video of ten seconds.
  private var document: SubtitleDocument {
    SubtitleDocument(cues: [
      SubtitleCue(text: "One", start: 1, end: 2),
      SubtitleCue(text: "Two words and two more", start: 3, end: 5),
      SubtitleCue(text: "Three", start: 8, end: 9),
    ])
  }

  private func times(_ document: SubtitleDocument) -> [[Double]] {
    document.cues.map { [$0.start, $0.end] }
  }

  @Test func aSubtitleMovesAsLongAsItWasAndStopsAgainstItsNeighbours() {
    var moved = document
    let second = moved.cues[1].id
    moved.move(second, to: 4, duration: 10)
    #expect(times(moved) == [[1, 2], [4, 6], [8, 9]])

    moved.move(second, to: 7.5, duration: 10)
    #expect(times(moved) == [[1, 2], [6, 8], [8, 9]])
    moved.move(second, to: 0, duration: 10)
    #expect(times(moved) == [[1, 2], [2, 4], [8, 9]])

    // The first stops at the start of the video, the last at its end.
    moved.move(moved.cues[0].id, to: -3, duration: 10)
    moved.move(moved.cues[2].id, to: 20, duration: 10)
    #expect(times(moved) == [[0, 1], [2, 4], [9, 10]])
  }

  @Test func anEndIsPulledWithoutMovingTheOtherNorPassingIt() {
    var trimmed = document
    let second = trimmed.cues[1].id
    trimmed.trim(second, start: 2.5, duration: 10)
    trimmed.trim(second, end: 6, duration: 10)
    #expect(times(trimmed) == [[1, 2], [2.5, 6], [8, 9]])

    // Against the neighbours.
    trimmed.trim(second, start: 0, duration: 10)
    trimmed.trim(second, end: 20, duration: 10)
    #expect(times(trimmed) == [[1, 2], [2, 8], [8, 9]])

    // An end never passes the other: the subtitle keeps a length.
    trimmed.trim(second, start: 9, duration: 10)
    #expect(times(trimmed)[1] == [7.8, 8])
    trimmed.trim(second, end: 0, duration: 10)
    #expect(times(trimmed)[1] == [7.8, 8])
  }

  @Test func aSubtitleIsCutInTwoWithItsText() throws {
    var cut = document
    let half = cut.split(cut.cues[1].id, at: 4)
    let second = try #require(half)
    #expect(times(cut) == [[1, 2], [3, 4], [4, 5], [8, 9]])
    // Half the time, half the words, rounded.
    #expect(cut.cues.map(\.text) == ["One", "Two words and", "two more", "Three"])
    #expect(cut.cues[2].id == second)

    // Too near an end, or outside: nothing is cut.
    let near = cut.split(cut.cues[0].id, at: 1.1)
    let outside = cut.split(cut.cues[0].id, at: 5)
    #expect(near == nil)
    #expect(outside == nil)
    #expect(cut.cues.count == 4)
  }

  @Test func theTextIsCutWhereTheWordsSayItWas() {
    var cut = document
    // Four of the five words were said in the first half second.
    let words = [3.0, 3.1, 3.2, 3.3, 4.8].map { Word(text: "w", start: $0, end: $0 + 0.05) }
    cut.split(cut.cues[1].id, at: 4, words: words)
    #expect(cut.cues.map(\.text) == ["One", "Two words and two", "more", "Three"])
  }

  @Test func aSingleWordStaysInTheFirstHalf() {
    var cut = document
    cut.split(cut.cues[0].id, at: 1.5)
    #expect(cut.cues.prefix(2).map(\.text) == ["One", ""])
  }

  @Test func twoSubtitlesBecomeOne() {
    var merged = document
    merged.merge(merged.cues[0].id)
    #expect(times(merged) == [[1, 5], [8, 9]])
    #expect(merged.cues[0].text == "One Two words and two more")

    // The last one has nothing to be merged with.
    merged.merge(merged.cues[1].id)
    #expect(merged.cues.count == 2)
  }

  @Test func aSubtitleIsAddedWhereThereIsRoom() throws {
    var added = document
    let first = added.add(at: 5.5, duration: 10)
    let new = try #require(first)
    #expect(times(added) == [[1, 2], [3, 5], [5.5, 7.5], [8, 9]])
    #expect(added.cues[2].id == new)
    #expect(added.cues[2].text.isEmpty)

    // Shorter before the next one, and not at all in a subtitle or without room.
    let short = added.add(at: 2.4, duration: 10)
    #expect(short != nil)
    #expect(times(added)[1] == [2.4, 3])
    let inside = added.add(at: 3.5, duration: 10)
    let tight = added.add(at: 7.9, duration: 10)
    #expect(inside == nil)
    #expect(tight == nil)
    // After the last one, up to the end of the video.
    let last = added.add(at: 9.5, duration: 10)
    #expect(last != nil)
    #expect(times(added).last == [9.5, 10])
  }

  @Test func aSubtitleIsRemoved() {
    var removed = document
    removed.remove(removed.cues[1].id)
    #expect(removed.cues.map(\.text) == ["One", "Three"])
  }

  @Test func aTimeGoesToTheNearestPointWhenOneIsClose() {
    let points = [1.0, 2.0, 2.4, 5.0]
    #expect(SubtitleDocument.snapped(2.1, to: points, within: 0.15) == 2)
    #expect(SubtitleDocument.snapped(2.3, to: points, within: 0.15) == 2.4)
    #expect(SubtitleDocument.snapped(3.5, to: points, within: 0.15) == 3.5)
    #expect(SubtitleDocument.snapped(0.9, to: points, within: 0.15) == 1)
    #expect(SubtitleDocument.snapped(5.1, to: points, within: 0.15) == 5)
    #expect(SubtitleDocument.snapped(3, to: [], within: 1) == 3)
  }
}
