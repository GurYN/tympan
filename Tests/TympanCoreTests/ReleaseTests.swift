import Foundation
import Testing

@testable import TympanCore

@Suite struct ReleaseTests {
  @Test func readsTheVersionOfTheWebsiteFile() {
    let file = #"{"version": "0.6.0", "build": "20270101.1200", "size": 3933981, "url": null}"#
    #expect(Release.parse(Data(file.utf8)) == Release(version: "0.6.0"))
  }

  @Test func readsWhereTheNotesAre() {
    let notes = "https://github.com/GurYN/tympan/releases/tag/v0.8.0"
    let file = #"{"version": "0.8.0", "notes": "\#(notes)"}"#
    #expect(Release.parse(Data(file.utf8)) == Release(version: "0.8.0", notes: URL(string: notes)))
    #expect(Release.parse(Data(#"{"version": "0.8.0", "notes": null}"#.utf8))?.notes == nil)
  }

  @Test(arguments: [
    "http://github.com/GurYN/tympan/releases", "https://example.com/notes",
    "https://github.com.example.com/x", "https://user@github.com/x", "https://github.com:8443/x",
    "file:///etc/passwd", "javascript:alert(1)", "", "not an address",
  ])
  func onlyOpensNotesOnASiteOfTympan(address: String) {
    #expect(Release.notes(address) == nil)
    // The version is still read: only the address is left out.
    let file = #"{"version": "0.8.0", "notes": "\#(address)"}"#
    #expect(Release.parse(Data(file.utf8)) == Release(version: "0.8.0"))
  }

  @Test(arguments: [
    "", "not json", "{}", #"{"version": "soon"}"#, #"{"version": "1..2"}"#, #"{"version": 2}"#,
  ])
  func refusesWhatIsNotAVersion(file: String) {
    #expect(Release.parse(Data(file.utf8)) == nil)
  }

  @Test func comparesNumbersNotText() {
    #expect(Release(version: "0.10.0").isNewer(than: "0.9.2"))
    #expect(Release(version: "1.0").isNewer(than: "0.9.9"))
    #expect(Release(version: "0.5.1").isNewer(than: "0.5"))
  }

  @Test func theSameOrAnOlderVersionIsNotNewer() {
    #expect(!Release(version: "0.5.0").isNewer(than: "0.5.0"))
    #expect(!Release(version: "0.5").isNewer(than: "0.5.0"))
    #expect(!Release(version: "0.4.9").isNewer(than: "0.5.0"))
    #expect(!Release(version: "0.6.0").isNewer(than: "?"))
  }
}
