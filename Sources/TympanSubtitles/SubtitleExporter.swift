@preconcurrency import AVFoundation
import CoreImage
import Foundation
import TympanCore

public enum SubtitleExportError: Error, Equatable, CustomStringConvertible {
  case noPicture
  case cannotExport(reason: String)

  public var description: String {
    switch self {
    case .noPicture: "This file has no picture to put subtitles on."
    case .cannotExport(let reason): "The video could not be exported: \(reason)"
    }
  }
}

/// How large and how heavy the exported video is.
public struct SubtitleExportOptions: Codable, Sendable, Equatable {
  public enum Quality: String, Codable, Sendable, CaseIterable {
    case high, medium, low

    /// The bits written for each point of each picture.
    var bitsPerPoint: Double {
      switch self {
      case .high: 0.18
      case .medium: 0.09
      case .low: 0.045
      }
    }
  }

  /// The length of the short side of the picture, 1080 for "1080p"; nil for the size of the
  /// original.
  public var height: Int?
  public var quality = Quality.high

  public init(height: Int? = nil, quality: Quality = .high) {
    self.height = height
    self.quality = quality
  }

  /// The usual sizes, by their short side.
  public static let heights = [2160, 1440, 1080, 720, 480]
  /// The sound, when it has to be written again.
  static let soundBitRate = 160_000

  /// The usual sizes smaller than a picture: a video is not made larger than it is.
  public static func heights(under size: CGSize) -> [Int] {
    heights.filter { Double($0) < min(size.width, size.height).rounded() }
  }

  /// The size of the picture written for an original of `size`, in its shape. A video is
  /// written with even numbers of points.
  public func size(of original: CGSize) -> CGSize {
    let short = min(original.width, original.height)
    guard let height, short > 0, CGFloat(height) < short else {
      return CGSize(width: Self.even(original.width), height: Self.even(original.height))
    }
    let scale = CGFloat(height) / short
    return CGSize(
      width: Self.even(original.width * scale), height: Self.even(original.height * scale))
  }

  private static func even(_ length: CGFloat) -> CGFloat {
    max(2, (length / 2).rounded() * 2)
  }

  /// The bits a second of the picture, for an original of `size` at `frameRate`.
  public func bitRate(of original: CGSize, frameRate: Double) -> Int {
    let size = size(of: original)
    let rate = frameRate.isFinite && frameRate > 0 ? min(frameRate, 60) : 30
    return max(200_000, Int(size.width * size.height * rate * quality.bitsPerPoint))
  }

  /// About how many bytes the file is, for a video that lasts `duration` seconds.
  public func bytes(of original: CGSize, frameRate: Double, duration: Double) -> Int64 {
    let bits = Double(bitRate(of: original, frameRate: frameRate) + Self.soundBitRate)
    return duration.isFinite ? Int64(bits * max(0, duration) / 8) : 0
  }
}

/// Makes a video with its subtitles drawn in the picture.
public enum SubtitleExporter {
  /// What turns each picture of a video into the same one with its subtitle. Given to a
  /// player, it shows the subtitles; given to an export, it writes them.
  ///
  /// With `landscape`, an upright video is made a wide one, as high as it is: the renderer
  /// puts it whole in the middle, over itself blurred.
  public static func composition(
    for asset: AVAsset, renderer: SubtitleRenderer, landscape: Bool = false
  ) async throws -> AVVideoComposition {
    guard let track = try await asset.loadTracks(withMediaType: .video).first else {
      throw SubtitleExportError.noPicture
    }
    let composition = try await AVMutableVideoComposition.videoComposition(with: asset) {
      request in
      request.finish(
        with: renderer.image(
          over: request.sourceImage, at: request.compositionTime.seconds,
          in: request.renderSize),
        context: nil)
    }
    let size = composition.renderSize
    if landscape, size.height > size.width {
      composition.renderSize = CGSize(
        width: (size.height * 16 / 9 / 2).rounded() * 2, height: size.height)
    }
    // A video that does not say what its colors are is taken for an ordinary one. Left
    // unsaid, a picture with a subtitle and one without are not shown in the same colors.
    let says = try await track.load(.formatDescriptions).contains {
      $0.extensions[.colorPrimaries] != nil
    }
    if !says {
      composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
      composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
      composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
    }
    return composition
  }

  /// Writes the video to `url` as an MP4 file with its sound, as large and as heavy as
  /// `options` say, and ending with `credit` when there is one. `progress` is told how far it is, from 0 to 1. Cancelling the task stops
  /// it and leaves no file.
  public static func export(
    _ asset: AVAsset, subtitles: SubtitleDocument,
    options: SubtitleExportOptions = SubtitleExportOptions(), credit: SubtitleCredit? = nil,
    to url: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }
  ) async throws {
    let composition = try await composition(
      for: asset, renderer: SubtitleRenderer(subtitles),
      landscape: subtitles.picture.fillsLandscape)
    let whole = composition.renderSize
    // A smaller video is drawn small from the start: less to draw, and nothing to shrink.
    let size = options.size(of: whole)
    if let smaller = composition.mutableCopy() as? AVMutableVideoComposition, size != whole {
      smaller.renderSize = size
      return try await write(
        asset, with: smaller, of: whole, options: options, credit: credit, to: url,
        progress: progress)
    }
    try await write(
      asset, with: composition, of: whole, options: options, credit: credit, to: url,
      progress: progress)
  }

  /// Reads the video through `composition` and writes it. `whole` is the size of its picture
  /// before it was asked smaller.
  private static func write(
    _ asset: AVAsset, with composition: AVVideoComposition, of whole: CGSize,
    options: SubtitleExportOptions, credit: SubtitleCredit?, to url: URL,
    progress: @escaping @Sendable (Double) -> Void
  ) async throws {
    let size = composition.renderSize
    let picture = try await asset.loadTracks(withMediaType: .video)
    let sound = try await asset.loadTracks(withMediaType: .audio).first
    let duration = try await asset.load(.duration).seconds
    let frameRate = Double(try await picture.first?.load(.nominalFrameRate) ?? 30)

    // Never over the video it is made from, whatever the path that leads to it: it is still
    // being read.
    if let source = (asset as? AVURLAsset)?.url, isSameFile(source, url) {
      throw SubtitleExportError.cannotExport(
        reason: "it cannot be written over the video it is made from.")
    }
    // Written beside where it goes, and put there only once it is whole: a file that was
    // there is kept if the export fails or is cancelled.
    let files = FileManager.default
    let folder: URL
    do {
      folder = try files.url(
        for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
    } catch {
      throw SubtitleExportError.cannotExport(reason: error.localizedDescription)
    }
    defer { try? files.removeItem(at: folder) }
    let destination = url
    let url = folder.appendingPathComponent(destination.lastPathComponent)

    do {
      let reader = try AVAssetReader(asset: asset)
      let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
      writer.shouldOptimizeForNetworkUse = true

      // The pictures, each with its subtitle, written smaller when asked.
      let pictures = AVAssetReaderVideoCompositionOutput(
        videoTracks: picture,
        videoSettings: [
          kCVPixelBufferPixelFormatTypeKey as String:
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
      pictures.videoComposition = composition
      var settings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
        AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
        AVVideoCompressionPropertiesKey: [
          AVVideoAverageBitRateKey: options.bitRate(of: whole, frameRate: frameRate),
          AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
          AVVideoExpectedSourceFrameRateKey: frameRate,
        ] as [String: Any],
      ]
      if let primaries = composition.colorPrimaries,
        let transfer = composition.colorTransferFunction, let matrix = composition.colorYCbCrMatrix
      {
        settings[AVVideoColorPropertiesKey] = [
          AVVideoColorPrimariesKey: primaries, AVVideoTransferFunctionKey: transfer,
          AVVideoYCbCrMatrixKey: matrix,
        ]
      }
      let written = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
      guard reader.canAdd(pictures), writer.canAdd(written) else {
        throw SubtitleExportError.cannotExport(reason: "this video cannot be read.")
      }
      reader.add(pictures)
      writer.add(written)

      // The sound goes as it is when an MP4 file can hold it, and is written again if not.
      var heard: (AVAssetReaderOutput, AVAssetWriterInput)?
      if let sound {
        let format = try await sound.load(.formatDescriptions).first
        let fits = format?.mediaSubType == .mpeg4AAC
        let output = AVAssetReaderTrackOutput(
          track: sound,
          // Written again, the sound is read as the two channels that are written.
          outputSettings: fits
            ? nil : [AVFormatIDKey: kAudioFormatLinearPCM, AVNumberOfChannelsKey: 2])
        let input = AVAssetWriterInput(
          mediaType: .audio,
          outputSettings: fits
            ? nil
            : [
              AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 2,
              AVSampleRateKey: 48_000,
              AVEncoderBitRateKey: SubtitleExportOptions.soundBitRate,
            ], sourceFormatHint: fits ? format : nil)
        if reader.canAdd(output), writer.canAdd(input) {
          reader.add(output)
          writer.add(input)
          heard = (output, input)
        }
      }

      guard reader.startReading(), writer.startWriting() else {
        throw reader.error ?? writer.error
          ?? SubtitleExportError.cannotExport(reason: "this video cannot be read.")
      }
      writer.startSession(atSourceTime: .zero)

      // Both are read from other threads, which a reader allows once it has started.
      nonisolated(unsafe) let stopped = reader
      await withTaskCancellationHandler {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
          let left = Countdown(heard == nil ? 1 : 2) { done.resume() }
          let length = duration + (credit?.duration ?? 0)
          // The credit follows the last picture, unless the video was not read to its end.
          let ending = credit.map { credit in
            { @Sendable (last: CMSampleBuffer) -> (() -> CMSampleBuffer?)? in
              stopped.status == .failed || stopped.status == .cancelled
                ? nil : creditPictures(of: credit, after: last, frameRate: frameRate)
            }
          }
          move(
            pictures, to: written, on: DispatchQueue(label: "tympan.export.picture"),
            then: ending
          ) {
            if length > 0 { progress(min(1, max(0, $0.seconds / length))) }
          } done: {
            left.one()
          }
          if let heard {
            move(heard.0, to: heard.1, on: DispatchQueue(label: "tympan.export.sound")) { _ in
            } done: {
              left.one()
            }
          }
        }
      } onCancel: {
        stopped.cancelReading()
      }

      if Task.isCancelled {
        writer.cancelWriting()
        throw CancellationError()
      }
      if reader.status == .failed {
        writer.cancelWriting()
        throw reader.error ?? SubtitleExportError.cannotExport(reason: "it cannot be read.")
      }
      if writer.status == .writing { await writer.finishWriting() }
      if writer.status != .completed {
        writer.cancelWriting()
        throw writer.error ?? SubtitleExportError.cannotExport(reason: "it cannot be written.")
      }
      if files.fileExists(atPath: destination.path) {
        _ = try files.replaceItemAt(destination, withItemAt: url)
      } else {
        try files.moveItem(at: url, to: destination)
      }
      progress(1)
    } catch {
      if Task.isCancelled || error is CancellationError { throw CancellationError() }
      if let error = error as? SubtitleExportError { throw error }
      throw SubtitleExportError.cannotExport(reason: error.localizedDescription)
    }
  }

  /// True when two locations are one file, however each is written: another case, another
  /// form of an accent, a link on the way.
  public static func isSameFile(_ one: URL, _ other: URL) -> Bool {
    let identity = { (url: URL) in
      // A link is followed: its own identity is not the one of the file it leads to.
      (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileResourceIdentifierKey]))?
        .fileResourceIdentifier
    }
    if let first = identity(one), let second = identity(other) { return first.isEqual(second) }
    return one.standardizedFileURL.resolvingSymlinksInPath()
      == other.standardizedFileURL.resolvingSymlinksInPath()
  }

  /// Passes everything a reader gives to a writer, as fast as the writer takes it, and says
  /// when nothing is left. `then` is given the last thing passed, and may answer with what
  /// makes more to write after it, one at a time until nil.
  private static func move(
    _ output: AVAssetReaderOutput, to input: AVAssetWriterInput, on queue: DispatchQueue,
    then: (@Sendable (CMSampleBuffer) -> (() -> CMSampleBuffer?)?)? = nil,
    each: @escaping @Sendable (CMTime) -> Void, done: @escaping @Sendable () -> Void
  ) {
    nonisolated(unsafe) let output = output
    nonisolated(unsafe) let input = input
    // Only this queue touches them, one call at a time.
    nonisolated(unsafe) var last: CMSampleBuffer?
    nonisolated(unsafe) var more: (() -> CMSampleBuffer?)?
    nonisolated(unsafe) var isReading = true
    input.requestMediaDataWhenReady(on: queue) {
      while input.isReadyForMoreMediaData {
        var sample: CMSampleBuffer?
        if isReading {
          sample = output.copyNextSampleBuffer()
          if sample == nil {
            // The end of what is read, or a failure that the reader tells afterwards.
            isReading = false
            if let last, let then { more = then(last) }
          }
        }
        if !isReading { sample = more?() }
        guard let sample, input.append(sample) else {
          input.markAsFinished()
          done()
          return
        }
        if isReading { last = sample }
        each(sample.presentationTimeStamp)
      }
    }
  }

  /// What makes the pictures of the credit, one at each call, to follow `last`: the same
  /// size, the same kind of picture, the same colors.
  private static func creditPictures(
    of credit: SubtitleCredit, after last: CMSampleBuffer, frameRate: Double
  ) -> (() -> CMSampleBuffer?)? {
    guard let ended = last.imageBuffer else { return nil }
    let size = CGSize(width: CVPixelBufferGetWidth(ended), height: CVPixelBufferGetHeight(ended))
    let rate = frameRate.isFinite && frameRate >= 1 ? min(frameRate, 60) : 30
    let step = CMTime(value: 1000, timescale: CMTimeScale((rate * 1000).rounded()))
    let shown = last.duration.isValid && last.duration.seconds > 0 ? last.duration : step
    let start = last.presentationTimeStamp + shown
    let count = Int((credit.duration * rate).rounded())
    let card = credit.card(in: size)
    let over = CIImage(cvPixelBuffer: ended)
    let context = CIContext()
    let colors = CVBufferCopyAttachments(ended, .shouldPropagate)
    let space = CGColorSpace(name: CGColorSpace.itur_709)
    var index = 0
    return {
      guard index < count else { return nil }
      defer { index += 1 }
      var made: CVPixelBuffer?
      CVPixelBufferCreate(
        nil, Int(size.width), Int(size.height), CVPixelBufferGetPixelFormatType(ended),
        [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &made)
      guard let made else { return nil }
      if let colors { CVBufferSetAttachments(made, colors, .shouldPropagate) }
      context.render(
        credit.image(at: Double(index) / rate, card: card, over: over, in: size), to: made,
        bounds: CGRect(origin: .zero, size: size), colorSpace: space)
      var format: CMVideoFormatDescription?
      CMVideoFormatDescriptionCreateForImageBuffer(
        allocator: nil, imageBuffer: made, formatDescriptionOut: &format)
      guard let format else { return nil }
      var timing = CMSampleTimingInfo(
        duration: step,
        presentationTimeStamp: start + CMTimeMultiply(step, multiplier: Int32(index)),
        decodeTimeStamp: .invalid)
      var sample: CMSampleBuffer?
      CMSampleBufferCreateReadyWithImageBuffer(
        allocator: nil, imageBuffer: made, formatDescription: format, sampleTiming: &timing,
        sampleBufferOut: &sample)
      return sample
    }
  }

  /// Calls `end` once it was told `count` times that something is over.
  private final class Countdown: @unchecked Sendable {
    private let lock = NSLock()
    private var left: Int
    private let end: @Sendable () -> Void

    init(_ count: Int, end: @escaping @Sendable () -> Void) {
      left = count
      self.end = end
    }

    func one() {
      let isOver = lock.withLock {
        left -= 1
        return left == 0
      }
      if isOver { end() }
    }
  }
}
