import Cocoa

// Draws the installer window: Nexus's mosaic, a place for the app, a place for Applications.
// Wider than the window, so enlarging it shows more mosaic instead of white.
let out = CommandLine.arguments[1]
let W: CGFloat = 1800, H: CGFloat = 1100, winH: CGFloat = 400
func draw(_ scale: CGFloat) -> NSBitmapImageRep {
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  rep.size = NSSize(width: W, height: H)
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  // Finder measures from the top left.
  func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect { NSRect(x: x, y: H - y - h, width: w, height: h) }
  NSColor.black.setFill()
  NSRect(x: 0, y: 0, width: W, height: H).fill()
  for row in 0..<Int(H / 22) + 1 {
    for col in 0..<Int(W / 22) + 1 {
      let x = CGFloat(col) * 22, y = CGFloat(row) * 22
      let a = max(0, 1 - hypot(x - 560, y - 40) / 460), b = max(0, 1 - hypot(x - 60, y - 380) / 320)
      let noise = CGFloat((col * 73 + row * 151 + col * row * 7) % 17) / 17
      let v = 0.035 + (a * 0.2 + b * 0.1) * (0.45 + noise * 0.55)
      NSColor(srgbRed: v * 0.95, green: v, blue: v * 1.18, alpha: 1).setFill()
      box(x + 2, y + 2, 19, 19).fill()
    }
  }
  func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, center: CGFloat, y: CGFloat) {
    let t = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
    let z = t.size()
    t.draw(at: NSPoint(x: center - z.width / 2, y: H - y - z.height))
  }
  text("Install Nexus", 26, .semibold, .white, center: 330, y: 38)
  for x in [180.0, 480.0] as [CGFloat] {
    let slot = NSBezierPath(roundedRect: box(x - 85, 112, 170, 190), xRadius: 14, yRadius: 14)
    NSColor(white: 0, alpha: 0.55).setFill()
    slot.fill()
    NSColor(white: 1, alpha: 0.22).setStroke()
    slot.lineWidth = 1.5
    slot.stroke()
    // Finder writes names in black or white, depending on the Mac's appearance. Both read on this.
    NSColor(srgbRed: 0.56, green: 0.6, blue: 0.67, alpha: 1).setFill()
    NSBezierPath(roundedRect: box(x - 58, 263, 116, 26), xRadius: 13, yRadius: 13).fill()
  }
  NSColor(srgbRed: 0x4c / 255, green: 0x8d / 255, blue: 1, alpha: 1).setStroke()
  let arrow = NSBezierPath()
  arrow.lineWidth = 5
  arrow.lineCapStyle = .round
  arrow.lineJoinStyle = .round
  let ay = H - 200
  arrow.move(to: NSPoint(x: 288, y: ay))
  arrow.line(to: NSPoint(x: 372, y: ay))
  arrow.move(to: NSPoint(x: 354, y: ay + 17))
  arrow.line(to: NSPoint(x: 373, y: ay))
  arrow.line(to: NSPoint(x: 354, y: ay - 17))
  arrow.stroke()
  text("Drag to install", 13, .medium, NSColor(white: 1, alpha: 0.85), center: 330, y: 225)
  NSGraphicsContext.restoreGraphicsState()
  return rep
}
let img = NSBitmapImageRep.tiffRepresentationOfImageReps(in: [draw(1), draw(2)], using: .lzw, factor: 0)!
try! img.write(to: URL(fileURLWithPath: out))
