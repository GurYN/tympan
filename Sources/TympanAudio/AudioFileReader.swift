@preconcurrency import AVFoundation
import Foundation

public enum AudioDecodingError: Error, Equatable, CustomStringConvertible {
  case unreadable(path: String, reason: String)
  case noAudioTrack(path: String)
  case decodingFailed(path: String, reason: String)

  public var description: String {
    switch self {
    case .unreadable(let path, let reason): "Cannot read file: \(path) (\(reason))"
    case .noAudioTrack(let path): "No audio track in \(path)"
    case .decodingFailed(let path, let reason): "Decoding failed: \(path) (\(reason))"
    }
  }
}

/// Reads an audio file, or a video's audio track, as 16 kHz mono float PCM (F2.1).
///
/// `AVAssetReader` decodes and resamples; channels are averaged here. Audio is delivered
/// block by block: an hour of audio never sits in memory at once.
public final class AudioFileReader: @unchecked Sendable {
  public static let sampleRate: Double = 16_000
  /// File extensions Tympan accepts (F2.1).
  public static let supportedExtensions: Set<String> = [
    "wav", "mp3", "m4a", "aac", "flac", "aiff", "aif", "mp4", "mov",
  ]

  public static func isSupported(_ url: URL) -> Bool {
    supportedExtensions.contains(url.pathExtension.lowercased())
  }

  public let url: URL
  /// Duration reported by the file, in seconds.
  public let duration: Double

  // `AVAssetReader` is not `Sendable`: the lock allows one read at a time.
  private let reader: AVAssetReader
  private let output: AVAssetReaderTrackOutput
  private let lock = NSLock()

  private init(url: URL, duration: Double, reader: AVAssetReader, output: AVAssetReaderTrackOutput)
  {
    self.url = url
    self.duration = duration
    self.reader = reader
    self.output = output
  }

  public static func open(_ url: URL) async throws -> AudioFileReader {
    let path = url.path
    guard FileManager.default.isReadableFile(atPath: path) else {
      throw AudioDecodingError.unreadable(path: path, reason: "file missing or not readable")
    }
    let asset = AVURLAsset(url: url)
    let track: AVAssetTrack
    let duration: Double
    do {
      guard let first = try await asset.loadTracks(withMediaType: .audio).first else {
        throw AudioDecodingError.noAudioTrack(path: path)
      }
      track = first
      duration = try await asset.load(.duration).seconds
    } catch let error as AudioDecodingError {
      throw error
    } catch {
      throw AudioDecodingError.unreadable(path: path, reason: error.localizedDescription)
    }

    let settings: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: sampleRate,
      AVLinearPCMBitDepthKey: 32,
      AVLinearPCMIsFloatKey: true,
      AVLinearPCMIsBigEndianKey: false,
      AVLinearPCMIsNonInterleaved: false,
    ]
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
    output.alwaysCopiesSampleData = false
    let reader: AVAssetReader
    do {
      reader = try AVAssetReader(asset: asset)
    } catch {
      throw AudioDecodingError.unreadable(path: path, reason: error.localizedDescription)
    }
    guard reader.canAdd(output) else {
      throw AudioDecodingError.decodingFailed(path: path, reason: "PCM output rejected")
    }
    reader.add(output)
    guard reader.startReading() else {
      throw AudioDecodingError.decodingFailed(
        path: path, reason: reader.error?.localizedDescription ?? "cannot start reading")
    }
    return AudioFileReader(
      url: url, duration: duration.isFinite ? duration : 0, reader: reader, output: output)
  }

  /// Next block, or `nil` at the end of the file.
  public func nextBlock() throws -> [Float]? {
    lock.lock()
    defer { lock.unlock() }
    while let sampleBuffer = output.copyNextSampleBuffer() {
      guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
      let count = CMBlockBufferGetDataLength(blockBuffer) / MemoryLayout<Float>.size
      guard count > 0 else { continue }
      var samples = [Float](repeating: 0, count: count)
      let status = samples.withUnsafeMutableBytes { bytes -> OSStatus in
        guard let base = bytes.baseAddress else { return kCMBlockBufferBadPointerParameterErr }
        return CMBlockBufferCopyDataBytes(
          blockBuffer, atOffset: 0, dataLength: bytes.count, destination: base)
      }
      guard status == kCMBlockBufferNoErr else {
        throw AudioDecodingError.decodingFailed(path: url.path, reason: "unreadable buffer")
      }
      return Self.downmix(samples, channels: Self.channelCount(of: sampleBuffer))
    }
    if reader.status == .failed {
      throw AudioDecodingError.decodingFailed(
        path: url.path, reason: reader.error?.localizedDescription ?? "unknown error")
    }
    return nil
  }

  private static func channelCount(of sampleBuffer: CMSampleBuffer) -> Int {
    guard
      let format = CMSampleBufferGetFormatDescription(sampleBuffer),
      let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)
    else { return 1 }
    return max(1, Int(description.pointee.mChannelsPerFrame))
  }

  /// Averages the channels of an interleaved buffer.
  static func downmix(_ interleaved: [Float], channels: Int) -> [Float] {
    guard channels > 1 else { return interleaved }
    let frames = interleaved.count / channels
    let scale = 1 / Float(channels)
    return (0..<frames).map { frame in
      var sum: Float = 0
      for channel in 0..<channels { sum += interleaved[frame * channels + channel] }
      return sum * scale
    }
  }

  /// The file's blocks, in order. Cancelling the task stops the read.
  public func blocks() -> AsyncThrowingStream<[Float], Error> {
    AsyncThrowingStream {
      try Task.checkCancellation()
      return try self.nextBlock()
    }
  }

  /// The rest of the file, in memory.
  public func readAll() throws -> [Float] {
    var samples: [Float] = []
    samples.reserveCapacity(Int(duration * Self.sampleRate) + 16_000)
    while let block = try nextBlock() {
      samples.append(contentsOf: block)
    }
    return samples
  }
}

public enum AudioFileDecoder {
  /// Decodes a whole file to 16 kHz mono float PCM.
  public static func decode(_ url: URL) async throws -> [Float] {
    try await AudioFileReader.open(url).readAll()
  }
}
