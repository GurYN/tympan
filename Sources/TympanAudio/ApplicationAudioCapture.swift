import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit

/// What to listen to: one application, or everything the Mac plays (F3.1).
public enum ApplicationAudioTarget: Sendable, Equatable {
  case system
  case application(processID: Int32)
}

public enum ApplicationAudioError: Error, Equatable, CustomStringConvertible {
  case permissionDenied
  case applicationNotFound
  case noDisplay
  case alreadyRunning
  case startFailed(reason: String)
  case stopped(reason: String)

  public var description: String {
    switch self {
    case .permissionDenied: "Tympan is not allowed to record the screen and system audio"
    case .applicationNotFound: "This application is no longer running"
    case .noDisplay: "No display to attach the capture to"
    case .alreadyRunning: "A capture is already running"
    case .startFailed(let reason): "Cannot start the capture: \(reason)"
    case .stopped(let reason): "The capture stopped: \(reason)"
    }
  }
}

/// Captures the sound of an application, or of the whole system, as 16 kHz mono float PCM (F3).
///
/// ScreenCaptureKit delivers audio only: no image is kept, and Tympan's own sound is always
/// left out (F3.2). Nothing is written to disk (N9).
public final class ApplicationAudioCapture: NSObject, @unchecked Sendable {
  private let queue = DispatchQueue(label: "tympan.application-audio")
  private let lock = NSLock()
  private var stream: SCStream?
  private var continuation: AsyncThrowingStream<[Float], Error>.Continuation?

  /// True when the user has allowed screen and system audio recording for Tympan.
  public static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

  /// Shows the system prompt the first time. The answer usually applies after a restart.
  @discardableResult
  public static func requestPermission() -> Bool { CGRequestScreenCaptureAccess() }

  /// Starts the capture and returns its audio, block by block. The stream ends when `stop()`
  /// is called, and throws if the system ends the capture.
  public func start(_ target: ApplicationAudioTarget) async throws -> AsyncThrowingStream<
    [Float], Error
  > {
    guard lock.withLock({ stream == nil }) else { throw ApplicationAudioError.alreadyRunning }

    let content: SCShareableContent
    do {
      content = try await SCShareableContent.excludingDesktopWindows(
        false, onScreenWindowsOnly: false)
    } catch {
      throw Self.hasPermission
        ? ApplicationAudioError.startFailed(reason: error.localizedDescription)
        : ApplicationAudioError.permissionDenied
    }
    guard let display = content.displays.first else { throw ApplicationAudioError.noDisplay }

    let filter: SCContentFilter
    switch target {
    case .system:
      filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
    case .application(let processID):
      guard let application = content.applications.first(where: { $0.processID == processID })
      else { throw ApplicationAudioError.applicationNotFound }
      filter = SCContentFilter(display: display, including: [application], exceptingWindows: [])
    }

    let configuration = SCStreamConfiguration()
    configuration.capturesAudio = true
    configuration.excludesCurrentProcessAudio = true
    configuration.sampleRate = Int(AudioFileReader.sampleRate)
    configuration.channelCount = 1
    // The image is not used: the smallest one, once a second.
    configuration.width = 2
    configuration.height = 2
    configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)
    configuration.showsCursor = false

    let (audio, continuation) = AsyncThrowingStream.makeStream(of: [Float].self)
    let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
    do {
      try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
      // Without an output for the image the system logs every frame it drops.
      try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
      lock.withLock {
        self.stream = stream
        self.continuation = continuation
      }
      try await stream.startCapture()
    } catch {
      lock.withLock {
        self.stream = nil
        self.continuation = nil
      }
      throw Self.hasPermission
        ? ApplicationAudioError.startFailed(reason: error.localizedDescription)
        : ApplicationAudioError.permissionDenied
    }
    return audio
  }

  /// Stops the capture; the audio stream then ends.
  public func stop() async {
    let (stream, continuation) = lock.withLock {
      defer {
        self.stream = nil
        self.continuation = nil
      }
      return (self.stream, self.continuation)
    }
    try? await stream?.stopCapture()
    continuation?.finish()
  }

  /// Mono samples of an audio buffer, whatever its layout.
  static func samples(from buffer: CMSampleBuffer) -> (samples: [Float], sampleRate: Double)? {
    guard let description = buffer.formatDescription?.audioStreamBasicDescription,
      description.mFormatID == kAudioFormatLinearPCM,
      description.mFormatFlags & kAudioFormatFlagIsFloat != 0, description.mBitsPerChannel == 32
    else { return nil }
    let mono = try? buffer.withAudioBufferList { list, _ -> [Float] in
      let interleavedChannels =
        description.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        ? 1 : Int(description.mChannelsPerFrame)
      var mixed: [Float] = []
      var planes = 0
      for plane in list {
        guard let data = plane.mData else { continue }
        let count = Int(plane.mDataByteSize) / MemoryLayout<Float>.size
        let values = UnsafeBufferPointer(
          start: data.assumingMemoryBound(to: Float.self), count: count)
        let channel = AudioFileReader.downmix(Array(values), channels: max(interleavedChannels, 1))
        if mixed.isEmpty {
          mixed = channel
        } else {
          for index in 0..<min(mixed.count, channel.count) { mixed[index] += channel[index] }
        }
        planes += 1
      }
      if planes > 1 {
        let scale = 1 / Float(planes)
        for index in mixed.indices { mixed[index] *= scale }
      }
      return mixed
    }
    guard let mono, !mono.isEmpty else { return nil }
    return (mono, description.mSampleRate)
  }
}

extension ApplicationAudioCapture: SCStreamOutput, SCStreamDelegate {
  public func stream(
    _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
    of type: SCStreamOutputType
  ) {
    guard type == .audio, sampleBuffer.isValid,
      let (samples, sampleRate) = Self.samples(from: sampleBuffer)
    else { return }
    // 16 kHz mono is what was asked for; convert if the system gave something else.
    let block =
      sampleRate == AudioFileReader.sampleRate
      ? samples : (try? Resampler.resample(samples, from: sampleRate)) ?? []
    guard !block.isEmpty else { return }
    _ = lock.withLock { continuation?.yield(block) }
  }

  public func stream(_ stream: SCStream, didStopWithError error: Error) {
    let continuation = lock.withLock {
      defer {
        self.stream = nil
        self.continuation = nil
      }
      return self.continuation
    }
    continuation?.finish(
      throwing: ApplicationAudioError.stopped(reason: error.localizedDescription))
  }
}
