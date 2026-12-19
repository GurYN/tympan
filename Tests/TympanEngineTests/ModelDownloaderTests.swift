import CryptoKit
import Foundation
import Testing

@testable import TympanEngine

@Suite struct ModelDownloaderTests {
  /// A local folder standing in for the model repository, served through `file:` addresses.
  private struct Repository {
    let root: URL
    let descriptor: ModelDescriptor

    var destination: URL { root.appendingPathComponent("installed") }
    var source: URL { root.appendingPathComponent("remote") }

    init(tamper: Bool = false) throws {
      root = FileManager.default.temporaryDirectory
        .appendingPathComponent("tympan-model-\(UUID().uuidString)")
      let contents = [
        ("weights/weight.bin", Data(repeating: 7, count: 300_000)),
        ("decoder.bin", Data("decoder".utf8)),
        ("manifest.json", Data(#"{"name":"test"}"#.utf8)),
      ]
      var files: [ModelFile] = []
      for (path, data) in contents {
        let url = root.appendingPathComponent("remote").appendingPathComponent(path)
        try FileManager.default.createDirectory(
          at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (tamper && path == "decoder.bin" ? Data("corrupted".utf8) : data).write(to: url)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        files.append(ModelFile(path: path, sha256: digest, size: Int64(data.count)))
      }
      descriptor = ModelDescriptor(
        name: "Test", repository: "test/test", revision: "main", files: files)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: root) }
  }

  @Test func downloadsAndVerifiesEveryFile() async throws {
    let repository = try Repository()
    defer { repository.cleanUp() }
    let downloader = ModelDownloader(
      descriptor: repository.descriptor, baseURL: repository.source)
    let progress = Fractions()

    #expect(!downloader.isComplete(at: repository.destination))
    try await downloader.download(to: repository.destination) { progress.record($0) }

    #expect(downloader.isComplete(at: repository.destination))
    #expect(PhononEngine.isModelPresent(at: repository.destination))
    #expect(progress.values.first == 0)
    #expect(progress.values.last == 1)
    #expect(progress.values.allSatisfy { $0 >= 0 && $0 <= 1 })
  }

  @Test func rejectsFileWithWrongChecksum() async throws {
    let repository = try Repository(tamper: true)
    defer { repository.cleanUp() }
    let downloader = ModelDownloader(
      descriptor: repository.descriptor, baseURL: repository.source)

    await #expect(throws: ModelDownloadError.checksumMismatch(path: "decoder.bin")) {
      try await downloader.download(to: repository.destination)
    }
    // The bad file is not installed, and neither is the manifest that marks completion.
    let installed = repository.destination
    #expect(
      !FileManager.default.fileExists(atPath: installed.appendingPathComponent("decoder.bin").path))
    #expect(!PhononEngine.isModelPresent(at: installed))
  }

  @Test func keepsValidFilesAndReplacesDamagedOnes() async throws {
    let repository = try Repository()
    defer { repository.cleanUp() }
    let downloader = ModelDownloader(
      descriptor: repository.descriptor, baseURL: repository.source)
    try await downloader.download(to: repository.destination)

    let decoder = repository.destination.appendingPathComponent("decoder.bin")
    try Data("damaged".utf8).write(to: decoder)
    #expect(!downloader.isComplete(at: repository.destination))

    try await downloader.download(to: repository.destination)
    #expect(try Data(contentsOf: decoder) == Data("decoder".utf8))
  }

  @Test func reportsMissingRemoteFile() async throws {
    let repository = try Repository()
    defer { repository.cleanUp() }
    try FileManager.default.removeItem(at: repository.source.appendingPathComponent("decoder.bin"))
    let downloader = ModelDownloader(
      descriptor: repository.descriptor, baseURL: repository.source)

    await #expect(throws: ModelDownloadError.self) {
      try await downloader.download(to: repository.destination)
    }
  }

  @Test func phonon25DescriptorIsPinned() {
    let descriptor = ModelDescriptor.phonon25
    #expect(descriptor.files.last?.path == "manifest.json")
    #expect(descriptor.files.allSatisfy { $0.sha256.count == 64 })
    #expect(descriptor.totalSize > 340_000_000)
    #expect(descriptor.baseURL?.absoluteString.contains(descriptor.revision) == true)
  }

  /// The model already on this Mac must match the pinned checksums.
  @Test(.enabled(if: EngineTestModel.directory != nil))
  func installedModelMatchesPinnedChecksums() throws {
    let directory = try #require(EngineTestModel.directory)
    #expect(ModelDownloader().isComplete(at: directory))
  }

  @Test func everyOfferedModelIsPinnedAndCheckable() {
    for choice in ModelChoice.allCases {
      let descriptor = choice.descriptor
      #expect(descriptor.revision.count == 40)
      #expect(descriptor.files.last?.path == "manifest.json")
      #expect(descriptor.files.allSatisfy { $0.sha256.count == 64 && $0.size > 0 })
      #expect(descriptor.directory.lastPathComponent == descriptor.name)
      #expect(descriptor.baseURL?.absoluteString.contains(descriptor.revision) == true)
    }
    #expect(Set(ModelChoice.allCases.map(\.descriptor.name)).count == ModelChoice.allCases.count)
  }

  @Test func parsesWindowLengthFromProgressPhase() {
    #expect(PhononEngine.windowSeconds(in: "loading enc_15s") == 15)
    #expect(PhononEngine.windowSeconds(in: "loaded enc_5s") == 5)
    #expect(PhononEngine.windowSeconds(in: "compiling") == nil)
  }

  @Test func chunkLengthFollowsTheLargestReadyWindow() {
    #expect(PhononEngine.chunkLimit(window: 15, leadingPad: 0.25) == 14.5)
    #expect(PhononEngine.chunkLimit(window: 5, leadingPad: 0.25) == 4.5)
    // Never beyond 30 s, even with the 35 s window.
    #expect(PhononEngine.chunkLimit(window: 35, leadingPad: 0.25) == 30)
  }
}

final class Fractions: @unchecked Sendable {
  private let lock = NSLock()
  private var recorded: [Double] = []

  var values: [Double] { lock.withLock { recorded } }
  func record(_ value: Double) { lock.withLock { recorded.append(value) } }
}
