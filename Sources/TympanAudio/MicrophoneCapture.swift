import AVFoundation
import Foundation

public enum MicrophoneError: Error, Equatable, CustomStringConvertible {
  case alreadyRunning
  case noInput
  case deviceUnavailable(uid: String)
  case startFailed(reason: String)

  public var description: String {
    switch self {
    case .alreadyRunning: "The microphone is already in use by Tympan"
    case .noInput: "No audio input is available"
    case .deviceUnavailable(let uid): "The selected microphone is not connected (\(uid))"
    case .startFailed(let reason): "Cannot start the microphone: \(reason)"
    }
  }
}

/// Records the microphone and returns 16 kHz mono float PCM (F1).
///
/// The audio callback only copies samples into a buffer; resampling happens in `stop()`.
/// Nothing is ever written to disk (N9).
public final class MicrophoneCapture: @unchecked Sendable {
  /// Samples recorded at one sample rate; the rate changes if the device changes mid-recording.
  private struct Run {
    var sampleRate: Double
    var samples: [Float]
  }

  private let engine = AVAudioEngine()
  private let lock = NSLock()
  private var runs: [Run] = []
  private var running = false
  private var lastLevel: Float = 0
  private var observer: NSObjectProtocol?

  public init() {}

  deinit {
    if let observer { NotificationCenter.default.removeObserver(observer) }
  }

  public static var authorization: AVAuthorizationStatus {
    AVCaptureDevice.authorizationStatus(for: .audio)
  }

  /// Shows the system prompt the first time; returns whether access is granted.
  public static func requestAccess() async -> Bool {
    await AVCaptureDevice.requestAccess(for: .audio)
  }

  public var isRunning: Bool { lock.withLock { running } }

  /// Loudness of the last audio buffer, from 0 (silence) to 1 (loud), for a level meter.
  public var level: Float { lock.withLock { lastLevel } }

  /// Maps a root mean square amplitude to 0...1 on a decibel scale, -50 dB to -10 dB.
  public static func level(rootMeanSquare: Float) -> Float {
    guard rootMeanSquare > 0 else { return 0 }
    let decibels = 20 * log10(rootMeanSquare)
    return min(max((decibels + 50) / 40, 0), 1)
  }

  /// Starts recording from the device with this UID, or from the system default input.
  public func start(deviceUID: String? = nil) throws {
    guard !isRunning else { throw MicrophoneError.alreadyRunning }
    if let deviceUID {
      guard let device = AudioDevices.device(withUID: deviceUID) else {
        throw MicrophoneError.deviceUnavailable(uid: deviceUID)
      }
      do {
        try engine.inputNode.auAudioUnit.setDeviceID(device.id)
      } catch {
        throw MicrophoneError.startFailed(reason: error.localizedDescription)
      }
    }
    lock.withLock { runs.removeAll() }
    try installTapAndStart()
    lock.withLock { running = true }

    observer = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
    ) { [weak self] _ in
      // The input device or its format changed: carry on with the new format.
      guard let self, self.isRunning else { return }
      self.engine.inputNode.removeTap(onBus: 0)
      try? self.installTapAndStart()
    }
  }

  /// Stops recording and returns everything recorded, resampled to 16 kHz mono.
  public func stop() throws -> [Float] {
    let recorded = halt()
    var samples: [Float] = []
    for run in recorded {
      samples += try Resampler.resample(run.samples, from: run.sampleRate)
    }
    return samples
  }

  /// Takes what was recorded since the last call, resampled to 16 kHz mono, while the
  /// recording goes on: for a listener that follows the speech as it is said.
  public func drain() throws -> [Float] {
    let recorded: [Run] = lock.withLock {
      let taken = runs
      // Only the format in use is kept, empty.
      runs = runs.suffix(1).map { Run(sampleRate: $0.sampleRate, samples: []) }
      return taken
    }
    var samples: [Float] = []
    for run in recorded {
      samples += try Resampler.resample(run.samples, from: run.sampleRate)
    }
    return samples
  }

  /// Stops recording and throws the audio away.
  public func cancel() {
    _ = halt()
  }

  private func halt() -> [Run] {
    if let observer {
      NotificationCenter.default.removeObserver(observer)
      self.observer = nil
    }
    guard isRunning else { return [] }
    engine.inputNode.removeTap(onBus: 0)
    engine.stop()
    return lock.withLock {
      running = false
      lastLevel = 0
      defer { runs.removeAll() }
      return runs
    }
  }

  private func installTapAndStart() throws {
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.channelCount > 0, format.sampleRate > 0 else { throw MicrophoneError.noInput }
    let sampleRate = format.sampleRate
    lock.withLock { runs.append(Run(sampleRate: sampleRate, samples: [])) }

    input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
      guard let self, let channels = buffer.floatChannelData else { return }
      let frames = Int(buffer.frameLength)
      let count = Int(buffer.format.channelCount)
      var mono = [Float](repeating: 0, count: frames)
      for channel in 0..<count {
        let source = UnsafeBufferPointer(start: channels[channel], count: frames)
        for frame in 0..<frames { mono[frame] += source[frame] }
      }
      if count > 1 {
        let scale = 1 / Float(count)
        for frame in 0..<frames { mono[frame] *= scale }
      }
      var energy: Float = 0
      for sample in mono { energy += sample * sample }
      let level = Self.level(rootMeanSquare: frames > 0 ? (energy / Float(frames)).squareRoot() : 0)
      self.lock.withLock {
        self.lastLevel = level
        guard !self.runs.isEmpty else { return }
        self.runs[self.runs.count - 1].samples.append(contentsOf: mono)
      }
    }
    engine.prepare()
    do {
      try engine.start()
    } catch {
      input.removeTap(onBus: 0)
      throw MicrophoneError.startFailed(reason: error.localizedDescription)
    }
  }
}
