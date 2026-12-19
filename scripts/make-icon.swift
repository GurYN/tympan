// Draws the app icon and writes the AppIcon set.
//
//   swift scripts/make-icon.swift App/Resources/Assets.xcassets/AppIcon.appiconset
//
// The icon is an eardrum seen from the front: a ring, and inside it the waveform of a voice.

import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
  FileHandle.standardError.write(Data("usage: make-icon.swift <AppIcon.appiconset>\n".utf8))
  exit(64)
}
let output = URL(fileURLWithPath: arguments[1], isDirectory: true)

/// Draws the icon in a square of `size` pixels. All measures are on a 1024-point grid.
func draw(size: Int) -> Data {
  let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0)!
  let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
  NSGraphicsContext.current = graphics
  let context = graphics.cgContext
  context.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)

  // The macOS icon shape: 824 points wide on the 1024 grid, with a soft shadow below.
  let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
  let shape = CGPath(roundedRect: plate, cornerWidth: 186, cornerHeight: 186, transform: nil)

  context.saveGState()
  context.setShadow(
    offset: CGSize(width: 0, height: -10), blur: 24,
    color: CGColor(gray: 0, alpha: 0.3))
  context.addPath(shape)
  context.setFillColor(CGColor(red: 0.29, green: 0.16, blue: 0.62, alpha: 1))
  context.fillPath()
  context.restoreGState()

  // Background: violet at the top, deep indigo at the bottom.
  context.saveGState()
  context.addPath(shape)
  context.clip()
  let colors =
    [
      CGColor(red: 0.62, green: 0.40, blue: 0.98, alpha: 1),
      CGColor(red: 0.36, green: 0.20, blue: 0.80, alpha: 1),
      CGColor(red: 0.17, green: 0.09, blue: 0.42, alpha: 1),
    ] as CFArray
  let gradient = CGGradient(
    colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.5, 1])!
  context.drawLinearGradient(
    gradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
  // A light from the top left.
  let glow = CGGradient(
    colorsSpace: CGColorSpaceCreateDeviceRGB(),
    colors: [CGColor(gray: 1, alpha: 0.22), CGColor(gray: 1, alpha: 0)] as CFArray,
    locations: [0, 1])!
  context.drawRadialGradient(
    glow, startCenter: CGPoint(x: 330, y: 860), startRadius: 0,
    endCenter: CGPoint(x: 330, y: 860), endRadius: 620, options: [])
  context.restoreGState()

  let center = CGPoint(x: 512, y: 512)
  context.setShadow(
    offset: CGSize(width: 0, height: -6), blur: 18, color: CGColor(gray: 0, alpha: 0.22))

  // The eardrum: a ring.
  context.setStrokeColor(CGColor(gray: 1, alpha: 0.95))
  context.setLineWidth(40)
  context.addEllipse(in: CGRect(x: center.x - 278, y: center.y - 278, width: 556, height: 556))
  context.strokePath()

  // The voice: five rounded bars.
  let heights: [CGFloat] = [120, 250, 360, 200, 96]
  let barWidth: CGFloat = 52
  let gap: CGFloat = 30
  let total = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * gap
  context.setFillColor(CGColor(gray: 1, alpha: 1))
  for (index, height) in heights.enumerated() {
    let x = center.x - total / 2 + CGFloat(index) * (barWidth + gap)
    let bar = CGRect(x: x, y: center.y - height / 2, width: barWidth, height: height)
    context.addPath(
      CGPath(
        roundedRect: bar, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil))
    context.fillPath()
  }

  NSGraphicsContext.current = nil
  return bitmap.representation(using: .png, properties: [:])!
}

// The sizes macOS asks for: each point size at 1x and 2x.
let points = [16, 32, 128, 256, 512]
var images: [[String: String]] = []
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for point in points {
  for scale in [1, 2] {
    let name = "icon_\(point)x\(point)\(scale == 2 ? "@2x" : "").png"
    try draw(size: point * scale).write(to: output.appendingPathComponent(name))
    images.append([
      "idiom": "mac", "size": "\(point)x\(point)", "scale": "\(scale)x", "filename": name,
    ])
  }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try JSONSerialization.data(
  withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try json.write(to: output.appendingPathComponent("Contents.json"))
print("Wrote \(images.count) images to \(output.path)")
