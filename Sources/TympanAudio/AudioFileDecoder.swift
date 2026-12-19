import AVFoundation
import Foundation

public enum AudioDecodingError: Error, Equatable, CustomStringConvertible {
  case unreadable(path: String, reason: String)
  case unsupportedFormat(path: String)
  case conversionFailed(path: String, reason: String)

  public var description: String {
    switch self {
    case .unreadable(let path, let reason): "Cannot read file: \(path) (\(reason))"
    case .unsupportedFormat(let path): "Unsupported audio format: \(path)"
    case .conversionFailed(let path, let reason): "Conversion failed: \(path) (\(reason))"
    }
  }
}

/// Decodes an audio file to 16 kHz mono float PCM.
///
/// The file is read in blocks: channels are averaged, then the mono signal is
/// resampled by `AVAudioConverter`.
public enum AudioFileDecoder {
  public static let sampleRate: Double = 16_000
  private static let readFrames: AVAudioFrameCount = 32_768

  public static func decode(_ url: URL) throws -> [Float] {
    let path = url.path
    let file: AVAudioFile
    do {
      file = try AVAudioFile(forReading: url)
    } catch {
      throw AudioDecodingError.unreadable(path: path, reason: error.localizedDescription)
    }
    let source = file.processingFormat
    guard
      source.channelCount > 0,
      let monoIn = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: source.sampleRate, channels: 1,
        interleaved: false),
      let monoOut = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
      let converter = AVAudioConverter(from: monoIn, to: monoOut),
      let readBuffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: readFrames),
      let outBuffer = AVAudioPCMBuffer(pcmFormat: monoOut, frameCapacity: readFrames)
    else {
      throw AudioDecodingError.unsupportedFormat(path: path)
    }

    var readError: Error?
    let input: AVAudioConverterInputBlock = { _, status in
      do {
        try file.read(into: readBuffer, frameCount: readFrames)
      } catch {
        // AVAudioFile reports the end of the file as an error when nothing is left.
        if file.framePosition < file.length { readError = error }
        status.pointee = .endOfStream
        return nil
      }
      guard readBuffer.frameLength > 0, let mono = downmix(readBuffer, to: monoIn) else {
        status.pointee = .endOfStream
        return nil
      }
      status.pointee = .haveData
      return mono
    }

    var samples: [Float] = []
    let expected = Double(file.length) * sampleRate / source.sampleRate
    samples.reserveCapacity(Int(expected) + Int(readFrames))
    while true {
      var conversionError: NSError?
      let status = converter.convert(to: outBuffer, error: &conversionError, withInputFrom: input)
      if let conversionError {
        throw AudioDecodingError.conversionFailed(
          path: path, reason: conversionError.localizedDescription)
      }
      if let readError {
        throw AudioDecodingError.unreadable(path: path, reason: readError.localizedDescription)
      }
      if let channel = outBuffer.floatChannelData?[0], outBuffer.frameLength > 0 {
        samples.append(
          contentsOf: UnsafeBufferPointer(start: channel, count: Int(outBuffer.frameLength)))
      }
      if status == .endOfStream || status == .error { break }
      if status == .inputRanDry && outBuffer.frameLength == 0 { break }
    }
    return samples
  }

  /// Averages the channels into a new mono buffer.
  private static func downmix(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat)
    -> AVAudioPCMBuffer?
  {
    let frames = Int(buffer.frameLength)
    guard
      let channels = buffer.floatChannelData,
      let mono = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength),
      let out = mono.floatChannelData?[0]
    else { return nil }
    let count = Int(buffer.format.channelCount)
    let scale = 1 / Float(count)
    for frame in 0..<frames {
      var sum: Float = 0
      for channel in 0..<count { sum += channels[channel][frame] }
      out[frame] = sum * scale
    }
    mono.frameLength = buffer.frameLength
    return mono
  }
}
