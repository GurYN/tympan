import ArgumentParser
import Foundation
import TympanAudio
import TympanCore
import TympanEngine

@main
struct Tympan: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "tympan",
    abstract: "Local speech-to-text with Phonon-2.5.",
    subcommands: [Transcribe.self]
  )
}

enum OutputFormat: String, ExpressibleByArgument, CaseIterable {
  case txt
  case json
}

enum ComputeOption: String, ExpressibleByArgument, CaseIterable {
  case ne
  case cpu
  case gpu
  case all

  var units: PhononEngine.ComputeUnits {
    switch self {
    case .ne: .neuralEngine
    case .cpu: .cpuOnly
    case .gpu: .cpuAndGPU
    case .all: .all
    }
  }
}

struct Transcribe: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Transcribes an audio file (F2.7).")

  @Argument(help: "Audio file to transcribe.")
  var file: String

  @Option(help: "Output format: txt or json.")
  var format: OutputFormat = .txt

  @Option(
    name: .customLong("model-dir"),
    help: "Model folder. Default: TYMPAN_MODEL_DIR, then Application Support.")
  var modelDir: String?

  @Option(help: "Compute units: ne (Neural Engine), cpu, gpu or all.")
  var compute: ComputeOption = .ne

  @Flag(
    name: .customLong("preload-all"),
    help: "Loads every model window before transcribing (slow the first time).")
  var preloadAll = false

  @Flag(help: "Prints load and transcription times to standard error.")
  var verbose = false

  func run() async throws {
    let url = URL(fileURLWithPath: (file as NSString).expandingTildeInPath)
    let samples = try AudioFileDecoder.decode(url)
    let engine = try await PhononEngine.load(
      modelDirectory: ModelLocation.resolve(explicit: modelDir),
      computeUnits: compute.units,
      preloadAllWindows: preloadAll
    ) { phase in
      if phase == .compiling {
        log("Preparing the model for this Mac, one to three minutes; this happens once.")
      }
    }

    let started = Date()
    let transcript = try await engine.transcribe(samples)
    let elapsed = Date().timeIntervalSince(started)

    switch format {
    case .txt:
      print(transcript.text)
    case .json:
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      print(String(decoding: try encoder.encode(transcript), as: UTF8.self))
    }

    if verbose {
      let audio = Double(samples.count) / engineSampleRate
      let ratio = elapsed > 0 ? audio / elapsed : 0
      log(
        String(
          format: "%@ · compute %@ · load %.2f s · audio %.2f s · transcription %.3f s (×%.0f)",
          engine.info.name, compute.rawValue, engine.loadSeconds, audio, elapsed, ratio))
    }
  }
}

func log(_ message: String) {
  FileHandle.standardError.write(Data((message + "\n").utf8))
}
