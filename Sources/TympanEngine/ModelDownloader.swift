import CryptoKit
import Foundation

/// One file of a model, with the checksum it must have once downloaded.
public struct ModelFile: Sendable, Equatable {
  public let path: String
  public let sha256: String
  public let size: Int64

  public init(path: String, sha256: String, size: Int64) {
    self.path = path
    self.sha256 = sha256
    self.size = size
  }
}

/// A model as published on Hugging Face, pinned to one revision.
public struct ModelDescriptor: Sendable, Equatable {
  public let name: String
  public let repository: String
  public let revision: String
  /// In download order: the manifest comes last, so its presence means the model is complete.
  public let files: [ModelFile]

  public init(name: String, repository: String, revision: String, files: [ModelFile]) {
    self.name = name
    self.repository = repository
    self.revision = revision
    self.files = files
  }

  public var totalSize: Int64 { files.reduce(0) { $0 + $1.size } }

  public var baseURL: URL? {
    URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/")
  }

  /// Phonon-2.5 Core ML, with the checksums of the repository's `SHA256SUMS` at this revision.
  public static let phonon25 = ModelDescriptor(
    name: ModelLocation.defaultModelName,
    repository: "FermionResearch/Phonon-2.5-CoreML",
    revision: "58106bf5b5cf1ce953675fba048b59c8c86a19ce",
    files: [
      ModelFile(
        path: "Phonon-2.5.mlpackage/Data/com.apple.CoreML/weights/weight.bin",
        sha256: "aa651cbc1a60abf2b14820d1d45dc4282ed71a6a542da24ac143d5a2cc7ac07f",
        size: 330_118_656),
      ModelFile(
        path: "Phonon-2.5.mlpackage/Data/com.apple.CoreML/model.mlmodel",
        sha256: "96f303742669ad4dfe644a667914b285e4ba034200545aa9d38ee626d268f989",
        size: 2_500_522),
      ModelFile(
        path: "Phonon-2.5.mlpackage/Manifest.json",
        sha256: "49016d3d06aa3c4aa1d9b9bf1af20d1d90aa1f6f12182c3cd24be37735a73c24",
        size: 617),
      ModelFile(
        path: "decoder.bin",
        sha256: "2b640691ec5cd9ad46c9e1a3ba461d1ce6b3063f1b173ea7cc9168966f0079ed",
        size: 13_301_279),
      ModelFile(
        path: "NOTICE",
        sha256: "e9575e519e5e428d78fa92991d8818d42e6df31cda26ff5659c35de00e4d90be",
        size: 1908),
      ModelFile(
        path: "LICENSE-WEIGHTS-CC-BY-4.0.txt",
        sha256: "9ba9550ad48438d0836ddab3da480b3b69ffa0aac7b7878b5a0039e7ab429411",
        size: 18_657),
      ModelFile(
        path: "manifest.json",
        sha256: "8e24540efbf7ac8912e35c1689d838ec2e03d44e741a7e89c7ffc8a6ad2d065d",
        size: 577),
    ])

  /// Phonon-2.5 English Core ML, with the checksums of its `SHA256SUMS` at this revision.
  public static let phonon25English = ModelDescriptor(
    name: "Phonon-2.5-English-CoreML",
    repository: "FermionResearch/Phonon-2.5-English-CoreML",
    revision: "68a18492c2a59b7cb33d3ca5dc06d8be453579e4",
    files: [
      ModelFile(
        path: "Phonon-2.5-English.mlpackage/Data/com.apple.CoreML/weights/weight.bin",
        sha256: "597947905f317ee9bfed5efb84b60880217584046d5cb193a910c9959fe6e1bb",
        size: 329_432_768),
      ModelFile(
        path: "Phonon-2.5-English.mlpackage/Data/com.apple.CoreML/model.mlmodel",
        sha256: "eb87c6f4138da6857d16e15d6f527e78226ac90804ec83e8cbd7feca33e3d0ea",
        size: 2_500_482),
      ModelFile(
        path: "Phonon-2.5-English.mlpackage/Manifest.json",
        sha256: "cbf78271d77ba6c0ef1fa56fd9481c551f37dfcb51f45b590db87513e0377a3c",
        size: 617),
      ModelFile(
        path: "decoder.bin",
        sha256: "0bc5d72c61d48f3ca731fae0824bd415278c5fb7c0fba6dc41941f9f2951d4ee",
        size: 13_301_279),
      ModelFile(
        path: "NOTICE",
        sha256: "33c1c49cbad0fc9dd8da7a9b4f7a17f0e86a41c793ae792942e79b48da2255ea",
        size: 1901),
      ModelFile(
        path: "LICENSE-WEIGHTS-CC-BY-4.0.txt",
        sha256: "9ba9550ad48438d0836ddab3da480b3b69ffa0aac7b7878b5a0039e7ab429411",
        size: 18_657),
      ModelFile(
        path: "manifest.json",
        sha256: "4682560886674dfa082ee26133e2797ac404ac519dd76704f81d21529ee4e6ad",
        size: 597),
    ])

  /// The folder this model is installed in, under `ModelLocation.modelsDirectory`.
  public var directory: URL {
    ModelLocation.modelsDirectory.appendingPathComponent(name, isDirectory: true)
  }
}

/// The models offered in Settings (F6.4). One is loaded at a time.
public enum ModelChoice: String, Sendable, CaseIterable, Identifiable {
  /// Phonon-2.5: 25 European languages, detected while listening.
  case multilingual
  /// Phonon-2.5 English: English only.
  case english

  public var id: String { rawValue }

  public var descriptor: ModelDescriptor {
    switch self {
    case .multilingual: .phonon25
    case .english: .phonon25English
    }
  }

  public var title: String {
    switch self {
    case .multilingual: "Phonon-2.5 (25 languages)"
    case .english: "Phonon-2.5 English"
    }
  }
}

public enum ModelDownloadError: Error, Equatable, CustomStringConvertible {
  case invalidURL(path: String)
  case requestFailed(path: String, reason: String)
  case checksumMismatch(path: String)
  case fileSystem(reason: String)

  public var description: String {
    switch self {
    case .invalidURL(let path): "Invalid download address for \(path)"
    case .requestFailed(let path, let reason): "Download of \(path) failed: \(reason)"
    case .checksumMismatch(let path): "\(path) does not match its checksum; download it again"
    case .fileSystem(let reason): "Cannot store the model: \(reason)"
    }
  }
}

/// Downloads a model and checks every file against its checksum (F6.1).
///
/// This is the only network access Tympan makes (N7). A file already present with the right
/// checksum is kept, so an interrupted download resumes at the file it stopped on.
public struct ModelDownloader: Sendable {
  public let descriptor: ModelDescriptor
  private let baseURL: URL?

  /// - Parameter baseURL: where the files are served from; the descriptor's address by default.
  public init(descriptor: ModelDescriptor = .phonon25, baseURL: URL? = nil) {
    self.descriptor = descriptor
    self.baseURL = baseURL ?? descriptor.baseURL
  }

  /// - Parameter progress: called with the fraction downloaded, from 0 to 1.
  public func download(
    to directory: URL, progress: (@Sendable (Double) -> Void)? = nil
  ) async throws {
    let total = Double(max(descriptor.totalSize, 1))
    var completed: Int64 = 0
    progress?(0)

    for file in descriptor.files {
      try Task.checkCancellation()
      let destination = directory.appendingPathComponent(file.path)
      if try !Self.matches(destination, sha256: file.sha256) {
        guard let url = baseURL?.appendingPathComponent(file.path) else {
          throw ModelDownloadError.invalidURL(path: file.path)
        }
        let done = completed
        let temporary = try await fetch(url, path: file.path) { fraction in
          progress?((Double(done) + fraction * Double(file.size)) / total)
        }
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard try Self.matches(temporary, sha256: file.sha256) else {
          throw ModelDownloadError.checksumMismatch(path: file.path)
        }
        try Self.install(temporary, at: destination)
      }
      completed += file.size
      progress?(Double(completed) / total)
    }
  }

  /// True if every file is present with the right checksum.
  public func isComplete(at directory: URL) -> Bool {
    descriptor.files.allSatisfy { file in
      (try? Self.matches(directory.appendingPathComponent(file.path), sha256: file.sha256)) == true
    }
  }

  private func fetch(
    _ url: URL, path: String, progress: @escaping @Sendable (Double) -> Void
  ) async throws -> URL {
    let observer = ProgressObserver(progress)
    do {
      let (location, response) = try await URLSession.shared.download(from: url, delegate: observer)
      if let http = response as? HTTPURLResponse, http.statusCode != 200 {
        throw ModelDownloadError.requestFailed(path: path, reason: "HTTP \(http.statusCode)")
      }
      // The system deletes `location` when this call returns: move the file aside first.
      let kept = FileManager.default.temporaryDirectory
        .appendingPathComponent("tympan-download-\(UUID().uuidString)")
      try FileManager.default.moveItem(at: location, to: kept)
      return kept
    } catch let error as ModelDownloadError {
      throw error
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      throw ModelDownloadError.requestFailed(path: path, reason: error.localizedDescription)
    }
  }

  private static func install(_ file: URL, at destination: URL) throws {
    let manager = FileManager.default
    do {
      try manager.createDirectory(
        at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
      if manager.fileExists(atPath: destination.path) {
        try manager.removeItem(at: destination)
      }
      try manager.moveItem(at: file, to: destination)
    } catch {
      throw ModelDownloadError.fileSystem(reason: error.localizedDescription)
    }
  }

  /// Whether the file exists and has this SHA-256, read in blocks.
  static func matches(_ url: URL, sha256 expected: String) throws -> Bool {
    guard FileManager.default.fileExists(atPath: url.path) else { return false }
    let handle: FileHandle
    do {
      handle = try FileHandle(forReadingFrom: url)
    } catch {
      throw ModelDownloadError.fileSystem(reason: error.localizedDescription)
    }
    defer { try? handle.close() }
    var hasher = SHA256()
    do {
      while let block = try handle.read(upToCount: 1 << 20), !block.isEmpty {
        hasher.update(data: block)
      }
    } catch {
      throw ModelDownloadError.fileSystem(reason: error.localizedDescription)
    }
    let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
    return digest == expected.lowercased()
  }
}

/// Reports the progress of one download task.
private final class ProgressObserver: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  private let report: @Sendable (Double) -> Void
  private let lock = NSLock()
  private var observation: NSKeyValueObservation?

  init(_ report: @escaping @Sendable (Double) -> Void) {
    self.report = report
  }

  func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
    let observation = task.progress.observe(\.fractionCompleted) { [report] progress, _ in
      report(progress.fractionCompleted)
    }
    lock.withLock { self.observation = observation }
  }
}
