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
    /// First preparation for the Neural Engine, once per Mac.
    case compiling
    /// The Neural Engine is preparing the encoder window of this many seconds.
    case windowLoading(seconds: Int)
    case windowReady(seconds: Int)
    /// The primary window is loaded: the engine can transcribe.
    case ready
  }

  /// Which encoder windows to load.
  ///
  /// The model has four (5, 10, 15 and 35 s) and the Neural Engine prepares each one separately,
  /// about 90 s the first time. The primary window is always loaded before `load` returns.
  public enum Windows: Sendable, Equatable {
    /// The primary window alone: predictable, for short-lived processes.
    case primaryOnly
    /// The primary window, then the others one by one in the background. `info.maxChunkSeconds`
    /// grows as larger windows become ready.
    case allInBackground
  }

  /// The `manifest.json` fields Tympan uses.
  struct BundleManifest: Decodable {
    let name: String
    let model: String?
    let functionsS: [Double]?
    let leadingPadS: Double?

    enum CodingKeys: String, CodingKey {
      case name
      case model
      case functionsS = "functions_s"
      case leadingPadS = "leading_pad_s"
    }
  }

  /// The 25 languages of Phonon-2.5 (model card).
  public static let phonon25Languages = [
    "en", "de", "fr", "es", "it", "pt", "nl", "pl", "cs", "sk", "hu", "ro", "bg", "el", "ru", "uk",
    "hr", "sl", "lv", "lt", "et", "fi", "sv", "da", "mt",
  ]
  /// The window loaded before the engine is ready, in seconds.
  public static let primaryWindowSeconds = 15
  /// No chunk goes beyond this, whatever the window (PRD, section 4).
  public static let longestChunkSeconds: Double = 30

  public let name: String
  /// ISO 639-1 codes of the languages the loaded model recognises.
  public let languages: [String]
  public let modelDirectory: URL
  /// Time to load the primary window, first-run preparation included.
  public let loadSeconds: Double
  /// The windows this engine loads, in seconds, smallest first.
  public let windows: [Int]

  private let transcriber: TranscriberBox
  private let leadingPadSeconds: Double
  private let queue: DispatchQueue

  private init(
    name: String, languages: [String], modelDirectory: URL, loadSeconds: Double, windows: [Int],
    transcriber: TranscriberBox, leadingPadSeconds: Double, queue: DispatchQueue
  ) {
    self.name = name
    self.languages = languages
    self.modelDirectory = modelDirectory
    self.loadSeconds = loadSeconds
    self.windows = windows
    self.transcriber = transcriber
    self.leadingPadSeconds = leadingPadSeconds
    self.queue = queue
  }

  /// The windows the Neural Engine has finished preparing, smallest first.
  public var readyWindows: [Int] { transcriber.transcriber.loadedFunctions }

  /// The chunk length follows the largest ready window, so that no utterance ever waits for a
  /// window still being prepared: a 43 s dictation once took 90 s for that reason.
  public var info: EngineInfo {
    let largest = readyWindows.last ?? Self.primaryWindowSeconds
    return EngineInfo(
      name: name, languages: languages,
      maxChunkSeconds: Self.chunkLimit(window: largest, leadingPad: leadingPadSeconds))
  }

  /// The longest chunk a window takes: room for the leading pad and the encoder's frame rounding.
  static func chunkLimit(window: Int, leadingPad: Double) -> Double {
    min(longestChunkSeconds, Double(window) - leadingPad - 0.25)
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
    windows: Windows = .primaryOnly,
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

    // The primary window is the 15 s one, or the closest the model has.
    let available = (manifest.functionsS ?? [Double(primaryWindowSeconds)]).map { Int($0) }.sorted()
    guard let primary = available.last(where: { $0 <= primaryWindowSeconds }) ?? available.first
    else {
      throw PhononEngineError.invalidManifest(
        path: manifestURL.path, reason: "no encoder window listed")
    }
    let loaded = windows == .primaryOnly ? [primary] : available
    let pad = manifest.leadingPadS ?? 0

    let queue = DispatchQueue(label: "tympan.phonon-engine", qos: .userInitiated)
    let started = Date()
    let box: TranscriberBox = try await withCheckedThrowingContinuation { continuation in
      queue.async {
        var options = Transcriber.Options()
        options.computeUnits = computeUnits.coreML
        options.functions = loaded.map(Double.init)
        options.eagerFunctions = [Double(primary)]
        options.backgroundLoad = windows == .allInBackground
        options.progress = { phase, _ in
          if phase == "compiling" {
            progress?(.compiling)
          } else if let seconds = Self.windowSeconds(in: phase) {
            progress?(
              phase.hasPrefix("loaded")
                ? .windowReady(seconds: seconds) : .windowLoading(seconds: seconds))
          }
        }
        do {
          let transcriber = try Transcriber(bundle: modelDirectory, options: options)
          continuation.resume(returning: TranscriberBox(transcriber))
        } catch {
          continuation.resume(
            throwing: PhononEngineError.loadFailed(reason: error.localizedDescription))
        }
      }
    }
    progress?(.ready)

    return PhononEngine(
      name: manifest.name,
      languages: manifest.model == "phonon-2.5-en" ? ["en"] : phonon25Languages,
      modelDirectory: modelDirectory,
      loadSeconds: Date().timeIntervalSince(started), windows: loaded, transcriber: box,
      leadingPadSeconds: pad, queue: queue)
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

  /// The window length in a PhononCoreML progress phase such as `loading enc_15s`.
  static func windowSeconds(in phase: String) -> Int? {
    guard phase.hasPrefix("load"), let name = phase.split(separator: "_").last,
      name.hasSuffix("s")
    else { return nil }
    return Int(name.dropLast())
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

/// `Transcriber` is not `Sendable`; transcription goes through the engine's serial queue, and
/// `loadedFunctions` is protected by the transcriber's own lock.
private final class TranscriberBox: @unchecked Sendable {
  let transcriber: Transcriber
  init(_ transcriber: Transcriber) { self.transcriber = transcriber }
}
