import AppKit

func render(_ side: Int) throws -> Data {
    let size = CGFloat(side)
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw CocoaError(.coderInvalidValue)
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    defer { NSGraphicsContext.restoreGraphicsState() }

    let bounds = NSRect(x: 0, y: 0, width: size, height: size)
    NSColor.clear.setFill()
    bounds.fill()
    let plate = bounds.insetBy(dx: size * 0.09, dy: size * 0.09)
    let path = NSBezierPath(roundedRect: plate, xRadius: size * 0.21, yRadius: size * 0.21)
    NSGradient(starting: NSColor(srgbRed: 0.14, green: 0.20, blue: 0.20, alpha: 1),
               ending: NSColor(srgbRed: 0.055, green: 0.09, blue: 0.09, alpha: 1))?
        .draw(in: path, angle: 285)
    NSColor.white.withAlphaComponent(0.12).setStroke()
    path.lineWidth = max(0.5, size * 0.003)
    path.stroke()

    let clip = NSBezierPath()
    let transform = AffineTransform(scale: size / 100)
    clip.move(to: NSPoint(x: 63, y: 67))
    clip.line(to: NSPoint(x: 38, y: 42))
    clip.curve(to: NSPoint(x: 48, y: 32), controlPoint1: NSPoint(x: 31, y: 35), controlPoint2: NSPoint(x: 40, y: 24))
    clip.line(to: NSPoint(x: 73, y: 57))
    clip.curve(to: NSPoint(x: 57, y: 73), controlPoint1: NSPoint(x: 86, y: 70), controlPoint2: NSPoint(x: 70, y: 86))
    clip.line(to: NSPoint(x: 31, y: 47))
    clip.curve(to: NSPoint(x: 54, y: 24), controlPoint1: NSPoint(x: 13, y: 29), controlPoint2: NSPoint(x: 36, y: 6))
    clip.line(to: NSPoint(x: 73, y: 43))
    clip.transform(using: transform)
    clip.lineWidth = size * 0.058
    clip.lineCapStyle = .round
    NSColor(srgbRed: 0.61, green: 0.94, blue: 0.80, alpha: 1).setStroke()
    clip.stroke()
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw CocoaError(.coderInvalidValue)
    }
    return png
}

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for side in [16, 32, 128, 256, 512] {
    try render(side).write(to: directory.appendingPathComponent("icon_\(side)x\(side).png"))
    try render(side * 2).write(to: directory.appendingPathComponent("icon_\(side)x\(side)@2x.png"))
}
