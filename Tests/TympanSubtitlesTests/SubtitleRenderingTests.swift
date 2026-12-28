import AVFoundation
import CoreImage
import Foundation
import Testing
import TympanCore

@testable import TympanSubtitles

@Suite struct SubtitleRenderingTests {
  private let size = CGSize(width: 320, height: 180)

  /// The color of one point of a picture, from its top left corner, each part from 0 to 255.
  private func color(of image: CIImage, x: Int, y: Int) -> [UInt8] {
    var pixel = [UInt8](repeating: 0, count: 4)
    CIContext().render(
      image, toBitmap: &pixel, rowBytes: 4,
      bounds: CGRect(x: x, y: Int(image.extent.height) - 1 - y, width: 1, height: 1),
      format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    return pixel
  }

  private var grey: CIImage {
    CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(
      to: CGRect(origin: .zero, size: size))
  }

  /// A white band at the bottom, with black text.
  private var band: SubtitleDocument {
    var document = SubtitleDocument(cues: [SubtitleCue(text: "Hello", start: 1, end: 2)])
    document.style.background = .band
    document.style.backgroundColor = .white
    document.style.backgroundOpacity = 1
    document.style.textColor = .black
    document.style.fontSize = 0.2
    document.style.y = 1
    return document
  }

  @Test func theSubtitleIsDrawnWhileItLastsAndNowhereElse() {
    let renderer = SubtitleRenderer(band)

    let during = renderer.image(over: grey, at: 1.5)
    #expect(during.extent == grey.extent)
    // The band is white at its left end, and the picture above it is untouched.
    #expect(color(of: during, x: 3, y: 170).allSatisfy { $0 > 240 })
    #expect(color(of: during, x: 160, y: 20)[0] < 140)
    // Somewhere in the middle of the band, the letters are dark.
    let darkest = (100..<220).map { color(of: during, x: $0, y: 158)[0] }.min() ?? 255
    #expect(darkest < 80)

    let after = renderer.image(over: grey, at: 2.5)
    #expect(color(of: after, x: 3, y: 170)[0] < 140)
  }

  @Test func thePictureIsAdjustedUnderTheSubtitlesAndBetweenThem() {
    var document = band
    document.picture.brightness = 1
    let renderer = SubtitleRenderer(document)
    // Brighter with a subtitle and without one; the band keeps its own white.
    let during = renderer.image(over: grey, at: 1.5)
    #expect(color(of: during, x: 160, y: 20)[0] > 160)
    #expect(color(of: during, x: 3, y: 170).allSatisfy { $0 > 240 })
    #expect(color(of: renderer.image(over: grey, at: 5), x: 160, y: 20)[0] > 160)

    document.picture = PictureAdjustment()
    document.picture.saturation = -1
    let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: grey.extent)
    let gray = color(of: SubtitleRenderer(document).image(over: red, at: 5), x: 160, y: 20)
    #expect(abs(Int(gray[0]) - Int(gray[1])) < 3 && abs(Int(gray[1]) - Int(gray[2])) < 3)

    // Warmer is more red than blue, colder the other way.
    document.picture = PictureAdjustment()
    document.picture.warmth = 1
    let warm = color(of: SubtitleRenderer(document).image(over: grey, at: 5), x: 160, y: 20)
    #expect(warm[0] > warm[2] + 10)
    document.picture.warmth = -1
    let cold = color(of: SubtitleRenderer(document).image(over: grey, at: 5), x: 160, y: 20)
    #expect(cold[2] > cold[0] + 10)

    // The dark parts are made lighter without the light ones, and the other way round.
    let shade = { (level: CGFloat) in
      CIImage(color: CIColor(red: level, green: level, blue: level)).cropped(to: grey.extent)
    }
    let level = { (adjustment: PictureAdjustment, light: CGFloat) -> Int in
      var document = SubtitleDocument(cues: [])
      document.picture = adjustment
      return Int(
        color(of: SubtitleRenderer(document).image(over: shade(light), at: 5), x: 9, y: 9)[0])
    }
    var lifted = PictureAdjustment()
    lifted.shadows = 1
    #expect(level(lifted, 0.2) > level(PictureAdjustment(), 0.2) + 10)
    #expect(abs(level(lifted, 0.9) - level(PictureAdjustment(), 0.9)) < 6)
    var dimmed = PictureAdjustment()
    dimmed.highlights = -1
    #expect(level(dimmed, 0.8) < level(PictureAdjustment(), 0.8) - 10)
    #expect(abs(level(dimmed, 0.1) - level(PictureAdjustment(), 0.1)) < 6)
  }

  @Test func anUprightPictureIsPutWholeInAWideOneOverItselfBlurred() {
    // Upright, red at the left and blue at the right.
    let upright = CGRect(x: 0, y: 0, width: 90, height: 160)
    let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(
      to: CGRect(x: 0, y: 0, width: 45, height: 160))
    let picture = red.composited(
      over: CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: upright))
    let canvas = CGSize(width: 284, height: 160)
    let wide = SubtitleRenderer(SubtitleDocument(cues: [])).image(over: picture, at: 0, in: canvas)
    #expect(wide.extent == CGRect(origin: .zero, size: canvas))
    // Whole in the middle, in its own colors.
    #expect(color(of: wide, x: 110, y: 80)[0] > 240)
    #expect(color(of: wide, x: 175, y: 80)[2] > 240)
    // The sides are filled with the picture made larger, darker.
    let left = color(of: wide, x: 20, y: 80)
    #expect(left[0] > 100 && left[0] < 220 && left[2] < 60)
    // In its own shape the picture is left as it is.
    let same = SubtitleRenderer(SubtitleDocument(cues: [])).image(
      over: picture, at: 0, in: upright.size)
    #expect(same.extent == upright)
  }

  @Test func aBandHasNoRoundedCorners() {
    var rounded = band
    // The rounding set for a box does not follow to the band.
    rounded.style.cornerRadius = 1
    let image = SubtitleRenderer(rounded).image(over: grey, at: 1.5)
    #expect(color(of: image, x: 0, y: 179).allSatisfy { $0 > 240 })
    #expect(color(of: image, x: 319, y: 179).allSatisfy { $0 > 240 })

    rounded.style.background = .box
    rounded.style.x = 0
    let box = SubtitleRenderer(rounded).image(over: grey, at: 1.5)
    #expect(color(of: box, x: 0, y: 179)[0] < 140)
  }

  @Test func theNextPictureShowsWhatWasChanged() {
    let renderer = SubtitleRenderer(band)
    var moved = band
    moved.style.y = 0
    renderer.update(moved)

    let image = renderer.image(over: grey, at: 1.5)
    #expect(color(of: image, x: 3, y: 10).allSatisfy { $0 > 240 })
    #expect(color(of: image, x: 3, y: 170)[0] < 140)
  }

  @Test func theBackgroundStaysInThePictureWhereverItIsPut() {
    var style = SubtitleStyle()
    let frame = CGRect(origin: .zero, size: size)
    for (x, y) in [(0.0, 0.0), (1.0, 1.0), (0.5, 0.92), (-3.0, 7.0)] {
      style.x = x
      style.y = y
      let box = SubtitleRenderer.box(for: CGSize(width: 100, height: 20), style: style, in: frame)
      #expect(frame.contains(box))
    }
    style.x = 1
    style.y = 1
    let corner = SubtitleRenderer.box(for: CGSize(width: 100, height: 20), style: style, in: frame)
    // A picture is drawn from its bottom up: the bottom is 0.
    #expect(corner.maxX == 320)
    #expect(corner.minY == 0)
  }

  /// A second of grey video, ten pictures of it.
  private func video(at url: URL) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width),
        AVVideoHeightKey: Int(size.height),
      ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: Int(size.width),
        kCVPixelBufferHeightKey as String: Int(size.height),
      ])
    writer.add(input)
    #expect(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    for index in 0..<10 {
      while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
      var buffer: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, try #require(adaptor.pixelBufferPool), &buffer)
      let picture = try #require(buffer)
      CVPixelBufferLockBaseAddress(picture, [])
      memset(
        CVPixelBufferGetBaseAddress(picture), 128,
        CVPixelBufferGetBytesPerRow(picture) * CVPixelBufferGetHeight(picture))
      CVPixelBufferUnlockBaseAddress(picture, [])
      #expect(
        adaptor.append(picture, withPresentationTime: CMTime(value: Int64(index), timescale: 10)))
    }
    input.markAsFinished()
    await writer.finishWriting()
    #expect(writer.status == .completed)
  }

  @Test func theExportedVideoHasItsSubtitlesInThePicture() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
      "tympan-subtitles-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = folder.appendingPathComponent("source.mp4")
    let result = folder.appendingPathComponent("result.mp4")
    try await video(at: source)

    var document = band
    document.cues = [SubtitleCue(text: "Hello", start: 0, end: 0.5)]
    try await SubtitleExporter.export(AVURLAsset(url: source), subtitles: document, to: result)

    let exported = AVURLAsset(url: result)
    let track = try #require(try await exported.loadTracks(withMediaType: .video).first)
    #expect(try await track.load(.naturalSize) == size)
    let generator = AVAssetImageGenerator(asset: exported)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let during = CIImage(
      cgImage: try await generator.image(at: CMTime(value: 2, timescale: 10)).image)
    let after = CIImage(
      cgImage: try await generator.image(at: CMTime(value: 8, timescale: 10)).image)
    #expect(color(of: during, x: 3, y: 170).allSatisfy { $0 > 215 })
    #expect(color(of: during, x: 160, y: 20)[0] < 150)
    #expect(color(of: after, x: 3, y: 170)[0] < 150)
  }

  @Test func theVideoIsExportedSmallerWhenAsked() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
      "tympan-subtitles-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = folder.appendingPathComponent("source.mp4")
    let result = folder.appendingPathComponent("result.mp4")
    try await video(at: source)

    var document = band
    document.cues = [SubtitleCue(text: "Hello", start: 0, end: 0.5)]
    try await SubtitleExporter.export(
      AVURLAsset(url: source), subtitles: document,
      options: SubtitleExportOptions(height: 90, quality: .low), to: result)

    let exported = AVURLAsset(url: result)
    let track = try #require(try await exported.loadTracks(withMediaType: .video).first)
    #expect(try await track.load(.naturalSize) == CGSize(width: 160, height: 90))
    #expect(abs(try await exported.load(.duration).seconds - 1) < 0.15)
  }

  @Test func theExportedVideoEndsWithItsCredit() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
      "tympan-subtitles-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = folder.appendingPathComponent("source.mp4")
    let result = folder.appendingPathComponent("result.mp4")
    try await video(at: source)

    var credit = SubtitleCredit(logo: nil)
    credit.duration = 3
    try await SubtitleExporter.export(
      AVURLAsset(url: source), subtitles: band, credit: credit, to: result)

    let exported = AVURLAsset(url: result)
    // A second of video, and three of credit after it.
    #expect(abs(try await exported.load(.duration).seconds - 4) < 0.15)
    let generator = AVAssetImageGenerator(asset: exported)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let end = CIImage(
      cgImage: try await generator.image(at: CMTime(value: 30, timescale: 10)).image)
    // The dark of the credit in a corner, where the video was grey, and its title in white.
    #expect(color(of: end, x: 5, y: 5)[1] < 60)
    var lightest: UInt8 = 0
    for x in stride(from: 100, to: 220, by: 5) {
      for y in stride(from: 70, to: 110, by: 4) {
        lightest = max(lightest, color(of: end, x: x, y: y)[1])
      }
    }
    #expect(lightest > 150)
    // It ends in black.
    let last = CIImage(
      cgImage: try await generator.image(at: CMTime(value: 39, timescale: 10)).image)
    #expect(color(of: last, x: 160, y: 90).prefix(3).allSatisfy { $0 < 30 })
  }

  @Test func anExportNeverWritesOverItsVideoAndKeepsWhatWasThereUntilItIsWhole() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
      "tympan-subtitles-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = folder.appendingPathComponent("source.mp4")
    try await video(at: source)
    let length = try #require(
      try FileManager.default.attributesOfItem(atPath: source.path)[.size] as? Int)

    // The video itself, reached by a link: refused, and left as it was.
    let link = folder.appendingPathComponent("link.mp4")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
    #expect(SubtitleExporter.isSameFile(source, link))
    await #expect(throws: SubtitleExportError.self) {
      try await SubtitleExporter.export(AVURLAsset(url: source), subtitles: band, to: link)
    }
    #expect(
      try FileManager.default.attributesOfItem(atPath: source.path)[.size] as? Int == length)

    // A file that was there is still there when the export fails...
    let result = folder.appendingPathComponent("result.mp4")
    try Data("kept".utf8).write(to: result)
    let sound = folder.appendingPathComponent("sound.m4a")
    try Data("not a video".utf8).write(to: sound)
    await #expect(throws: (any Error).self) {
      try await SubtitleExporter.export(AVURLAsset(url: sound), subtitles: band, to: result)
    }
    #expect(try Data(contentsOf: result) == Data("kept".utf8))
    // ...and gives way to the video once it is whole.
    try await SubtitleExporter.export(AVURLAsset(url: source), subtitles: band, to: result)
    #expect(try await AVURLAsset(url: result).loadTracks(withMediaType: .video).count == 1)
    #expect(!SubtitleExporter.isSameFile(source, result))
  }

  @Test func aLookThatWasDamagedIsStillDrawn() {
    var document = band
    document.style.fontSize = 1e300
    document.style.outline = 1e300
    document.style.padding = 1e300
    document.style.backgroundBlur = 1e300
    let drawn = SubtitleRenderer(document).image(over: grey, at: 1.5)
    #expect(drawn.extent == grey.extent)
    #expect(SubtitleRenderer(document).movable(at: 1.5, in: size) != nil)
  }

  @Test func theSizesOfAnExportKeepTheShapeOfThePicture() {
    let wide = CGSize(width: 1920, height: 1080)
    #expect(SubtitleExportOptions.heights(under: wide) == [720, 480])
    #expect(SubtitleExportOptions().size(of: wide) == wide)
    #expect(SubtitleExportOptions(height: 720).size(of: wide) == CGSize(width: 1280, height: 720))
    // Never larger than the original, and the short side of an upright video counts.
    #expect(SubtitleExportOptions(height: 2160).size(of: wide) == wide)
    let upright = CGSize(width: 1080, height: 1920)
    #expect(
      SubtitleExportOptions(height: 720).size(of: upright) == CGSize(width: 720, height: 1280))
    // Lower quality, lighter file.
    let high = SubtitleExportOptions(quality: .high).bytes(of: wide, frameRate: 30, duration: 60)
    let low = SubtitleExportOptions(quality: .low).bytes(of: wide, frameRate: 30, duration: 60)
    #expect(low < high / 2)
  }

  @Test func aFileWithoutAPictureIsRefused() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
      "tympan-subtitles-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let sound = folder.appendingPathComponent("sound.wav")
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600))
    buffer.frameLength = 1600
    try AVAudioFile(forWriting: sound, settings: format.settings).write(from: buffer)

    await #expect(throws: SubtitleExportError.noPicture) {
      try await SubtitleExporter.export(
        AVURLAsset(url: sound), subtitles: band,
        to: folder.appendingPathComponent("result.mp4"))
    }
  }
}
