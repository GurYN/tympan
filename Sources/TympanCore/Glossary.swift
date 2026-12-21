import Foundation

/// A term the user wants written their way: a name, an acronym, a word of the trade.
public struct GlossaryEntry: Codable, Sendable, Equatable, Identifiable {
  public var id: UUID
  /// The term as it must be written, such as "Kubernetes" or "PRD".
  public var term: String
  /// What the engine writes instead when it hears the term, such as "cube and at ease".
  public var heard: [String]

  public init(id: UUID = UUID(), term: String, heard: [String] = []) {
    self.id = id
    self.term = term
    self.heard = heard
  }
}

/// Writes the terms of the user their way in a transcript.
///
/// The engine takes no hint about the words to expect, so the glossary works on what it wrote:
/// the term itself in another case ("prd", "P.R.D."), an acronym spelled out ("P R D"), and each
/// form listed as heard, are replaced by the term. Words are compared without case, accents or
/// punctuation, and whole: "prd" inside "prdx" is left alone. A French article ("l'API") and
/// an English possessive ("Tympan's") stay around the term.
///
/// A term of one or two letters, such as "IT", "AI" or "US", is too close to everyday words
/// ("it", "j'ai", "us") to be written whatever its case: it is only recognised letter by
/// letter, or through the forms listed as heard.
public struct Glossary: Sendable, Equatable {
  /// The term for each form, a form being its words once normalized, joined by a space.
  private let terms: [String: String]
  /// The number of words of the longest form.
  private let longest: Int

  public init(_ entries: [GlossaryEntry]) {
    var terms: [String: String] = [:]
    var longest = 0
    for entry in entries {
      let term = entry.term.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !term.isEmpty else { continue }
      // "it" must not become "IT": a very short term is not looked for in another case.
      var forms = (Self.normalized(term).count > 2 ? [term] : []) + entry.heard
      // An acronym is often written letter by letter.
      if (2...6).contains(term.count), term.allSatisfy({ $0.isLetter && $0.isUppercase }) {
        forms.append(term.map(String.init).joined(separator: " "))
      }
      for form in forms {
        let words = form.split(whereSeparator: \.isWhitespace).map { Self.normalized($0) }
          .filter { !$0.isEmpty }
        guard !words.isEmpty else { continue }
        let key = words.joined(separator: " ")
        // The first entry that claims a form keeps it.
        if terms[key] == nil {
          terms[key] = term
          longest = max(longest, words.count)
        }
      }
    }
    self.terms = terms
    self.longest = longest
  }

  public var isEmpty: Bool { terms.isEmpty }

  /// The transcript with the terms of the glossary, its text made again from its words.
  public func apply(to transcript: Transcript) -> Transcript {
    guard !isEmpty, !transcript.words.isEmpty else { return transcript }
    let words = apply(to: transcript.words)
    guard words != transcript.words else { return transcript }
    let text =
      words.contains { $0.speaker != nil }
      ? SpeakerAttribution.text(of: words, names: transcript.speakerNames)
      : words.map(\.text).joined(separator: " ")
    return Transcript(text: text, words: words, speakerNames: transcript.speakerNames)
  }

  /// The words with the terms of the glossary. Several words heard for one term become one
  /// word, from the start of the first to the end of the last.
  public func apply(to words: [Word]) -> [Word] {
    guard !isEmpty else { return words }
    let pieces = words.map { Piece($0.text) }
    var result: [Word] = []
    var index = 0
    while index < words.count {
      var matched = false
      for count in stride(from: min(longest, words.count - index), through: 1, by: -1) {
        let range = index..<(index + count)
        // A term is said by one person: words of two speakers are not one term.
        guard words[range].allSatisfy({ $0.speaker == words[index].speaker }),
          let text = replacement(for: pieces[range])
        else { continue }
        let first = words[index]
        result.append(
          Word(
            text: text, start: first.start, end: words[range.upperBound - 1].end,
            speaker: first.speaker))
        index += count
        matched = true
        break
      }
      if !matched {
        result.append(words[index])
        index += 1
      }
    }
    return result
  }

  /// A plain text with the terms of the glossary; line breaks and spacing become single spaces.
  public func apply(to text: String) -> String {
    let words = text.split(whereSeparator: \.isWhitespace).map {
      Word(text: String($0), start: 0, end: 0)
    }
    return apply(to: words).map(\.text).joined(separator: " ")
  }

  /// What replaces these words if they are a form of a term, punctuation around them kept.
  private func replacement(for pieces: ArraySlice<Piece>) -> String? {
    guard let first = pieces.first, let last = pieces.last, Self.belongTogether(pieces)
    else { return nil }
    let middle = pieces.dropFirst().dropLast().map(\.key)
    guard !middle.contains("") else { return nil }

    // The article of the first word and the possessive of the last are tried as part of the
    // form first, then as something around it that stays.
    for keepsArticle in first.hasArticle ? [false, true] : [false] {
      for keepsPossessive in last.hasPossessive ? [false, true] : [false] {
        let keys: [String]
        if pieces.count == 1 {
          keys = [first.key(withElision: !keepsArticle, withPossessive: !keepsPossessive)]
        } else {
          keys =
            [first.key(withElision: !keepsArticle, withPossessive: true)] + middle
            + [last.key(withElision: true, withPossessive: !keepsPossessive)]
        }
        guard !keys.contains(""), let term = terms[keys.joined(separator: " ")] else { continue }
        return first.lead + (keepsArticle ? first.elision : "") + term
          + (keepsPossessive ? last.possessive : "") + last.trail
      }
    }
    return nil
  }

  /// Punctuation between words means they are not one form.
  static func belongTogether(_ pieces: ArraySlice<Piece>) -> Bool {
    pieces.dropLast().allSatisfy { $0.trail.isEmpty }
      && pieces.dropFirst().allSatisfy { $0.lead.isEmpty }
  }

  /// Lower case, no accent, letters and digits only: "P.R.D." and "prd" are the same word.
  static func normalized(_ word: some StringProtocol) -> String {
    String(
      word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
  }

  /// A word of the transcript taken apart: `("l'API's,"` is `(`, `l'`, `API`, `'s`, `,`.
  struct Piece {
    var lead = ""
    var elision = ""
    var stem = ""
    var possessive = ""
    var trail = ""
    /// The three parts of the word once normalized, kept to compare it many times.
    private var keys = (elision: "", stem: "", possessive: "")

    /// The whole word, normalized.
    var key: String { keys.elision + keys.stem + keys.possessive }

    func key(withElision: Bool, withPossessive: Bool) -> String {
      (withElision ? keys.elision : "") + keys.stem + (withPossessive ? keys.possessive : "")
    }

    /// True for "l'API", "d'API" and "qu'API": a small word in front of a noun, which stays
    /// in front of the term. "j'ai" or "c'est" are whole words of their own.
    var hasArticle: Bool { Self.articles.contains(keys.elision) }

    /// True for "Tympan's", not for "it's" or "that's", which are two words in one.
    var hasPossessive: Bool { !possessive.isEmpty && !Self.contractions.contains(keys.stem) }

    private static let elisions: Set<String> = [
      "l", "d", "j", "n", "s", "c", "m", "t", "qu", "jusqu", "lorsqu", "puisqu",
    ]
    private static let articles: Set<String> = ["l", "d", "qu", "jusqu", "lorsqu", "puisqu"]
    private static let contractions: Set<String> = [
      "it", "he", "she", "that", "what", "who", "there", "here", "where", "let", "how",
    ]
    private static let apostrophes: Set<Character> = ["'", "’"]

    init(_ text: String) {
      let characters = Array(text)
      let isCore: (Character) -> Bool = { $0.isLetter || $0.isNumber }
      guard let start = characters.firstIndex(where: isCore),
        let end = characters.lastIndex(where: isCore)
      else {
        lead = text
        return
      }
      lead = String(characters[..<start])
      trail = String(characters[(end + 1)...])
      var core = Array(characters[start...end])
      if let mark = core.firstIndex(where: { Self.apostrophes.contains($0) }),
        Self.elisions.contains(String(core[..<mark]).lowercased()), mark + 1 < core.count
      {
        elision = String(core[...mark])
        core = Array(core[(mark + 1)...])
      }
      if core.count > 2, Self.apostrophes.contains(core[core.count - 2]),
        core[core.count - 1] == "s" || core[core.count - 1] == "S"
      {
        possessive = String(core[(core.count - 2)...])
        core = Array(core[..<(core.count - 2)])
      }
      stem = String(core)
      keys = (
        Glossary.normalized(elision), Glossary.normalized(stem), Glossary.normalized(possessive)
      )
    }
  }
}

extension Glossary {
  /// What to list as heard for these words of a transcript: without the punctuation around
  /// them, the article of the first ("l'") or the possessive of the last ("'s"), which stay
  /// around the term when it is written. Nil when punctuation separates the words, which
  /// then cannot be one form.
  public static func form(of words: [String]) -> String? {
    let pieces = words.map { Piece($0) }
    guard belongTogether(pieces[...]) else { return nil }
    let form = pieces.enumerated().map { index, piece in
      (index == 0 && piece.hasArticle ? "" : piece.elision) + piece.stem
        + (index == pieces.count - 1 && piece.hasPossessive ? "" : piece.possessive)
    }.filter { !$0.isEmpty }.joined(separator: " ")
    return form.isEmpty ? nil : form
  }
}

extension [GlossaryEntry] {
  /// Adds a term and what was heard for it, on top of the list. A term already listed, in
  /// any case, takes the new spelling and gains the form. The form leaves any other term
  /// that had it: the last word on what a form means is the latest. A form that is the term
  /// itself adds nothing.
  public mutating func add(term: String, heardAs heard: String) {
    let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
    // The forms of a term are listed between commas: a form holds none.
    let heard = heard.replacingOccurrences(of: ",", with: "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !term.isEmpty else { return }
    let key: (String) -> String = { text in
      text.split(whereSeparator: \.isWhitespace).map { Glossary.normalized($0) }
        .filter { !$0.isEmpty }.joined(separator: " ")
    }
    let wanted = key(heard)
    if !wanted.isEmpty {
      for index in indices { self[index].heard.removeAll { key($0) == wanted } }
    }
    var entry: GlossaryEntry
    if let index = firstIndex(where: { key($0.term) == key(term) }) {
      entry = remove(at: index)
      entry.term = term
    } else {
      entry = GlossaryEntry(term: term)
    }
    // A very short term is not looked for in another case, so its own form is worth listing.
    if !wanted.isEmpty, wanted != key(term) || Glossary.normalized(term).count <= 2 {
      entry.heard.append(heard)
    }
    insert(entry, at: 0)
  }
}
