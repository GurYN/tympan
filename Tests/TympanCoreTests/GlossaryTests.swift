import Foundation
import Testing

@testable import TympanCore

@Suite struct GlossaryTests {
  private let glossary = Glossary([
    GlossaryEntry(term: "Kubernetes", heard: ["cube and at ease", "Cubernetes"]),
    GlossaryEntry(term: "PRD"),
    GlossaryEntry(term: "API"),
    GlossaryEntry(term: "Tympan", heard: ["Timpan", "tin pan"]),
    GlossaryEntry(term: "GPT-4", heard: ["GPT 4", "j'ai pitié 4"]),
  ])

  @Test(arguments: [
    ("we deploy on cube and at ease today", "we deploy on Kubernetes today"),
    ("Cubernetes, then.", "Kubernetes, then."),
    ("kubernetes is fine", "Kubernetes is fine"),
    ("the prd is ready", "the PRD is ready"),
    ("the P.R.D. is ready", "the PRD. is ready"),
    ("the P R D is ready", "the PRD is ready"),
    ("(Timpan)", "(Tympan)"),
    ("a tin pan!", "a Tympan!"),
    ("ask gpt 4 about it", "ask GPT-4 about it"),
    ("avec j'ai pitié 4.", "avec GPT-4."),
  ])
  func writesTheTermForWhatWasHeard(heard: String, written: String) {
    #expect(glossary.apply(to: heard) == written)
  }

  @Test(arguments: [
    ("on appelle l'api du serveur", "on appelle l'API du serveur"),
    ("le format d’api", "le format d’API"),
    ("Timpan's window", "Tympan's window"),
    ("qu'api", "qu'API"),
  ])
  func keepsTheElisionAndThePossessive(heard: String, written: String) {
    #expect(glossary.apply(to: heard) == written)
  }

  @Test(arguments: [
    "the prdx is ready", "a tin, pan", "cube and at", "rapid apis", "nothing to change here",
    "",
  ])
  func leavesTheRestAlone(text: String) {
    #expect(glossary.apply(to: text) == text)
  }

  @Test func severalWordsBecomeOneWordWithTheirWholeTime() {
    let words = [
      Word(text: "on", start: 0, end: 0.2, speaker: 1),
      Word(text: "cube", start: 0.3, end: 0.5, speaker: 1),
      Word(text: "and", start: 0.5, end: 0.6, speaker: 1),
      Word(text: "at", start: 0.6, end: 0.7, speaker: 1),
      Word(text: "ease.", start: 0.7, end: 1.1, speaker: 1),
    ]
    #expect(
      glossary.apply(to: words) == [
        Word(text: "on", start: 0, end: 0.2, speaker: 1),
        Word(text: "Kubernetes.", start: 0.3, end: 1.1, speaker: 1),
      ])
  }

  @Test func theTextOfATranscriptFollowsItsWords() {
    let transcript = Transcript(
      text: "the prd",
      words: [Word(text: "the", start: 0, end: 0.1), Word(text: "prd", start: 0.2, end: 0.5)])
    let written = glossary.apply(to: transcript)
    #expect(written.text == "the PRD")
    #expect(written.words.map(\.text) == ["the", "PRD"])
  }

  @Test func aTranscriptWithNothingToChangeIsReturnedAsItIs() {
    let transcript = Transcript(
      text: "Hello  there",
      words: [Word(text: "Hello", start: 0, end: 0.1), Word(text: "there", start: 0.2, end: 0.5)])
    #expect(glossary.apply(to: transcript) == transcript)
  }

  @Test func theLongestFormWins() {
    let glossary = Glossary([
      GlossaryEntry(term: "Claude", heard: ["cloud"]),
      GlossaryEntry(term: "Claude Code", heard: ["cloud code"]),
    ])
    #expect(glossary.apply(to: "open cloud code now") == "open Claude Code now")
    #expect(glossary.apply(to: "ask cloud") == "ask Claude")
  }

  @Test(arguments: [
    (["cube", "and", "at", "ease."], "cube and at ease"),
    (["l'apy,"], "apy"),
    (["d’apy"], "apy"),
    (["(Timpan's"], "Timpan"),
    (["j'ai", "pitié", "4."], "j'ai pitié 4"),
    (["it's"], "it's"),
  ])
  func theFormOfPickedWordsLeavesOutWhatStaysAroundTheTerm(words: [String], form: String) {
    #expect(Glossary.form(of: words) == form)
  }

  @Test(arguments: [["cube,", "and", "at", "ease"], ["a", "(b"], ["—"], []])
  func wordsApartByPunctuationAreNotOneForm(words: [String]) {
    #expect(Glossary.form(of: words) == nil)
  }

  @Test func aPickedFormIsFoundAgainInTheTranscript() {
    var entries: [GlossaryEntry] = []
    entries.add(term: "GPT-4", heardAs: Glossary.form(of: ["j'ai", "pitié", "4."]) ?? "")
    #expect(Glossary(entries).apply(to: "avec j'ai pitié 4.") == "avec GPT-4.")
  }

  @Test(arguments: [
    ("IT", "it works and it's fine, tell us"),
    ("AI", "j'ai dit que j'ai faim"),
    ("US", "tell us about it"),
    ("C++", "plan C is vitamin c"),
    ("EST", "c'est bien, it's fine"),
  ])
  func aVeryShortTermLeavesEverydayWordsAlone(term: String, text: String) {
    #expect(Glossary([GlossaryEntry(term: term)]).apply(to: text) == text)
  }

  @Test func aVeryShortTermIsStillWrittenLetterByLetterOrAsListed() {
    let glossary = Glossary([
      GlossaryEntry(term: "IT"), GlossaryEntry(term: "C++", heard: ["c plus plus"]),
    ])
    #expect(glossary.apply(to: "the I T team writes c plus plus") == "the IT team writes C++")
  }

  @Test func aTermIsNotMadeOfTheWordsOfTwoSpeakers() {
    let words = [
      Word(text: "cube", start: 0, end: 1, speaker: 1),
      Word(text: "and", start: 1, end: 2, speaker: 2),
      Word(text: "at", start: 2, end: 3, speaker: 2),
      Word(text: "ease", start: 3, end: 4, speaker: 2),
    ]
    #expect(glossary.apply(to: words) == words)
  }

  @Test func addingATermMergesWithTheOneAlreadyListed() {
    var entries: [GlossaryEntry] = []
    entries.add(term: " Kubernetes ", heardAs: "cube and at ease")
    entries.add(term: "PRD", heardAs: "prd")
    entries.add(term: "Kubernetes", heardAs: "Cube and at EASE")
    entries.add(term: "Kubernetes", heardAs: "kubernetes")
    entries.add(term: "kubernetes", heardAs: "Cubernetes")
    entries.add(term: "", heardAs: "nothing")
    #expect(entries.map(\.term) == ["kubernetes", "PRD"])
    #expect(entries[0].heard == ["Cube and at EASE", "Cubernetes"])
    #expect(entries[1].heard.isEmpty)
  }

  @Test func theLatestTermTakesAFormFromTheOneThatHadIt() {
    var entries = [GlossaryEntry(term: "Kubernets", heard: ["cube and at ease", "cubernets"])]
    entries.add(term: "Kubernetes", heardAs: "cube and at ease")
    #expect(entries.map(\.term) == ["Kubernetes", "Kubernets"])
    #expect(entries[1].heard == ["cubernets"])
    #expect(Glossary(entries).apply(to: "on cube and at ease") == "on Kubernetes")
  }

  @Test func addingKeepsWhatAVeryShortTermWasHeardAsAndDropsCommas() {
    var entries: [GlossaryEntry] = []
    entries.add(term: "IT", heardAs: "it")
    entries.add(term: "Pi", heardAs: "3,14")
    #expect(entries.map(\.heard) == [["314"], ["it"]])
    #expect(Glossary(entries).apply(to: "it is 3,14") == "IT is Pi")
  }

  @Test func emptyEntriesAreIgnored() {
    let glossary = Glossary([
      GlossaryEntry(term: "  "), GlossaryEntry(term: "Xcode", heard: ["", " , "]),
    ])
    #expect(glossary.apply(to: "a xcode b") == "a Xcode b")
    #expect(Glossary([GlossaryEntry(term: "")]).isEmpty)
  }
}
