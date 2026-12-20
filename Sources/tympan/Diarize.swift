import ArgumentParser
import Foundation
import TympanAudio
import TympanCore
import TympanDiarization
import TympanEngine

/// Prototype: who says what, with pyannote's models on Core ML.
struct Diarize: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Prototype: transcribes a file and tells the speakers apart.")

  @Argument(help: "File to transcribe: wav, mp3, m4a, aac, flac, aiff, mp4, mov.")
  var file: String

  @Option(help: "Number of speakers, when known. Default: found from the audio.")
  var speakers: Int?

  @Option(
    name: .customLong("diarizer-dir"),
    help: "Folder of the diarization models, downloaded there when missing.")
  var diarizerDir: String?

  @Flag(help: "Prints the speaker turns only, without transcribing.")
  var turnsOnly = false

  @Flag(help: "Prints one word per line with its times and speaker, to score the result.")
  var words = false

  @Option(help: "Tuning: distance under which two voices are one; lower finds more speakers.")
  var threshold: Double?

  @Option(help: "Tuning: VBx Fa.")
  var fa: Double?

  @Option(help: "Tuning: VBx Fb.")
  var fb: Double?

  @Option(help: "Tuning: step between analysis windows, as a share of the window.")
  var stepRatio: Double?

  @Option(help: "Tuning: shortest speech a voice print is taken from, in seconds.")
  var minSegment: Double?

  @Option(help: "Tuning: a speaker who talks less than this in all, in seconds, is left out.")
  var minSpeaker: Double?

  @Flag(help: "Tuning: gives a turn nobody voted for to the closest voice.")
  var reembed = false

  @Flag(help: "Tuning: one speaker at a time in the result.")
  var exclusive = false

  @OptionGroup var engineOptions: EngineOptions

  func run() async throws {
    let samples = try await AudioFileReader.open(fileURL(file)).readAll()
    let duration = Double(samples.count) / engineSampleRate

    var tuning = SpeakerDiarizer.Tuning()
    tuning.threshold = threshold
    tuning.warmStartFa = fa
    tuning.warmStartFb = fb
    tuning.stepRatio = stepRatio
    tuning.minSegmentSeconds = minSegment
    tuning.minSpeakerSeconds = minSpeaker
    if reembed { tuning.reembedsUnvotedTurns = true }
    if exclusive { tuning.exclusiveTurns = true }
    let diarizer = SpeakerDiarizer(
      modelDirectory: diarizerDir.map(fileURL) ?? SpeakerDiarizer.defaultModelDirectory(),
      tuning: tuning)
    var started = Date()
    let turns = try await diarizer.turns(in: samples, speakers: speakers)
    let diarizeSeconds = Date().timeIntervalSince(started)
    log(
      String(
        format: "Diarization, models included: %.1f s of audio in %.2f s (×%.0f) · "
          + "%d speakers, %d turns",
        duration, diarizeSeconds, duration / max(diarizeSeconds, 0.001),
        Set(turns.map(\.speaker)).count, turns.count))

    if turnsOnly {
      for turn in turns {
        print("\(clock(turn.start))–\(clock(turn.end))  Speaker \(turn.speaker)")
      }
      return
    }

    let engine = try await engineOptions.load()
    started = Date()
    let transcript = try await ChunkedTranscriber(engine: engine).transcribe(samples)
    let transcribeSeconds = Date().timeIntervalSince(started)
    log(
      String(
        format: "Transcription: load %.2f s · %.2f s (×%.0f) · %d words",
        engine.loadSeconds, transcribeSeconds, duration / max(transcribeSeconds, 0.001),
        transcript.words.count))

    let assigned = SpeakerAttribution.assign(transcript.words, turns: turns)
    if words {
      for word in assigned {
        print(
          String(
            format: "%.2f\t%.2f\t%d\t%@", word.start, word.end, word.speaker ?? 0, word.text))
      }
    } else {
      print(SpeakerAttribution.text(of: assigned))
    }
  }

  private func clock(_ seconds: Double) -> String {
    let tenths = Int((seconds * 10).rounded())
    return String(format: "%02d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
  }
}
