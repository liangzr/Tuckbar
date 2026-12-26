// Draws the artwork: AppIcon.icns, docs/icon.png and docs/social-preview.png.
// Usage: swift scripts/icon.swift   (from the repository root)
import AppKit

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func render(_ width: Int, _ height: Int, to path: String, _ draw: () -> Void) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        .retagging(with: .sRGB)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw()
    NSGraphicsContext.current!.flushGraphics()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

func shadow(_ alpha: CGFloat, blur: CGFloat, y: CGFloat) {
    let shadow = NSShadow()
    shadow.shadowColor = color(0x5A0F0A, alpha)
    shadow.shadowBlurRadius = blur
    shadow.shadowOffset = NSSize(width: 0, height: y)
    shadow.set()
}

/// The icon on a 1024 grid: a menu bar, its arrow, and the strip tucked underneath.
func drawIcon(scale s: CGFloat, origin: CGPoint = .zero) {
    let context = NSGraphicsContext.current!
    context.saveGraphicsState()
    let transform = NSAffineTransform()
    transform.translateX(by: origin.x, yBy: origin.y)
    transform.scale(by: s)
    transform.concat()

    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    // Each part of the edge gets a base in its own color, or the red would fringe the white bar.
    for (base, part) in [(0xEF4136, NSRect(x: 0, y: 0, width: 1024, height: 604)), (0xFFFFFF, NSRect(x: 0, y: 604, width: 1024, height: 420))] {
        context.saveGraphicsState()
        NSBezierPath(rect: part).addClip()
        shadow(0.35, blur: 28 * s, y: -12 * s)
        color(base).setFill()
        body.fill()
        context.restoreGraphicsState()
    }

    context.saveGraphicsState()
    body.addClip()
    context.saveGraphicsState()
    NSBezierPath(rect: NSRect(x: 0, y: 0, width: 1024, height: 604)).addClip()
    NSGradient(starting: color(0xFF9A5A), ending: color(0xEB3B3B))!.draw(in: body.bounds, angle: -75)
    context.restoreGraphicsState()

    // The strip starts behind the bar, so only its lower part shows.
    context.saveGraphicsState()
    shadow(0.32, blur: 46 * s, y: -20 * s)
    color(0xFFF6EE).setFill()
    NSBezierPath(roundedRect: NSRect(x: 212, y: 316, width: 600, height: 420), xRadius: 92, yRadius: 92).fill()
    context.restoreGraphicsState()
    for (index, hex) in [0xFFB14A, 0xFF7A4D, 0xEB3B3B].enumerated() {
        color(hex).setFill()
        NSBezierPath(ovalIn: NSRect(x: 288 + 168 * index, y: 384, width: 112, height: 112)).fill()
    }

    context.saveGraphicsState()
    shadow(0.38, blur: 34 * s, y: -14 * s)
    color(0xFFFFFF).setFill()
    NSBezierPath(rect: NSRect(x: 60, y: 604, width: 904, height: 360)).fill()
    context.restoreGraphicsState()

    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 586, y: 798))
    arrow.line(to: NSPoint(x: 680, y: 712))
    arrow.line(to: NSPoint(x: 774, y: 798))
    arrow.lineWidth = 60
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    color(0xEB3B3B).setStroke()
    arrow.stroke()
    context.restoreGraphicsState()
    context.restoreGraphicsState()
}

let iconset = NSTemporaryDirectory() + "Tuckbar.iconset"
try! FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)
for (points, scale) in [16, 32, 128, 256, 512].flatMap({ p in [(p, 1), (p, 2)] }) {
    let size = points * scale
    render(size, size, to: "\(iconset)/icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png") { drawIcon(scale: CGFloat(size) / 1024) }
}
let iconutil = try! Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: ["-c", "icns", iconset, "-o", "AppIcon.icns"])
iconutil.waitUntilExit()
precondition(iconutil.terminationStatus == 0)

render(512, 512, to: "docs/icon.png") { drawIcon(scale: 0.5) }

render(1280, 640, to: "docs/social-preview.png") {
    color(0xFFF6EE).setFill()
    NSRect(x: 0, y: 0, width: 1280, height: 640).fill()
    drawIcon(scale: 0.44, origin: CGPoint(x: 70, y: 95))
    func text(_ string: String, size: CGFloat, weight: NSFont.Weight, _ hex: Int, at point: CGPoint) {
        (string as NSString).draw(at: point, withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color(hex)])
    }
    text("Tuckbar", size: 112, weight: .bold, 0x2B1512, at: CGPoint(x: 560, y: 320))
    text("Tuck menu bar icons behind an arrow.", size: 34, weight: .medium, 0x7A4A40, at: CGPoint(x: 566, y: 262))
    text("Open source for macOS 26", size: 34, weight: .medium, 0xD8372F, at: CGPoint(x: 566, y: 210))
}
