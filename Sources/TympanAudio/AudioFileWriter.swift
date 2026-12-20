import AVFoundation

public enum AudioEncodingError: Error, Equatable, CustomStringConvertible {
  case cannotWrite(path: String, reason: String)

  public var description: String {
    switch self {
    case .cannotWrite(let path, let reason): "Cannot write the audio to \(path): \(reason)"
    }
  }
}

public enum AudioFileWriter {
  /// Writes 16 kHz mono float PCM as an AAC `.m4a` file: speech at about 15 MB an hour.
  public static func writeM4A(_ pcm16kMono: [Float], to url: URL) throws(AudioEncodingError) {
    do {
      guard
        let format = AVAudioFormat(
          commonFormat: .pcmFormatFloat32, sampleRate: AudioFileReader.sampleRate, channels: 1,
          interleaved: false)
      else { throw AudioEncodingError.cannotWrite(path: url.path, reason: "no audio format") }
      let file = try AVAudioFile(
        forWriting: url,
        settings: [
          AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: AudioFileReader.sampleRate,
          AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
      let blockSize = 16_000
      var position = 0
      while position < pcm16kMono.count {
        let count = min(blockSize, pcm16kMono.count - position)
        guard
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
          let channel = buffer.floatChannelData?[0]
        else { throw AudioEncodingError.cannotWrite(path: url.path, reason: "no audio buffer") }
        pcm16kMono.withUnsafeBufferPointer { samples in
          channel.update(from: samples.baseAddress! + position, count: count)
        }
        buffer.frameLength = AVAudioFrameCount(count)
        try file.write(from: buffer)
        position += count
      }
    } catch let error as AudioEncodingError {
      throw error
    } catch {
      throw .cannotWrite(path: url.path, reason: error.localizedDescription)
    }
  }
}
