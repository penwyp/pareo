import AppKit

let dir = URL(fileURLWithPath: "build/PenRead.iconset")
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
for pt in [16, 32, 128, 256, 512] {
  for density in [1, 2] {
    let pixels = pt * density
    let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let scale = CGFloat(pixels) / 1024
    NSGraphicsContext.current!.cgContext.scaleBy(x: scale, y: scale)
    let base = NSBezierPath(
      roundedRect: NSRect(x: 92, y: 92, width: 840, height: 840), xRadius: 194, yRadius: 194)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.32)
    shadow.shadowOffset = NSSize(width: 0, height: -11)
    shadow.shadowBlurRadius = 24
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor.black.setFill()
    base.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(
      starting: NSColor(srgbRed: 0.09, green: 0.65, blue: 0.56, alpha: 1),
      ending: NSColor(srgbRed: 0.015, green: 0.23, blue: 0.26, alpha: 1))!.draw(
        in: base, angle: -70)
    let page = NSBezierPath()
    page.move(to: NSPoint(x: 225, y: 698))
    page.curve(
      to: NSPoint(x: 512, y: 659), controlPoint1: NSPoint(x: 313, y: 722),
      controlPoint2: NSPoint(x: 442, y: 703))
    page.curve(
      to: NSPoint(x: 799, y: 698), controlPoint1: NSPoint(x: 582, y: 703),
      controlPoint2: NSPoint(x: 711, y: 722))
    page.line(to: NSPoint(x: 799, y: 342))
    page.curve(
      to: NSPoint(x: 512, y: 293), controlPoint1: NSPoint(x: 704, y: 359),
      controlPoint2: NSPoint(x: 589, y: 337))
    page.curve(
      to: NSPoint(x: 225, y: 342), controlPoint1: NSPoint(x: 435, y: 337),
      controlPoint2: NSPoint(x: 320, y: 359))
    page.close()
    NSColor.white.setStroke()
    page.lineJoinStyle = .round
    page.lineWidth = 46
    page.stroke()
    let branch = NSBezierPath()
    branch.move(to: NSPoint(x: 354, y: 559))
    branch.line(to: NSPoint(x: 512, y: 445))
    branch.line(to: NSPoint(x: 670, y: 559))
    branch.lineWidth = 39
    branch.stroke()
    for (x, y) in [(354, 559), (670, 559), (512, 445)] {
      (x == 512 ? NSColor(srgbRed: 1, green: 0.77, blue: 0.31, alpha: 1) : NSColor.white).setFill()
      NSBezierPath(ovalIn: NSRect(x: x - 56, y: y - 56, width: 112, height: 112)).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    let name = "icon_\(pt)x\(pt)" + (density == 1 ? "" : "@2x") + ".png"
    try bitmap.representation(using: .png, properties: [:])!.write(
      to: dir.appendingPathComponent(name))
  }
}
