@preconcurrency import AVFoundation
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

/// Makes a video with its subtitles drawn in the picture.
public enum SubtitleExporter {
  /// What turns each picture of a video into the same one with its subtitle. Given to a
  /// player, it shows the subtitles; given to an export, it writes them.
  public static func composition(for asset: AVAsset, renderer: SubtitleRenderer) async throws
    -> AVVideoComposition
  {
    guard try await !asset.loadTracks(withMediaType: .video).isEmpty else {
      throw SubtitleExportError.noPicture
    }
    return try await AVMutableVideoComposition.videoComposition(with: asset) { request in
      request.finish(
        with: renderer.image(over: request.sourceImage, at: request.compositionTime.seconds),
        context: nil)
    }
  }

  /// Writes the video to `url` as an MP4 file, at the size of the original and with its
  /// sound. `progress` is told how far it is, from 0 to 1. Cancelling the task stops it and
  /// leaves no file.
  public static func export(
    _ asset: AVAsset, subtitles: SubtitleDocument, to url: URL,
    progress: @escaping @Sendable (Double) -> Void = { _ in }
  ) async throws {
    let composition = try await composition(
      for: asset, renderer: SubtitleRenderer(subtitles))
    guard
      let session = AVAssetExportSession(
        asset: asset, presetName: AVAssetExportPresetHighestQuality)
    else { throw SubtitleExportError.cannotExport(reason: "this video cannot be read.") }
    session.videoComposition = composition

    // An export does not write over a file.
    try? FileManager.default.removeItem(at: url)
    // The session is watched from one task and run from this one, which it allows.
    nonisolated(unsafe) let watched = session
    let watching = Task {
      for await state in watched.states(updateInterval: 0.2) {
        if case .exporting(let done) = state { progress(done.fractionCompleted) }
      }
    }
    defer { watching.cancel() }
    do {
      try await session.export(to: url, as: .mp4)
    } catch {
      try? FileManager.default.removeItem(at: url)
      if Task.isCancelled || error is CancellationError { throw CancellationError() }
      throw SubtitleExportError.cannotExport(reason: error.localizedDescription)
    }
  }
}
