import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import Foundation
import TympanCore

/// Draws the subtitles of a video on its pictures.
///
/// The editor and the export both go through it, so the video that comes out is the one that
/// was shown. It is called for every picture, from the thread that makes the video, while the
/// editor changes the subtitles from its own: the lock keeps the two apart.
public final class SubtitleRenderer: @unchecked Sendable {
  private let lock = NSLock()
  private var document: SubtitleDocument
  /// The text drawn last: a subtitle stays for dozens of pictures.
  private var drawn: (key: TextKey, text: DrawnText)?

  private struct TextKey: Equatable {
    var text: String
    var style: SubtitleStyle
    var size: CGSize
  }

  private struct DrawnText {
    var image: CIImage
    /// The room the lines take, without the margin left around them for the outline.
    var size: CGSize
    var margin: CGFloat
  }

  public init(_ document: SubtitleDocument) {
    self.document = document
  }

  /// Takes the subtitles as they are now: the next picture shows them.
  public func update(_ document: SubtitleDocument) {
    lock.withLock { self.document = document }
  }

  /// The picture with the subtitle of `time` on it, of the size of `canvas`. In a canvas of
  /// another shape, the picture is first put whole in its middle, over itself blurred.
  public func image(over source: CIImage, at time: Double, in canvas: CGSize? = nil) -> CIImage {
    let document = lock.withLock { self.document }
    guard !source.extent.isInfinite, !source.extent.isEmpty else { return source }
    var picture = Self.adjusted(source, by: document.picture)
    if let canvas, canvas.width > 1, canvas.height > 1,
      abs(canvas.width - source.extent.width) > 1 || abs(canvas.height - source.extent.height) > 1
    {
      let sameShape =
        abs(canvas.width / canvas.height - source.extent.width / source.extent.height) < 0.01
      picture = sameShape ? Self.sized(picture, to: canvas) : Self.framed(picture, in: canvas)
    }
    let frame = picture.extent
    guard let cue = document.cue(at: time) else { return Self.drawn(picture) }
    let written = document.written(cue)
    guard !written.isEmpty else { return Self.drawn(picture) }

    // The look of this subtitle: the one of all of them, in the color of who talks.
    var style = document.style
    style.textColor = document.textColor(of: cue)
    let text = text(written, style: style, in: frame.size)
    let box = Self.box(for: text.size, style: style, in: frame)
    var result = picture

    if style.background != .none {
      // A band runs from one edge of the picture to the other: it has no corners to round.
      let radius =
        style.background == .band
        ? 0 : min(box.width, box.height) / 2 * min(max(style.cornerRadius, 0), 1)
      let sigma = min(max(style.backgroundBlur, 0), 1) * frame.height * 0.03
      if sigma > 0.5 {
        // Only what is behind the background is blurred, with enough around it to blur from.
        let around = box.insetBy(dx: -3 * sigma, dy: -3 * sigma).intersection(frame)
        let blurred = picture.cropped(to: around).clampedToExtent()
          .applyingGaussianBlur(sigma: sigma).cropped(to: box)
        let mask = Self.roundedRectangle(box, radius: radius, color: .white)
        result = blurred.applyingFilter(
          "CIBlendWithMask",
          parameters: [kCIInputBackgroundImageKey: result, kCIInputMaskImageKey: mask])
      }
      let opacity = min(max(style.backgroundOpacity, 0), 1)
      if opacity > 0 {
        let color = CIColor(
          red: style.backgroundColor.red, green: style.backgroundColor.green,
          blue: style.backgroundColor.blue, alpha: opacity)
        result = Self.roundedRectangle(box, radius: radius, color: color).composited(over: result)
      }
    }

    let padding = Self.padding(style, in: frame)
    // In a band the text keeps its own place from left to right.
    let left =
      style.background == .band
      ? frame.minX + Self.fraction(style.x) * (frame.width - text.size.width - 2 * padding)
        + padding
      : box.minX + padding
    let placed = text.image.transformed(
      by: CGAffineTransform(
        translationX: (left - text.margin).rounded(),
        y: (box.minY + padding - text.margin).rounded()))
    return placed.composited(over: result).cropped(to: frame)
  }

  /// The picture brighter or darker, with more or less contrast and color. The subtitles are
  /// drawn over it afterwards and keep their own colors.
  private static func adjusted(_ picture: CIImage, by adjustment: PictureAdjustment) -> CIImage {
    guard !adjustment.keepsColors else { return picture }
    let amount = { (value: Double) in min(max(value, -1), 1) }
    var result = picture
    if adjustment.highlights != 0 || adjustment.shadows != 0 {
      // A curve that moves the dark quarter and the light quarter, and leaves the ends.
      let curve = CIFilter.toneCurve()
      curve.inputImage = result
      curve.point0 = CGPoint(x: 0, y: 0)
      curve.point1 = CGPoint(x: 0.25, y: 0.25 + amount(adjustment.shadows) * 0.15)
      curve.point2 = CGPoint(x: 0.5, y: 0.5)
      curve.point3 = CGPoint(x: 0.75, y: 0.75 + amount(adjustment.highlights) * 0.15)
      curve.point4 = CGPoint(x: 1, y: 1)
      result = curve.outputImage ?? result
    }
    if adjustment.warmth != 0 {
      let white = CIFilter.temperatureAndTint()
      white.inputImage = result
      white.neutral = CIVector(x: 6500, y: 0)
      white.targetNeutral = CIVector(x: 6500 - amount(adjustment.warmth) * 2500, y: 0)
      result = white.outputImage ?? result
    }
    if adjustment.brightness != 0 || adjustment.contrast != 0 || adjustment.saturation != 0 {
      let filter = CIFilter.colorControls()
      filter.inputImage = result
      filter.brightness = Float(amount(adjustment.brightness) * 0.25)
      filter.contrast = Float(1 + amount(adjustment.contrast) * 0.5)
      filter.saturation = Float(1 + amount(adjustment.saturation))
      result = filter.outputImage ?? result
    }
    return result.cropped(to: picture.extent)
  }

  /// The picture at another size, in the same shape.
  static func sized(_ picture: CIImage, to canvas: CGSize) -> CIImage {
    let source = picture.extent
    return picture.transformed(
      by: CGAffineTransform(translationX: -source.minX, y: -source.minY)
        .concatenating(
          CGAffineTransform(
            scaleX: canvas.width / source.width, y: canvas.height / source.height))
    ).cropped(to: CGRect(origin: .zero, size: canvas))
  }

  /// The picture whole in the middle of a canvas of another shape, over itself made large
  /// enough to fill the canvas, blurred and darkened.
  static func framed(_ picture: CIImage, in canvas: CGSize) -> CIImage {
    let whole = CGRect(origin: .zero, size: canvas)
    let source = picture.extent
    let placed = { (image: CIImage, scale: CGFloat) -> CIImage in
      image.transformed(
        by: CGAffineTransform(translationX: -source.minX, y: -source.minY)
          .concatenating(CGAffineTransform(scaleX: scale, y: scale))
          .concatenating(
            CGAffineTransform(
              translationX: ((canvas.width - source.width * scale) / 2).rounded(),
              y: ((canvas.height - source.height * scale) / 2).rounded())))
    }
    let fill = max(canvas.width / source.width, canvas.height / source.height)
    let fit = min(canvas.width / source.width, canvas.height / source.height)
    // Blurred before it is made larger, which is the same picture for less work.
    let blurred = picture.clampedToExtent()
      .applyingGaussianBlur(sigma: canvas.height * 0.035 / fill).cropped(to: source)
    let shade = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.35)).cropped(to: whole)
    return placed(picture, fit)
      .composited(over: shade.composited(over: placed(blurred, fill)))
      .cropped(to: whole)
  }

  /// A picture without a subtitle, drawn all the same. Given back as it came, it is passed on
  /// untouched, while one with a subtitle is drawn again, which changes its colors a little:
  /// the whole video would flicker each time a subtitle comes or goes.
  private static func drawn(_ picture: CIImage) -> CIImage {
    let frame = picture.extent
    let nothing = CIImage(color: .clear).cropped(
      to: CGRect(x: frame.minX, y: frame.minY, width: 1, height: 1))
    return nothing.composited(over: picture)
  }

  /// The size of what moves when the subtitles are moved, in a picture of `size`: the text of
  /// the subtitle of `time` and the room around it. Nil when no subtitle is shown then.
  public func movable(at time: Double, in size: CGSize) -> CGSize? {
    let document = lock.withLock { self.document }
    guard let cue = document.cue(at: time) else { return nil }
    let written = document.written(cue)
    guard !written.isEmpty else { return nil }
    // The same look as the one drawn, so that the text drawn for the picture is reused.
    var style = document.style
    style.textColor = document.textColor(of: cue)
    let text = text(written, style: style, in: size)
    let padding = Self.padding(document.style, in: CGRect(origin: .zero, size: size))
    return CGSize(width: text.size.width + 2 * padding, height: text.size.height + 2 * padding)
  }

  /// Where the background of a text of this size goes in the picture.
  static func box(for text: CGSize, style: SubtitleStyle, in frame: CGRect) -> CGRect {
    let padding = padding(style, in: frame)
    let height = text.height + 2 * padding
    let width = style.background == .band ? frame.width : text.width + 2 * padding
    // At 0 the box touches the left or the top, at 1 the right or the bottom: it is always
    // whole in the picture. A picture is drawn from its bottom up.
    let x = frame.minX + fraction(style.x) * (frame.width - width)
    let top = fraction(style.y) * (frame.height - height)
    return CGRect(x: x, y: frame.maxY - top - height, width: width, height: height).integral
  }

  private static func fraction(_ value: Double) -> CGFloat { CGFloat(min(max(value, 0), 1)) }

  private static func padding(_ style: SubtitleStyle, in frame: CGRect) -> CGFloat {
    style.background == .none ? 0 : (min(max(style.padding, 0), 0.2) * frame.height).rounded()
  }

  private static func roundedRectangle(_ rect: CGRect, radius: CGFloat, color: CIColor)
    -> CIImage
  {
    let filter = CIFilter.roundedRectangleGenerator()
    filter.extent = rect
    filter.radius = Float(radius)
    filter.color = color
    return (filter.outputImage ?? CIImage(color: color)).cropped(to: rect)
  }

  // MARK: Text

  private func text(_ text: String, style: SubtitleStyle, in size: CGSize) -> DrawnText {
    let key = TextKey(text: text, style: style, size: size)
    if let drawn = lock.withLock({ self.drawn }), drawn.key == key { return drawn.text }
    let made = Self.draw(text, style: style, in: size)
    lock.withLock { drawn = (key, made) }
    return made
  }

  private static func font(_ style: SubtitleStyle, size: CGFloat) -> CTFont {
    let base: CTFont =
      style.fontFamily.isEmpty
      ? CTFontCreateUIFontForLanguage(.system, size, nil)
        ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
      : CTFontCreateWithFontDescriptor(
        CTFontDescriptorCreateWithAttributes(
          [kCTFontFamilyNameAttribute: style.fontFamily] as CFDictionary), size, nil)
    guard style.isBold else { return base }
    // A family without a bold face stays as it is.
    return CTFontCreateCopyWithSymbolicTraits(base, size, nil, .traitBold, .traitBold) ?? base
  }

  private static func draw(_ text: String, style: SubtitleStyle, in size: CGSize) -> DrawnText {
    // What is kept may have been damaged: letters higher than half the picture, or an
    // outline thicker than a twentieth of it, would ask for a drawing too large to make.
    let fontSize = max(4, min(max(style.fontSize, 0), 0.5) * size.height)
    let outline = min(max(style.outline, 0), 0.05) * size.height
    let font = font(style, size: fontSize)

    var alignment = CTTextAlignment.center
    let paragraph = withUnsafeBytes(of: &alignment) { bytes in
      CTParagraphStyleCreate(
        [
          CTParagraphStyleSetting(
            spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size,
            value: bytes.baseAddress!)
        ], 1)
    }
    let color = CGColor(
      srgbRed: style.textColor.red, green: style.textColor.green, blue: style.textColor.blue,
      alpha: 1)
    let filled: [CFString: Any] = [
      kCTFontAttributeName: font, kCTForegroundColorAttributeName: color,
      kCTParagraphStyleAttributeName: paragraph,
    ]
    var stroked = filled
    // A stroke is given in hundredths of the size of the letters, and half of it is hidden
    // under the letters drawn over it.
    stroked[kCTStrokeWidthAttributeName] = outline * 2 / fontSize * 100
    stroked[kCTStrokeColorAttributeName] = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)

    let fill = CTFramesetterCreateWithAttributedString(
      CFAttributedStringCreate(nil, text as CFString, filled as CFDictionary))
    let widest = max(fontSize, min(max(style.maxWidth, 0.1), 1) * size.width)
    let fitted = CTFramesetterSuggestFrameSizeWithConstraints(
      fill, CFRange(location: 0, length: 0), nil,
      CGSize(width: widest, height: .greatestFiniteMagnitude), nil)
    let lines = CGSize(width: ceil(fitted.width) + 1, height: ceil(fitted.height) + 1)
    let shadow = style.hasShadow ? fontSize * 0.3 : 0
    let margin = ceil(outline + shadow) + 2

    let room = CGSize(width: lines.width + 2 * margin, height: lines.height + 2 * margin)
    let (width, height) =
      room.width.isFinite && room.height.isFinite && room.width < 16_384 && room.height < 16_384
      ? (Int(room.width), Int(room.height)) : (0, 0)
    guard
      width > 0, height > 0,
      let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return DrawnText(image: CIImage.empty(), size: lines, margin: margin) }

    let path = CGPath(
      rect: CGRect(x: margin, y: margin, width: lines.width, height: lines.height),
      transform: nil)
    let whole = CFRange(location: 0, length: 0)
    context.setLineJoin(.round)
    if style.hasShadow {
      context.setShadow(
        offset: CGSize(width: 0, height: -fontSize * 0.06), blur: fontSize * 0.18,
        color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.75))
    }
    if outline > 0 {
      let stroke = CTFramesetterCreateWithAttributedString(
        CFAttributedStringCreate(nil, text as CFString, stroked as CFDictionary))
      CTFrameDraw(CTFramesetterCreateFrame(stroke, whole, path, nil), context)
      // The shadow is the outline's: the letters go over it without their own.
      context.setShadow(offset: .zero, blur: 0, color: nil)
    }
    CTFrameDraw(CTFramesetterCreateFrame(fill, whole, path, nil), context)

    guard let image = context.makeImage() else {
      return DrawnText(image: CIImage.empty(), size: lines, margin: margin)
    }
    return DrawnText(image: CIImage(cgImage: image), size: lines, margin: margin)
  }
}
