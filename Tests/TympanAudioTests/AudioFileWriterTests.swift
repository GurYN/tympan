import Foundation
import Testing

@testable import TympanAudio

@Suite struct AudioFileWriterTests {
  @Test func writesAnM4AThatReadsBackWithTheSameLength() async throws {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("tympan-writer-\(UUID().uuidString).m4a")
    defer { try? FileManager.default.removeItem(at: url) }
    // Three seconds of a 220 Hz tone.
    let samples = (0..<48_000).map { Float(sin(2 * Double.pi * 220 * Double($0) / 16_000)) * 0.3 }

    try AudioFileWriter.writeM4A(samples, to: url)

    let reader = try await AudioFileReader.open(url)
    #expect(abs(reader.duration - 3) < 0.2)
    let size = try #require(
      try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
    #expect(size < 40_000)
  }
}
