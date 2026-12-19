import AVFoundation
import CoreMedia
import Testing

@testable import TympanAudio

@Suite struct ApplicationAudioCaptureTests {
  /// An audio sample buffer as ScreenCaptureKit delivers them, built from float channels.
  private func sampleBuffer(channels: [[Float]], sampleRate: Double, interleaved: Bool) throws
    -> CMSampleBuffer
  {
    let format = try #require(
      AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
        channels: AVAudioChannelCount(channels.count), interleaved: interleaved))
    let frames = channels[0].count
    let buffer = try #require(
      AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
    buffer.frameLength = AVAudioFrameCount(frames)
    let list = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
    for (index, channel) in channels.enumerated() {
      let plane = list[interleaved ? 0 : index]
      let data = try #require(plane.mData).assumingMemoryBound(to: Float.self)
      for frame in 0..<frames {
        data[interleaved ? frame * channels.count + index : frame] = channel[frame]
      }
    }

    var sample: CMSampleBuffer?
    var timing = CMSampleTimingInfo(
      duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)),
      presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
    #expect(
      CMSampleBufferCreate(
        allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false,
        makeDataReadyCallback: nil, refcon: nil, formatDescription: format.formatDescription,
        sampleCount: frames, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
        sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample) == noErr)
    let created = try #require(sample)
    #expect(
      CMSampleBufferSetDataBufferFromAudioBufferList(
        created, blockBufferAllocator: kCFAllocatorDefault,
        blockBufferMemoryAllocator: kCFAllocatorDefault, flags: 0,
        bufferList: buffer.audioBufferList) == noErr)
    return created
  }

  @Test func readsMonoAsIs() throws {
    let buffer = try sampleBuffer(
      channels: [[0.1, -0.2, 0.3, 0.4]], sampleRate: 16_000, interleaved: false)
    let result = try #require(ApplicationAudioCapture.samples(from: buffer))
    #expect(result.samples == [0.1, -0.2, 0.3, 0.4])
    #expect(result.sampleRate == 16_000)
  }

  @Test func averagesSeparateChannels() throws {
    let buffer = try sampleBuffer(
      channels: [[1, 0, 0.5], [0, 1, 0.5]], sampleRate: 48_000, interleaved: false)
    let result = try #require(ApplicationAudioCapture.samples(from: buffer))
    #expect(result.samples == [0.5, 0.5, 0.5])
    #expect(result.sampleRate == 48_000)
  }

  @Test func averagesInterleavedChannels() throws {
    let buffer = try sampleBuffer(
      channels: [[1, 0, 0.5], [0, 1, 0.5]], sampleRate: 48_000, interleaved: true)
    let result = try #require(ApplicationAudioCapture.samples(from: buffer))
    #expect(result.samples == [0.5, 0.5, 0.5])
  }

  @Test func refusesWhatIsNotFloatAudio() throws {
    let format = try #require(
      AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: false))
    let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4))
    pcm.frameLength = 4
    var sample: CMSampleBuffer?
    var timing = CMSampleTimingInfo(
      duration: CMTime(value: 1, timescale: 16_000), presentationTimeStamp: .zero,
      decodeTimeStamp: .invalid)
    CMSampleBufferCreate(
      allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false,
      makeDataReadyCallback: nil, refcon: nil, formatDescription: format.formatDescription,
      sampleCount: 4, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
      sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample)
    let created = try #require(sample)
    CMSampleBufferSetDataBufferFromAudioBufferList(
      created, blockBufferAllocator: kCFAllocatorDefault,
      blockBufferMemoryAllocator: kCFAllocatorDefault, flags: 0, bufferList: pcm.audioBufferList)
    #expect(ApplicationAudioCapture.samples(from: created) == nil)
  }
}

@Suite struct AudioProcessesTests {
  private let processes = [
    AudioProcess(processID: 10, bundleID: "com.example.player", isPlaying: true),
    AudioProcess(processID: 20, bundleID: "com.example.browser.helper", isPlaying: true),
    AudioProcess(processID: 30, bundleID: "com.example.quiet", isPlaying: false),
    AudioProcess(processID: 40, bundleID: "", isPlaying: true),
  ]

  private func isPlaying(_ processID: Int32, _ bundleID: String?) -> Bool {
    AudioProcesses.isPlaying(processID: processID, bundleID: bundleID, among: processes)
  }

  @Test func findsAnApplicationThatPlaysItself() {
    #expect(isPlaying(10, "com.example.player"))
    #expect(isPlaying(40, nil))
  }

  @Test func findsABrowserThroughItsHelper() {
    #expect(isPlaying(21, "com.example.browser"))
    // A neighbour whose identifier only starts with the same letters is not a helper.
    #expect(!isPlaying(22, "com.example.brow"))
  }

  @Test func leavesOutWhatIsSilent() {
    #expect(!isPlaying(30, "com.example.quiet"))
    #expect(!isPlaying(50, "com.example.other"))
    #expect(!isPlaying(51, nil))
  }

  @Test func readsTheProcessesOfThisMac() {
    // Whatever is running, the call answers and every process has an identifier.
    #expect(AudioProcesses.all().allSatisfy { $0.processID > 0 })
  }
}
