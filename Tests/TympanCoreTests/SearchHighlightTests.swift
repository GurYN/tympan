import Testing

@testable import TympanCore

@Suite struct SearchHighlightTests {
  private func found(_ query: String, in text: String) -> [String] {
    SearchHighlight.ranges(of: query, in: text).map { String(text[$0]) }
  }

  @Test func wordsAreFoundByTheirBeginningWhateverCaseAndAccents() {
    #expect(found("journee", in: "Bonne Journée, et bonnes journées.") == ["Journée", "journée"])
    #expect(found("day good", in: "Good day, today.") == ["Good", "day"])
    #expect(found("plan", in: "The plan, planning; airplane.") == ["plan", "plan"])
    #expect(found("l'été", in: "L'été, l'ete") == ["L", "été", "l", "ete"])
  }

  @Test func nothingSearchedFindsNothing() {
    #expect(found("", in: "Good day.").isEmpty)
    #expect(found(" ?! ", in: "Good day.").isEmpty)
    #expect(found("day", in: "").isEmpty)
    #expect(found("day day", in: "A day.") == ["day"])
  }
}
