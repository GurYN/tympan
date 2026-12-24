import Foundation
import Testing

@testable import TympanCore

@Suite struct LiveStreamTests {
  private func tone(_ seconds: Double, amplitude: Float = 0.3) -> [Float] {
    (0..<Int(seconds * 16_000)).map { amplitude * sin(Float($0) * 0.3) }
  }
  private func silence(_ seconds: Double) -> [Float] {
    [Float](repeating: 0, count: Int(seconds * 16_000))
  }
  /// Words of 0.4 s said one after the other from the start of the pass.
  private func words(_ text: String, from start: Double = 0) -> [Word] {
    text.split(separator: " ").enumerated().map { index, word in
      Word(
        text: String(word), start: start + Double(index) * 0.4,
        end: start + Double(index) * 0.4 + 0.35)
    }
  }

  @Test func silenceIsNotRead() {
    var stream = LiveStream()
    stream.append(silence(3))
    #expect(stream.nextPass() == nil)
  }

  @Test func aClickIsNotRead() {
    var stream = LiveStream()
    stream.append(silence(0.5) + tone(0.1) + silence(1))
    #expect(stream.nextPass() == nil)
  }

  @Test func theEngineReadsAgainEveryThirdOfASecond() {
    var stream = LiveStream()
    stream.append(tone(0.3))
    #expect(stream.nextPass() == nil)
    stream.append(tone(0.3))
    let pass = stream.nextPass()
    #expect(pass?.isFinal == false)
    #expect(pass?.samples.count == Int(0.6 * 16_000))
    stream.append(tone(0.3))
    #expect(stream.nextPass() == nil)
  }

  @Test func aWordIsKeptOnceTwoPassesAgree() throws {
    var stream = LiveStream()
    stream.append(tone(1))
    var next = stream.nextPass()
    var pass = try #require(next)
    var update = stream.apply(words("Hello to."), to: pass)
    #expect(update.confirmed.isEmpty)
    #expect(update.tentative == ["Hello", "to."])

    stream.append(tone(0.8))
    next = stream.nextPass()
    pass = try #require(next)
    update = stream.apply(words("Hello to every one."), to: pass)
    // The second reading changed the punctuation, not the word; the last word is never kept.
    #expect(update.confirmed.map(\.text) == ["Hello", "to"])
    #expect(update.tentative == ["every", "one."])

    stream.append(tone(0.6))
    next = stream.nextPass()
    pass = try #require(next)
    update = stream.apply(words("Hello to everyone here."), to: pass)
    // The engine changed its mind: nothing more is kept, and nothing kept is said twice.
    #expect(update.confirmed.isEmpty)
    #expect(update.tentative == ["everyone", "here."])
  }

  @Test func aWordIsNotSaidTwiceWhenTheEngineMovesIt() throws {
    var stream = LiveStream()
    stream.append(tone(2))
    var next = stream.nextPass()
    var pass = try #require(next)
    _ = stream.apply(words("you do not know what"), to: pass)
    stream.append(tone(0.4))
    next = stream.nextPass()
    pass = try #require(next)
    var update = stream.apply(words("you do not know what you"), to: pass)
    #expect(update.confirmed.map(\.text) == ["you", "do", "not", "know", "what"])
    stream.append(tone(0.4))
    next = stream.nextPass()
    pass = try #require(next)
    // This reading puts every word a little later: "what" now sits after the end of the
    // words kept on the clock, and is still not new.
    update = stream.apply(words("you do not know what you like most", from: 0.3), to: pass)
    #expect(update.confirmed.map(\.text) == ["you"])
    #expect(update.tentative == ["like", "most"])
    // And this one a little earlier: "like" is not skipped.
    stream.append(tone(0.4))
    next = stream.nextPass()
    pass = try #require(next)
    update = stream.apply(words("know what you like most of all now", from: 0.9), to: pass)
    #expect(update.confirmed.map(\.text) == ["like", "most"])
  }

  @Test func aPauseKeepsEverything() throws {
    var stream = LiveStream()
    stream.append(tone(1))
    var next = stream.nextPass()
    var pass = try #require(next)
    _ = stream.apply(words("Any questions"), to: pass)
    stream.append(silence(0.5))
    next = stream.nextPass()
    pass = try #require(next)
    #expect(pass.isFinal)
    // The sound read stops after the last word, with a little silence.
    #expect(pass.samples.count == Int(1.2 * 16_000))
    let update = stream.apply(words("Any questions?"), to: pass)
    #expect(update.confirmed.map(\.text) == ["Any", "questions?"])
    #expect(update.paused)
    // The silence that goes on asks for nothing more.
    stream.append(silence(2))
    #expect(stream.nextPass() == nil)

    // What follows is on the clock of the whole stream.
    stream.append(tone(0.6))
    next = stream.nextPass()
    pass = try #require(next)
    #expect(abs(Double(pass.startSample) / 16_000 - 3.3) < 0.1)
  }

  @Test func stoppingReadsTheWordsStillInDoubt() throws {
    var stream = LiveStream()
    #expect(stream.finish() == nil)
    stream.append(tone(1))
    var next = stream.nextPass()
    var pass = try #require(next)
    #expect(stream.apply(words("Thank you"), to: pass).confirmed.isEmpty)
    stream.append(tone(0.2))
    // Stopped in the middle of the words: they are read once more, and kept.
    next = stream.finish()
    pass = try #require(next)
    #expect(pass.isFinal)
    let update = stream.apply(words("Thank you all."), to: pass)
    #expect(update.confirmed.map(\.text) == ["Thank", "you", "all."])
    #expect(stream.finish() == nil)
  }

  @Test func theSoundOfWordsKeptIsLetGo() throws {
    var stream = LiveStream()
    let text = "one two three four five six seven eight nine ten eleven twelve thirteen"
    var longest = 0
    var confirmed: [String] = []
    for step in 1...10 {
      stream.append(tone(0.5))
      var next = stream.nextPass()
      let pass = try #require(next)
      longest = max(longest, pass.samples.count)
      // The engine reads the words said so far, on the clock of the pass.
      let start = Double(pass.startSample) / 16_000
      let said = words(text).filter { $0.end <= Double(step) * 0.5 && $0.end > start }
      let update = stream.apply(
        said.map { Word(text: $0.text, start: $0.start - start, end: $0.end - start) }, to: pass)
      confirmed += update.confirmed.map(\.text)
    }
    #expect(longest <= Int(4.1 * 16_000))
    // Every word once, in order, save the last ones still in doubt.
    #expect(confirmed == Array(text.split(separator: " ").map(String.init).prefix(confirmed.count)))
    #expect(confirmed.count >= 9)
  }

  @Test func aSentenceThatGoesOnDoesNotStartAgainWithACapital() throws {
    var stream = LiveStream(configuration: .init(maxSeconds: 4))
    stream.append(tone(2.5))
    var next = stream.nextPass()
    var pass = try #require(next)
    _ = stream.apply(words("We look at the week the month"), to: pass)
    stream.append(tone(0.5))
    next = stream.nextPass()
    pass = try #require(next)
    // Too long and five words agreed: the first ones are let go.
    var update = stream.apply(words("We look at the week the month and"), to: pass)
    #expect(update.confirmed.map(\.text) == ["We", "look", "at", "the", "week", "the", "month"])
    stream.append(tone(0.5))
    next = stream.nextPass()
    pass = try #require(next)
    #expect(pass.startSample > 0)
    let start = Double(pass.startSample) / 16_000
    let rest = words("We look at the week the month and the year").filter { $0.start >= start }
    var read = rest.map { Word(text: $0.text, start: $0.start - start, end: $0.end - start) }
    read[0].text = read[0].text.capitalized
    update = stream.apply(read, to: pass)
    #expect(!update.confirmed.contains { $0.text.first?.isUppercase == true })
    #expect(update.tentative.allSatisfy { $0.first?.isUppercase == false })
  }

  @Test func noiseThatReadsAsNothingDoesNotPileUp() throws {
    var stream = LiveStream(configuration: .init(maxSeconds: 4))
    var longest = 0
    for _ in 1...30 {
      stream.append(tone(0.5))
      var next = stream.nextPass()
      let pass = try #require(next)
      longest = max(longest, pass.samples.count)
      #expect(stream.apply([], to: pass).confirmed.isEmpty)
    }
    #expect(longest <= Int(4 * 16_000))
  }

  @Test func linesEndWithTheSentenceThePauseOrAComma() {
    func update(_ text: String, paused: Bool = false, guess: [String] = []) -> LiveUpdate {
      LiveUpdate(confirmed: words(text), tentative: guess, paused: paused)
    }
    var sentences = LiveSentences()
    #expect(sentences.add(update("Good morning. Today we")) == ["Good morning."])
    #expect(sentences.open == "Today we")
    #expect(sentences.add(update("start", paused: true)) == ["Today we start"])
    #expect(sentences.open.isEmpty)

    // A comma is not an end, until the line is long enough to be read on its own.
    let long =
      "first we will look at the dashboard which gives you a summary of your sales and costs for"
    #expect(sentences.add(update("So, " + long)).isEmpty)
    #expect(sentences.add(update("the week, the month")) == ["So, " + long + " the week,"])
    #expect(sentences.open == "the month")

    #expect(LiveSentences.guess(update("", guess: ["and", "the", "year."])) == "and the year")
    #expect(LiveSentences.guess(update("", guess: ["well..."])) == "well...")
  }
}
