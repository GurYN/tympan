import Foundation

/// What a translation has to do, worked out before anything is asked of the translator.
public enum TranslationPlan {
  /// The sentences to translate from one language; `code` is nil when nothing tells which.
  public struct Group: Sendable, Equatable {
    public var code: String?
    public var sentences: [String]
  }

  public struct Plan: Sendable, Equatable {
    /// Said in the language asked for: these stay as they are.
    public var already: [String]
    /// The others, by the language they are in, in the order they first come.
    public var groups: [Group]
  }

  /// Sorts the sentences that `kept` has no translation for. `codes` gives the language of
  /// each sentence, as `smoothed` leaves them; a sentence said twice is translated once.
  public static func plan(
    sentences: [String], kept: [String: String], codes: [String?], target: String
  ) -> Plan {
    var plan = Plan(already: [], groups: [])
    var seen: Set<String> = []
    for (index, sentence) in sentences.enumerated()
    where kept[sentence] == nil && seen.insert(sentence).inserted {
      let code = codes.indices.contains(index) ? codes[index] : nil
      if code == target {
        plan.already.append(sentence)
      } else if let group = plan.groups.firstIndex(where: { $0.code == code }) {
        plan.groups[group].sentences.append(sentence)
      } else {
        plan.groups.append(Group(code: code, sentences: [sentence]))
      }
    }
    return plan
  }

  /// A sentence too short to tell its language is taken to be in the language of the one
  /// before it; the first ones, in the language of the first that tells.
  public static func smoothed(_ guesses: [String?]) -> [String?] {
    var codes = guesses
    var last = guesses.compactMap { $0 }.first
    for index in codes.indices {
      if let code = codes[index] { last = code } else { codes[index] = last }
    }
    return codes
  }

  /// Where the terms stand in a sentence, as whole words and whatever their case: "PR" is
  /// not found inside "prepare".
  public static func ranges(of terms: [String], in sentence: String) -> [Range<String.Index>] {
    var ranges: [Range<String.Index>] = []
    for term in terms where !term.isEmpty {
      var from = sentence.startIndex
      while let found = sentence.range(
        of: term, options: [.caseInsensitive, .diacriticInsensitive],
        range: from..<sentence.endIndex)
      {
        from = found.upperBound
        let before =
          found.lowerBound > sentence.startIndex
          ? sentence[sentence.index(before: found.lowerBound)] : " "
        let after = found.upperBound < sentence.endIndex ? sentence[found.upperBound] : " "
        if !before.isLetter, !before.isNumber, !after.isLetter, !after.isNumber {
          ranges.append(found)
        }
      }
    }
    return ranges
  }
}
