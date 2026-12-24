import Foundation
import Testing

@testable import TympanCore

@Suite struct TranslationPlanTests {
  @Test func sentencesAreSortedByLanguageAndTranslatedOnce() {
    let plan = TranslationPlan.plan(
      sentences: ["Bonjour.", "Hello.", "Merci.", "Hello.", "Kept.", "Hola.", "???"],
      kept: ["Kept.": "Gardé."], codes: ["fr", "en", "fr", "en", "en", "es", nil], target: "en")
    #expect(plan.already == ["Hello."])
    #expect(
      plan.groups == [
        .init(code: "fr", sentences: ["Bonjour.", "Merci."]),
        .init(code: "es", sentences: ["Hola."]),
        .init(code: nil, sentences: ["???"]),
      ])
    #expect(
      TranslationPlan.plan(sentences: ["A."], kept: ["A.": "B."], codes: ["en"], target: "fr")
        == .init(already: [], groups: []))
  }

  @Test func aShortSentenceTakesTheLanguageBeforeIt() {
    #expect(
      TranslationPlan.smoothed([nil, "fr", nil, nil, "en", nil])
        == ["fr", "fr", "fr", "fr", "en", "en"])
    #expect(TranslationPlan.smoothed([nil, nil]) == [nil, nil])
    #expect(TranslationPlan.smoothed([]).isEmpty)
  }

  @Test func termsAreFoundAsWholeWordsInAnyCase() {
    let sentence = "We prepare the PR for Blue Harbor, then blue harbor's PR."
    let found = TranslationPlan.ranges(of: ["PR", "Blue Harbor", ""], in: sentence)
      .map { String(sentence[$0]) }
    #expect(found == ["PR", "PR", "Blue Harbor", "blue harbor"])
    #expect(TranslationPlan.ranges(of: ["Core ML"], in: "core mlx").isEmpty)
  }

  @Test func aSentenceEndsBehindAClosingQuote() {
    let segments = [
      Segment(text: "He said \"no.\"", start: 0, end: 1),
      Segment(text: "« Très bien. »", start: 1, end: 2),
      Segment(text: "and then", start: 2, end: 3),
    ]
    #expect(Sentences.sentences(of: segments).map(\.segments) == [0..<1, 1..<2, 2..<3])
  }
}
