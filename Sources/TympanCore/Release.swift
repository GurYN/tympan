import Foundation

/// What the website says about the current version of Tympan, in its `latest.json`.
public struct Release: Equatable, Sendable {
  public let version: String
  /// The page that says what is new in this version, when the file names one.
  public let notes: URL?

  public init(version: String, notes: URL? = nil) {
    self.version = version
    self.notes = notes
  }

  /// Where a page of notes may be: an address read from the network is only opened there.
  static let notesHosts: Set<String> = ["github.com", "tympan.vincidev.com"]

  /// Reads `latest.json`; nil when it is not one, or names no plausible version.
  public static func parse(_ data: Data) -> Release? {
    struct File: Decodable {
      let version: String
      let notes: String?
    }
    guard let file = try? JSONDecoder().decode(File.self, from: data),
      !numbers(of: file.version).isEmpty, file.version.count <= 32
    else { return nil }
    return Release(version: file.version, notes: file.notes.flatMap(notes))
  }

  /// A secure address on a site of Tympan's, or nothing.
  static func notes(_ address: String) -> URL? {
    guard address.count <= 256, let url = URL(string: address), url.scheme == "https",
      let host = url.host(), notesHosts.contains(host), url.user == nil, url.port == nil
    else { return nil }
    return url
  }

  /// True when this release is more recent than `installed`: "0.10.0" is newer than "0.9.2".
  public func isNewer(than installed: String) -> Bool {
    let mine = Self.numbers(of: version)
    let theirs = Self.numbers(of: installed)
    guard !mine.isEmpty, !theirs.isEmpty else { return false }
    for index in 0..<max(mine.count, theirs.count) {
      let left = index < mine.count ? mine[index] : 0
      let right = index < theirs.count ? theirs[index] : 0
      if left != right { return left > right }
    }
    return false
  }

  /// "1.2.3" as [1, 2, 3]; empty when a part is not a number.
  static func numbers(of version: String) -> [Int] {
    let parts = version.split(separator: ".", omittingEmptySubsequences: false)
    let numbers = parts.compactMap { Int($0) }
    return numbers.count == parts.count && numbers.allSatisfy { $0 >= 0 } ? numbers : []
  }
}
