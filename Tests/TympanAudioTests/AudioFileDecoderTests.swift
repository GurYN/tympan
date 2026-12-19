import AVFoundation
import Foundation
import Testing

@testable import TympanAudio

@Suite struct AudioFileDecoderTests {
  /// Writes a stereo WAV file: sine on the left, silence on the right.
  private func writeStereoSine(sampleRate: Double, seconds: Double) throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("tympan-\(UUID().uuidString).wav")
    let format = try #require(
      AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false))
    let frames = AVAudioFrameCount(sampleRate * seconds)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
    let channels = try #require(buffer.floatChannelData)
    for frame in 0..<Int(frames) {
      channels[0][frame] = 0.8 * sin(2 * .pi * 440 * Float(frame) / Float(sampleRate))
      channels[1][frame] = 0
    }
    buffer.frameLength = frames
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    try file.write(from: buffer)
    return url
  }

  @Test func decodesStereo44kTo16kMono() async throws {
    let url = try writeStereoSine(sampleRate: 44_100, seconds: 2)
    defer { try? FileManager.default.removeItem(at: url) }

    let samples = try await AudioFileDecoder.decode(url)

    // Two seconds at 16 kHz, give or take the resampler's latency.
    #expect(abs(samples.count - 32_000) < 200)
    // Average of a 0.8 amplitude sine and silence: amplitude 0.4.
    let peak = samples.map(abs).max() ?? 0
    #expect(peak > 0.35 && peak < 0.45)
  }

  @Test func keeps16kMonoLength() async throws {
    let url = try writeStereoSine(sampleRate: 16_000, seconds: 1)
    defer { try? FileManager.default.removeItem(at: url) }

    #expect(try await AudioFileDecoder.decode(url).count == 16_000)
  }

  @Test func reportsUnreadableFile() async {
    let url = URL(fileURLWithPath: "/nonexistent/tympan.wav")
    await #expect(throws: AudioDecodingError.self) { try await AudioFileDecoder.decode(url) }
  }

  @Test func streamsBlocksInOrder() async throws {
    let url = try writeStereoSine(sampleRate: 48_000, seconds: 3)
    defer { try? FileManager.default.removeItem(at: url) }

    let reader = try await AudioFileReader.open(url)
    var total = 0
    for try await block in reader.blocks() {
      #expect(!block.isEmpty)
      total += block.count
    }
    #expect(abs(reader.duration - 3) < 0.01)
    #expect(abs(total - 48_000) < 200)
  }
}

@Suite struct ResamplerTests {
  private func sine(rate: Double, seconds: Double) -> [Float] {
    (0..<Int(rate * seconds)).map { 0.5 * sin(2 * .pi * 440 * Float($0) / Float(rate)) }
  }

  @Test func resamples48kTo16k() throws {
    let output = try Resampler.resample(sine(rate: 48_000, seconds: 2), from: 48_000)

    #expect(abs(output.count - 32_000) < 200)
    let peak = output.map(abs).max() ?? 0
    #expect(peak > 0.45 && peak < 0.55)
  }

  @Test func leavesMatchingRateUntouched() throws {
    let input = sine(rate: 16_000, seconds: 1)
    #expect(try Resampler.resample(input, from: 16_000) == input)
    #expect(try Resampler.resample([], from: 44_100).isEmpty)
  }

  @Test func rejectsInvalidRate() {
    #expect(throws: ResamplingError.self) { try Resampler.resample([0, 0.1], from: 0) }
  }

  @Test func listsInputDevicesWithUniqueIdentifiers() {
    let devices = AudioDevices.inputDevices()
    #expect(Set(devices.map(\.uid)).count == devices.count)
    #expect(devices.allSatisfy { !$0.name.isEmpty && !$0.uid.isEmpty })
  }

  @Test func levelFollowsADecibelScale() {
    #expect(MicrophoneCapture.level(rootMeanSquare: 0) == 0)
    #expect(MicrophoneCapture.level(rootMeanSquare: 0.001) == 0)
    #expect(MicrophoneCapture.level(rootMeanSquare: 1) == 1)
    // -30 dB is the middle of the scale.
    #expect(abs(MicrophoneCapture.level(rootMeanSquare: 0.0316) - 0.5) < 0.01)
  }

  /// Reads the output device without changing it: the volume of the machine running the tests
  /// is left alone.
  @Test func speakerMuteRestoresNothingWhenNothingWasMuted() {
    let speakers = SpeakerMute()
    _ = speakers.isAvailable
    speakers.restore()
  }
}
