// Draws Screen-o's app icon and writes AppIcon.iconset; build.sh turns it into AppIcon.icns.
import AppKit

func render(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(pixels) / 1024

    // Rounded tile with the standard macOS icon margins.
    let tile = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let shape = NSBezierPath(roundedRect: tile, xRadius: 186 * s, yRadius: 186 * s)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = 24 * s
    shadow.shadowOffset = NSSize(width: 0, height: -12 * s)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor(red: 0.90, green: 0.28, blue: 0.20, alpha: 1).setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: NSColor(red: 0.98, green: 0.45, blue: 0.30, alpha: 1),
               ending: NSColor(red: 0.84, green: 0.20, blue: 0.17, alpha: 1))!.draw(in: shape, angle: -90)

    // A screen outline with a record dot, and the camera bubble in its corner.
    NSColor.white.setStroke()
    let screen = NSBezierPath(roundedRect: NSRect(x: 250 * s, y: 330 * s, width: 524 * s, height: 380 * s),
                              xRadius: 60 * s, yRadius: 60 * s)
    screen.lineWidth = 46 * s
    screen.stroke()
    NSColor.white.setFill()
    NSBezierPath(ovalIn: NSRect(x: 437 * s, y: 445 * s, width: 150 * s, height: 150 * s)).fill()

    let bubble = NSRect(x: 196 * s, y: 250 * s, width: 210 * s, height: 210 * s)
    NSColor(red: 0.86, green: 0.23, blue: 0.18, alpha: 1).setFill()
    NSBezierPath(ovalIn: bubble.insetBy(dx: -26 * s, dy: -26 * s)).fill()
    NSColor.white.setFill()
    NSBezierPath(ovalIn: bubble).fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for (name, pixels) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                       ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try render(pixels).write(to: out.appendingPathComponent("icon_\(name).png"))
}
