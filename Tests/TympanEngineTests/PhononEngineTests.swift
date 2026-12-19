import Foundation
import Testing
import TympanAudio
import TympanCore

@testable import TympanEngine

/// Word error rate, ignoring case and punctuation.
func wordErrorRate(reference: String, hypothesis: String) -> Double {
  func normalize(_ text: String) -> [String] {
    text.lowercased()
      .replacingOccurrences(of: "’", with: "'")
      .split { !($0.isLetter || $0.isNumber || $0 == "'") }
      .map(String.init)
  }
  let ref = normalize(reference)
  let hyp = normalize(hypothesis)
  guard !ref.isEmpty else { return hyp.isEmpty ? 0 : 1 }
  var previous = Array(0...hyp.count)
  for (i, refWord) in ref.enumerated() {
    var current = [i + 1] + [Int](repeating: 0, count: hyp.count)
    for (j, hypWord) in hyp.enumerated() {
      let substitution = previous[j] + (refWord == hypWord ? 0 : 1)
      current[j + 1] = min(substitution, previous[j + 1] + 1, current[j] + 1)
    }
    previous = current
  }
  return Double(previous[hyp.count]) / Double(ref.count)
}

@Suite struct ModelLocationTests {
  @Test func explicitPathWins() {
    let url = ModelLocation.resolve(
      explicit: "/tmp/model", environment: [ModelLocation.environmentKey: "/tmp/other"])
    #expect(url.path == "/tmp/model")
  }

  @Test func environmentBeatsDefault() {
    let url = ModelLocation.resolve(environment: [ModelLocation.environmentKey: "/tmp/other"])
    #expect(url.path == "/tmp/other")
  }

  @Test func defaultIsInApplicationSupport() {
    let url = ModelLocation.resolve(environment: [:])
    #expect(url.path.hasSuffix("Application Support/Tympan/models/Phonon-2.5-CoreML"))
  }

  @Test func missingModelIsReported() async {
    let missing = URL(fileURLWithPath: "/nonexistent/model")
    await #expect(throws: PhononEngineError.modelNotFound(path: missing.path)) {
      _ = try await PhononEngine.load(modelDirectory: missing)
    }
  }

  @Test func wordErrorRateCountsEdits() {
    #expect(wordErrorRate(reference: "One, two three.", hypothesis: "one two three") == 0)
    #expect(wordErrorRate(reference: "one two three four", hypothesis: "one two four") == 0.25)
  }
}

enum EngineTestModel {
  /// Folder named by `TYMPAN_MODEL_DIR`, if it holds a model.
  static let directory: URL? = {
    guard let path = ProcessInfo.processInfo.environment[ModelLocation.environmentKey],
      !path.isEmpty
    else { return nil }
    let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    return PhononEngine.isModelPresent(at: url) ? url : nil
  }()
}

/// Real engine tests: run only if `TYMPAN_MODEL_DIR` names a model that is present.
@Suite(.enabled(if: EngineTestModel.directory != nil), .serialized)
struct PhononEngineTests {
  private static let shared = SharedEngine()

  private actor SharedEngine {
    private var engine: PhononEngine?

    func get() async throws -> PhononEngine {
      if let engine { return engine }
      let directory = try #require(EngineTestModel.directory)
      let loaded = try await PhononEngine.load(modelDirectory: directory)
      engine = loaded
      return loaded
    }
  }

  private func fixture(_ name: String) throws -> URL {
    try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
  }

  private func transcribe(_ name: String) async throws -> Transcript {
    let samples = try await AudioFileDecoder.decode(try fixture(name))
    return try await Self.shared.get().transcribe(samples)
  }

  @Test func describesPhonon25() async throws {
    let info = try await Self.shared.get().info
    #expect(info.name.contains("Phonon-2.5"))
    #expect(info.languages.count == 25)
    #expect(info.languages.contains("fr") && info.languages.contains("en"))
    #expect(info.maxChunkSeconds == 14.5)
    #expect(try await Self.shared.get().readyWindows == [15])
  }

  /// Fermion Research's check clip: the text must match word for word.
  @Test func matchesFermionReferenceClip() async throws {
    let transcript = try await transcribe("librispeech-1089-134686-0000.flac")
    #expect(
      transcript.text
        == "He hoped there would be stew for dinner, turnips and carrots and bruised potatoes "
        + "and fat mutton pieces to be ladled out in thick, peppered, flour fattened sauce,")
  }

  @Test(arguments: [("sample-fr", 0.12), ("sample-en", 0.08)])
  func transcribesTenSecondSample(name: String, maxErrorRate: Double) async throws {
    let reference = try String(contentsOf: fixture("\(name).txt"), encoding: .utf8)
    let transcript = try await transcribe("\(name).wav")
    let rate = wordErrorRate(reference: reference, hypothesis: transcript.text)
    #expect(rate <= maxErrorRate, "error rate \(rate): \(transcript.text)")
  }

  @Test func wordTimingsFollowTheAudioClock() async throws {
    let samples = try await AudioFileDecoder.decode(try fixture("sample-fr.wav"))
    let duration = Double(samples.count) / engineSampleRate
    let transcript = try await Self.shared.get().transcribe(samples)

    let words = transcript.words
    #expect(!words.isEmpty)
    #expect(words.allSatisfy { $0.start >= 0 && $0.end >= $0.start && $0.end <= duration + 0.1 })
    #expect(zip(words, words.dropFirst()).allSatisfy { $0.start <= $1.start })
    #expect(transcript.text == words.map(\.text).joined(separator: " "))
  }

  /// Long audio: the reference clip repeated eight times, cut at silences then reassembled.
  @Test func longAudioLosesAndDoublesNoWord() async throws {
    let clip = try await AudioFileDecoder.decode(try fixture("librispeech-1089-134686-0000.flac"))
    let pause = [Float](repeating: 0, count: Int(0.7 * engineSampleRate))
    let samples = (0..<8).flatMap { _ in clip + pause }
    let reference = [String](
      repeating: "He hoped there would be stew for dinner, turnips and carrots and bruised "
        + "potatoes and fat mutton pieces to be ladled out in thick, peppered, flour fattened sauce",
      count: 8
    ).joined(separator: " ")

    let transcript = try await ChunkedTranscriber(engine: Self.shared.get()).transcribe(samples)

    #expect(wordErrorRate(reference: reference, hypothesis: transcript.text) == 0)
    let starts = transcript.words.map(\.start)
    #expect(starts == starts.sorted())
    #expect((transcript.words.last?.end ?? 0) <= Double(samples.count) / engineSampleRate)
  }

  /// A long dictation must not wait for another encoder window to be prepared: every chunk
  /// fits the one window that is loaded. 45 s once took 90 s for that reason.
  @Test func longUtteranceIsTranscribedWithoutWaiting() async throws {
    let clip = try await AudioFileDecoder.decode(try fixture("librispeech-1089-134686-0000.flac"))
    let pause = [Float](repeating: 0, count: Int(0.7 * engineSampleRate))
    let samples = (0..<4).flatMap { _ in clip + pause }
    let engine = try await Self.shared.get()

    let started = ContinuousClock.now
    let transcript = try await ChunkedTranscriber(engine: engine).transcribe(samples)
    let elapsed = started.duration(to: .now)

    #expect(Double(samples.count) / engineSampleRate > 40)
    #expect(transcript.words.count > 100)
    #expect(elapsed < .seconds(5))
  }

  /// With every window loading in the background, a long utterance is transcribed at once with
  /// the windows that are ready, whatever the state of the others.
  @Test func backgroundWindowsNeverDelayTranscription() async throws {
    let directory = try #require(EngineTestModel.directory)
    let engine = try await PhononEngine.load(modelDirectory: directory, windows: .allInBackground)
    let clip = try await AudioFileDecoder.decode(try fixture("librispeech-1089-134686-0000.flac"))
    let pause = [Float](repeating: 0, count: Int(0.7 * engineSampleRate))
    let samples = (0..<4).flatMap { _ in clip + pause }

    #expect(engine.windows == [5, 10, 15, 35])
    #expect(engine.readyWindows.contains(15))
    let limit = engine.info.maxChunkSeconds
    #expect(limit == 14.5 || limit == 30)

    let started = ContinuousClock.now
    let transcript = try await ChunkedTranscriber(engine: engine).transcribe(samples)
    #expect(started.duration(to: .now) < .seconds(5))
    #expect(transcript.words.count > 100)
  }

  @Test func silenceGivesNoText() async throws {
    let silence = [Float](repeating: 0, count: 32_000)
    #expect(try await Self.shared.get().transcribe(silence) == .empty)
  }
}
