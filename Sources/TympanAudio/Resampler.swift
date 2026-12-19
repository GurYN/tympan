import AVFoundation
import Foundation

public enum ResamplingError: Error, Equatable, CustomStringConvertible {
  case unsupportedRate(Double)
  case conversionFailed(reason: String)

  public var description: String {
    switch self {
    case .unsupportedRate(let rate): "Unsupported sample rate: \(rate)"
    case .conversionFailed(let reason): "Resampling failed: \(reason)"
    }
  }
}

public enum Resampler {
  /// Resamples mono float samples, by default to the 16 kHz the engines expect.
  public static func resample(
    _ samples: [Float], from sourceRate: Double, to targetRate: Double = 16_000
  ) throws -> [Float] {
    guard !samples.isEmpty else { return [] }
    if sourceRate == targetRate { return samples }
    guard
      sourceRate > 0, targetRate > 0,
      let source = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: sourceRate, channels: 1, interleaved: false),
      let target = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: targetRate, channels: 1, interleaved: false),
      let converter = AVAudioConverter(from: source, to: target),
      let input = AVAudioPCMBuffer(
        pcmFormat: source, frameCapacity: AVAudioFrameCount(samples.count)),
      let inputChannel = input.floatChannelData?[0]
    else {
      throw ResamplingError.unsupportedRate(sourceRate)
    }
    samples.withUnsafeBufferPointer { pointer in
      if let base = pointer.baseAddress {
        inputChannel.update(from: base, count: samples.count)
      }
    }
    input.frameLength = AVAudioFrameCount(samples.count)

    let capacity = AVAudioFrameCount(Double(samples.count) * targetRate / sourceRate) + 1024
    guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
      throw ResamplingError.conversionFailed(reason: "cannot allocate the output buffer")
    }

    var delivered = false
    var conversionError: NSError?
    let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
      if delivered {
        inputStatus.pointee = .endOfStream
        return nil
      }
      delivered = true
      inputStatus.pointee = .haveData
      return input
    }
    if let conversionError {
      throw ResamplingError.conversionFailed(reason: conversionError.localizedDescription)
    }
    guard status != .error, let channel = output.floatChannelData?[0] else {
      throw ResamplingError.conversionFailed(reason: "converter reported an error")
    }
    return Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
  }
}
