import Foundation

/// Where a text says what the history was searched for.
public enum SearchHighlight {
  /// The places where a word of the text begins with a word of the query, whatever the case
  /// and the accents: what the search of the history takes for a match.
  public static func ranges(of query: String, in text: String) -> [Range<String.Index>] {
    var ranges: [Range<String.Index>] = []
    for word in Set(query.split { !($0.isLetter || $0.isNumber) }) {
      var from = text.startIndex
      while let found = text.range(
        of: word, options: [.caseInsensitive, .diacriticInsensitive],
        range: from..<text.endIndex)
      {
        from = found.upperBound
        let before =
          found.lowerBound > text.startIndex ? text[text.index(before: found.lowerBound)] : " "
        if !before.isLetter, !before.isNumber { ranges.append(found) }
      }
    }
    return ranges.sorted { $0.lowerBound < $1.lowerBound }
  }
}
