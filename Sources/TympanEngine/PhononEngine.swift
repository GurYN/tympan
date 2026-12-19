import CoreML
import Foundation
import PhononCoreML
import TympanCore

public enum PhononEngineError: Error, Equatable, CustomStringConvertible {
  case modelNotFound(path: String)
  case invalidManifest(path: String, reason: String)
  case loadFailed(reason: String)
  case transcriptionFailed(reason: String)

  public var description: String {
    switch self {
    case .modelNotFound(let path):
      "Model not found in \(path). Download FermionResearch/Phonon-2.5-CoreML "
        + "into that folder or point to it with \(ModelLocation.environmentKey)."
    case .invalidManifest(let path, let reason): "Invalid manifest: \(path) (\(reason))"
    case .loadFailed(let reason): "Cannot load the model: \(reason)"
    case .transcriptionFailed(let reason): "Transcription failed: \(reason)"
    }
  }
}

/// Phonon-2.5 engine on Core ML, through the PhononCoreML package.
///
/// PhononCoreML 1.1.2 reads the Phonon-2.5 folder but ignores `leading_pad_s`: this engine
/// prepends that silence to each utterance itself and shifts the word timings back.
public final class PhononEngine: SpeechEngine {
  public enum ComputeUnits: String, Sendable, CaseIterable {
    case neuralEngine
    case cpuOnly
    case cpuAndGPU
    case all

    var coreML: MLComputeUnits {
      switch self {
      case .neuralEngine: .cpuAndNeuralEngine
      case .cpuOnly: .cpuOnly
      case .cpuAndGPU: .cpuAndGPU
      case .all: .all
      }
    }
  }

  public enum LoadPhase: Sendable, Equatable {
    /// First preparation for the Neural Engine: one to three minutes, once.
    case compiling
    case loading
    case ready
  }

  /// The `manifest.json` fields Tympan uses.
  struct BundleManifest: Decodable {
    let name: String
    let singleShotMaxS: Double?
    let leadingPadS: Double?

    enum CodingKeys: String, CodingKey {
      case name
      case singleShotMaxS = "single_shot_max_s"
      case leadingPadS = "leading_pad_s"
    }
  }

  /// The 25 languages of Phonon-2.5 (model card).
  public static let phonon25Languages = [
    "en", "de", "fr", "es", "it", "pt", "nl", "pl", "cs", "sk", "hu", "ro", "bg", "el", "ru", "uk",
    "hr", "sl", "lv", "lt", "et", "fi", "sv", "da", "mt",
  ]
  /// Chunking kept at 30 s to be safe (PRD, section 4).
  public static let maxChunkSeconds: Double = 30

  public let info: EngineInfo
  public let modelDirectory: URL
  /// Load time, first-run preparation included.
  public let loadSeconds: Double

  private let transcriber: TranscriberBox
  private let leadingPadSeconds: Double
  private let queue: DispatchQueue

  private init(
    info: EngineInfo, modelDirectory: URL, loadSeconds: Double, transcriber: TranscriberBox,
    leadingPadSeconds: Double, queue: DispatchQueue
  ) {
    self.info = info
    self.modelDirectory = modelDirectory
    self.loadSeconds = loadSeconds
    self.transcriber = transcriber
    self.leadingPadSeconds = leadingPadSeconds
    self.queue = queue
  }

  /// True if the folder holds a complete model.
  public static func isModelPresent(at directory: URL) -> Bool {
    let manager = FileManager.default
    return ["manifest.json", "decoder.bin"].allSatisfy {
      manager.fileExists(atPath: directory.appendingPathComponent($0).path)
    }
  }

  public static func load(
    modelDirectory: URL,
    computeUnits: ComputeUnits = .neuralEngine,
    preloadAllWindows: Bool = false,
    progress: (@Sendable (LoadPhase) -> Void)? = nil
  ) async throws -> PhononEngine {
    guard isModelPresent(at: modelDirectory) else {
      throw PhononEngineError.modelNotFound(path: modelDirectory.path)
    }
    let manifestURL = modelDirectory.appendingPathComponent("manifest.json")
    let manifest: BundleManifest
    do {
      manifest = try JSONDecoder().decode(
        BundleManifest.self, from: Data(contentsOf: manifestURL))
    } catch {
      throw PhononEngineError.invalidManifest(
        path: manifestURL.path, reason: error.localizedDescription)
    }

    let queue = DispatchQueue(label: "tympan.phonon-engine", qos: .userInitiated)
    let started = Date()
    let box: TranscriberBox = try await withCheckedThrowingContinuation { continuation in
      queue.async {
        var options = Transcriber.Options()
        options.computeUnits = computeUnits.coreML
        options.progress = { phase, _ in
          if phase == "compiling" {
            progress?(.compiling)
          } else if phase.hasPrefix("loading") {
            progress?(.loading)
          }
        }
        do {
          let transcriber = try Transcriber(bundle: modelDirectory, options: options)
          // Each window (5, 10, 15, 35 s) is prepared separately the first time; without
          // preloading, that happens on the first utterance of that length.
          if preloadAllWindows { try transcriber.preloadAllFunctions() }
          continuation.resume(returning: TranscriberBox(transcriber))
        } catch {
          continuation.resume(
            throwing: PhononEngineError.loadFailed(reason: error.localizedDescription))
        }
      }
    }
    progress?(.ready)

    let info = EngineInfo(
      name: manifest.name,
      languages: phonon25Languages,
      maxChunkSeconds: min(maxChunkSeconds, manifest.singleShotMaxS ?? maxChunkSeconds))
    return PhononEngine(
      info: info, modelDirectory: modelDirectory, loadSeconds: Date().timeIntervalSince(started),
      transcriber: box, leadingPadSeconds: manifest.leadingPadS ?? 0, queue: queue)
  }

  public func transcribe(_ pcm16kMono: [Float]) async throws -> TympanCore.Transcript {
    guard !pcm16kMono.isEmpty else { return .empty }
    let pad = leadingPadSeconds
    let box = transcriber
    return try await withCheckedThrowingContinuation { continuation in
      // Serial queue: one engine call at a time (PRD, section 5).
      queue.async {
        do {
          var padded = [Float](repeating: 0, count: Int((pad * engineSampleRate).rounded()))
          padded.append(contentsOf: pcm16kMono)
          let result = try box.transcriber.transcribe(padded)
          continuation.resume(returning: Self.convert(result, removingPad: pad))
        } catch {
          continuation.resume(
            throwing: PhononEngineError.transcriptionFailed(reason: error.localizedDescription))
        }
      }
    }
  }

  /// Puts the words back on the clock of the audio received, without the added silence.
  static func convert(_ result: PhononCoreML.Transcript, removingPad pad: Double)
    -> TympanCore.Transcript
  {
    let words = result.words.map { word in
      TympanCore.Word(
        text: word.text,
        start: roundToMillisecond(max(0, word.start - pad)),
        end: roundToMillisecond(max(0, word.end - pad)))
    }
    return TympanCore.Transcript(text: result.text, words: words)
  }

  private static func roundToMillisecond(_ seconds: Double) -> Double {
    (seconds * 1000).rounded() / 1000
  }
}

/// `Transcriber` is not `Sendable`; all its calls go through the engine's serial queue.
private final class TranscriberBox: @unchecked Sendable {
  let transcriber: Transcriber
  init(_ transcriber: Transcriber) { self.transcriber = transcriber }
}
