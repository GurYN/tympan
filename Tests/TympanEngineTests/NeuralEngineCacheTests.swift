import Foundation
import Testing

@testable import TympanEngine

@Suite struct NeuralEngineCacheTests {
  @Test func readsTheProcessOfATemporaryFolder() {
    #expect(
      NeuralEngineCache.interruptedProcess(in: "DB85.tmp.20066_531184570240.bundle") == 20066)
    #expect(NeuralEngineCache.interruptedProcess(in: "DB85.bundle") == nil)
    #expect(NeuralEngineCache.interruptedProcess(in: "model.milhash") == nil)
    #expect(NeuralEngineCache.interruptedProcess(in: "DB85.tmp.bundle") == nil)
  }

  @Test func removesOnlyTheFoldersOfProcessesThatAreGone() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent("tympan-\(UUID().uuidString)")
    defer { try? files.removeItem(at: root) }
    let key = root.appendingPathComponent("26B131/4A8E")
    let finished = key.appendingPathComponent("DB85.bundle")
    let gone = key.appendingPathComponent("DB85.tmp.111_5.bundle")
    let running = key.appendingPathComponent("DB85.tmp.222_5.bundle")
    let hash = root.appendingPathComponent("26B131/960F/model.milhash")
    for folder in [finished, gone, running, hash] {
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
      try Data("x".utf8).write(to: folder.appendingPathComponent("weights"))
    }

    let removed = NeuralEngineCache.removeInterrupted(in: root) { $0 == 222 }

    #expect(removed == 1)
    #expect(!files.fileExists(atPath: gone.path))
    #expect(files.fileExists(atPath: running.path))
    #expect(files.fileExists(atPath: finished.path))
    #expect(files.fileExists(atPath: hash.path))
  }

  @Test func aMissingCacheIsNotAnError() {
    let nowhere = FileManager.default.temporaryDirectory
      .appendingPathComponent("tympan-\(UUID().uuidString)")
    #expect(NeuralEngineCache.removeInterrupted(in: nowhere) == 0)
  }

  @Test func thisProcessIsRunning() {
    #expect(NeuralEngineCache.isRunning(getpid()))
  }
}
