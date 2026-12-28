import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import Foundation

/// What an exported video ends with: the logo of Tympan, a line that says the video was made
/// with it and the address of its site, which come in over the last picture of the video.
public struct SubtitleCredit: @unchecked Sendable {
  /// The logo; a credit without one has only its lines.
  public var logo: CGImage?
  public var title = "Made with Tympan"
  public var address = "tympan.vincidev.com"
  /// How long the credit lasts, in seconds.
  public var duration = 2.5

  public init(logo: CGImage?) {
    self.logo = logo
  }

  /// The logo and the lines in the middle of a picture of `size`, with nothing around them.
  /// Drawn once: every picture of the credit shows it, more or less faded.
  func card(in size: CGSize) -> CIImage? {
    let unit = min(size.width, size.height)
    let width = Int(size.width)
    let height = Int(size.height)
    guard width > 0, height > 0,
      let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }

    let line = { (text: String, points: CGFloat, weight: CGFloat, alpha: CGFloat) -> CTLine in
      let base =
        CTFontCreateUIFontForLanguage(.system, points, nil)
        ?? CTFontCreateWithName("Helvetica" as CFString, points, nil)
      let font =
        weight > 0
        ? CTFontCreateCopyWithSymbolicTraits(base, points, nil, .traitBold, .traitBold) ?? base
        : base
      let attributes: [CFString: Any] = [
        kCTFontAttributeName: font,
        kCTForegroundColorAttributeName: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha),
      ]
      return CTLineCreateWithAttributedString(
        CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary))
    }
    let titleLine = line(title, unit * 0.058, 1, 1)
    let addressLine = line(address, unit * 0.036, 0, 0.7)
    let titleBounds = CTLineGetBoundsWithOptions(titleLine, .useOpticalBounds)
    let addressBounds = CTLineGetBoundsWithOptions(addressLine, .useOpticalBounds)

    // From the top down: the logo, the title, the address, together in the middle.
    let side = logo == nil ? 0 : (unit * 0.2).rounded()
    let gaps = (logo: logo == nil ? 0 : unit * 0.045, lines: unit * 0.028)
    let all = side + gaps.logo + titleBounds.height + gaps.lines + addressBounds.height
    var top = (size.height + all) / 2
    if let logo {
      context.interpolationQuality = .high
      context.draw(
        logo, in: CGRect(x: (size.width - side) / 2, y: top - side, width: side, height: side))
      top -= side + gaps.logo
    }
    for (drawn, bounds, gap) in [
      (titleLine, titleBounds, gaps.lines), (addressLine, addressBounds, 0),
    ] {
      context.textPosition = CGPoint(
        x: ((size.width - bounds.width) / 2 - bounds.minX).rounded(),
        y: (top - bounds.height - bounds.minY).rounded())
      CTLineDraw(drawn, context)
      top -= bounds.height + gap
    }
    return context.makeImage().map { CIImage(cgImage: $0) }
  }

  /// The picture of the credit `time` seconds after the video ended: the dark of Tympan
  /// comes over the last picture of the video, then the card comes in, a little larger.
  func image(at time: Double, card: CIImage?, over last: CIImage?, in size: CGSize) -> CIImage {
    let whole = CGRect(origin: .zero, size: size)
    let eased = { (value: Double) -> CGFloat in
      let part = CGFloat(min(max(value, 0), 1))
      return part * part * (3 - 2 * part)
    }
    let faded = { (image: CIImage, alpha: CGFloat) -> CIImage in
      image.applyingFilter(
        "CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)])
    }

    let gradient = CIFilter.linearGradient()
    gradient.point0 = CGPoint(x: 0, y: size.height)
    gradient.point1 = CGPoint(x: size.width, y: 0)
    gradient.color0 = CIColor(red: 0.16, green: 0.12, blue: 0.3)
    gradient.color1 = CIColor(red: 0.06, green: 0.05, blue: 0.1)
    let dark = (gradient.outputImage ?? CIImage(color: .black)).cropped(to: whole)

    var result = last?.cropped(to: whole) ?? CIImage(color: .black).cropped(to: whole)
    result = faded(dark, eased(time / 0.45)).composited(over: result)
    if let card {
      let shown = eased((time - 0.3) / 0.6)
      let scale = 0.92 + 0.08 * shown
      let placed = card.transformed(
        by: CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2)
          .concatenating(CGAffineTransform(scaleX: scale, y: scale))
          .concatenating(CGAffineTransform(translationX: size.width / 2, y: size.height / 2)))
      result = faded(placed, shown).composited(over: result)
    }
    return result.cropped(to: whole)
  }
}
