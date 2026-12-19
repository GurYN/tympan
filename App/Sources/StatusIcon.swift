import AppKit

/// The menu bar icon: the app icon's ring, with a different content for each state (F4.3).
///
/// Template images, so the menu bar tints them for light, dark and highlighted states.
enum StatusIcon: CaseIterable {
  /// Ring and waveform, as on the app icon.
  case idle
  /// The model is not ready yet: the same, dimmed.
  case preparing
  /// Filled disc with the waveform cut out: the strongest of the four.
  case listening
  /// Ring and three dots.
  case transcribing
  /// Ring and exclamation mark.
  case error

  static let side: CGFloat = 18

  var image: NSImage {
    let image = NSImage(size: NSSize(width: Self.side, height: Self.side), flipped: false) { _ in
      guard let context = NSGraphicsContext.current?.cgContext else { return false }
      draw(in: context)
      return true
    }
    image.isTemplate = true
    return image
  }

  private func draw(in context: CGContext) {
    let center = CGPoint(x: Self.side / 2, y: Self.side / 2)
    let ink = CGColor(gray: 0, alpha: self == .preparing ? 0.45 : 1)
    context.setFillColor(ink)
    context.setStrokeColor(ink)

    let disc = CGRect(x: 1, y: 1, width: Self.side - 2, height: Self.side - 2)
    let waveform = bars(heights: [4, 8, 4], width: 1.75, gap: 1.5, around: center)

    if self == .listening {
      // One path, filled with the even-odd rule: the bars are holes in the disc.
      let path = CGMutablePath()
      path.addEllipse(in: disc)
      path.addPath(waveform)
      context.addPath(path)
      context.fillPath(using: .evenOdd)
      return
    }

    context.setLineWidth(1.5)
    context.strokeEllipse(in: disc.insetBy(dx: 0.75, dy: 0.75))
    switch self {
    case .idle, .preparing, .listening:
      context.addPath(waveform)
    case .transcribing:
      for offset in [-3.25, 0, 3.25] {
        context.addEllipse(
          in: CGRect(x: center.x + offset - 1, y: center.y - 1, width: 2, height: 2))
      }
    case .error:
      context.addPath(
        bars(
          heights: [5], width: 1.75, gap: 0, around: CGPoint(x: center.x, y: center.y + 1.5)))
      context.addEllipse(in: CGRect(x: center.x - 1, y: center.y - 4.5, width: 2, height: 2))
    }
    context.fillPath()
  }

  private func bars(heights: [CGFloat], width: CGFloat, gap: CGFloat, around center: CGPoint)
    -> CGPath
  {
    let path = CGMutablePath()
    let total = CGFloat(heights.count) * width + CGFloat(heights.count - 1) * gap
    for (index, height) in heights.enumerated() {
      let x = center.x - total / 2 + CGFloat(index) * (width + gap)
      let bar = CGRect(x: x, y: center.y - height / 2, width: width, height: height)
      path.addRoundedRect(in: bar, cornerWidth: width / 2, cornerHeight: width / 2)
    }
    return path
  }
}
