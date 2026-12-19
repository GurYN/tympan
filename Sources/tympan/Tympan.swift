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
    subcommands: [Transcribe.self, Bench.self]
  )
}

extension ExportFormat: ExpressibleByArgument {}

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

struct EngineOptions: ParsableArguments {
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

  func load() async throws -> PhononEngine {
    try await PhononEngine.load(
      modelDirectory: ModelLocation.resolve(explicit: modelDir),
      computeUnits: compute.units,
      preloadAllWindows: preloadAll
    ) { phase in
      if phase == .compiling {
        log("Preparing the model for this Mac, one to three minutes; this happens once.")
      }
    }
  }
}

func fileURL(_ path: String) -> URL {
  URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
}

struct Transcribe: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Transcribes an audio file or a video's audio track (F2.7).")

  @Argument(help: "File to transcribe: wav, mp3, m4a, aac, flac, aiff, mp4, mov.")
  var file: String

  @Option(help: "Output format: txt, srt, vtt or json.")
  var format: ExportFormat = .txt

  @Option(name: .shortAndLong, help: "Output file. Default: standard output.")
  var output: String?

  @OptionGroup var engineOptions: EngineOptions

  @Flag(help: "Prints load and transcription times to standard error.")
  var verbose = false

  func run() async throws {
    let reader = try await AudioFileReader.open(fileURL(file))
    let engine = try await engineOptions.load()

    let started = Date()
    let transcript = try await ChunkedTranscriber(engine: engine).transcribe(reader.blocks())
    let elapsed = Date().timeIntervalSince(started)

    let rendered = try TranscriptExporter.render(transcript, as: format)
    if let output {
      try rendered.write(to: fileURL(output), atomically: true, encoding: .utf8)
    } else {
      print(rendered, terminator: "")
    }

    if verbose {
      let ratio = elapsed > 0 ? reader.duration / elapsed : 0
      log(
        String(
          format: "%@ · compute %@ · load %.2f s · audio %.2f s · transcription %.3f s (×%.0f)",
          engine.info.name, engineOptions.compute.rawValue, engine.loadSeconds, reader.duration,
          elapsed, ratio))
    }
  }
}

struct Bench: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Times N1 (10 s dictation) and N2 (file, decoding included).")

  @Argument(help: "Speech file of at least 10 s; one hour to measure N2 as specified.")
  var file: String

  @Option(help: "Number of passes for N1.")
  var passes = 5

  @OptionGroup var engineOptions: EngineOptions

  func run() async throws {
    let url = fileURL(file)
    let engine = try await engineOptions.load()
    print(String(format: "Engine: %@, loaded in %.2f s", engine.info.name, engine.loadSeconds))

    // N1: ten seconds of speech, warm model, median of the passes.
    let head = try await firstSeconds(10, of: url)
    _ = try await engine.transcribe(head)
    var timings: [Double] = []
    for _ in 0..<max(1, passes) {
      let started = Date()
      _ = try await engine.transcribe(head)
      timings.append(Date().timeIntervalSince(started))
    }
    let median = timings.sorted()[timings.count / 2] * 1000
    print(
      String(
        format: "N1  %.1f s utterance: %.0f ms (median of %d passes), threshold 700 ms: %@",
        Double(head.count) / engineSampleRate, median, timings.count,
        median < 700 ? "met" : "missed"))

    // N2: the whole file, decoding included.
    let started = Date()
    let reader = try await AudioFileReader.open(url)
    let transcript = try await ChunkedTranscriber(engine: engine).transcribe(reader.blocks())
    let elapsed = Date().timeIntervalSince(started)
    let ratio = elapsed > 0 ? reader.duration / elapsed : 0
    let hour = ratio > 0 ? 3600 / ratio : .infinity
    print(
      String(
        format:
          "N2  %.0f s of audio in %.1f s (×%.0f), %d words; one hour: %.0f s, threshold 120 s: %@",
        reader.duration, elapsed, ratio, transcript.words.count, hour,
        hour < 120 ? "met" : "missed"))
  }

  private func firstSeconds(_ seconds: Double, of url: URL) async throws -> [Float] {
    let reader = try await AudioFileReader.open(url)
    let wanted = Int(seconds * engineSampleRate)
    var samples: [Float] = []
    while samples.count < wanted, let block = try reader.nextBlock() {
      samples.append(contentsOf: block)
    }
    return Array(samples.prefix(wanted))
  }
}

func log(_ message: String) {
  FileHandle.standardError.write(Data((message + "\n").utf8))
}
