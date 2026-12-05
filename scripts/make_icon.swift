import AppKit

// Draws the Essay Studio icon (page + verified seal) into an .iconset folder.
let outDir = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let inset = s * 0.09
    let bg = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let bgPath = NSBezierPath(roundedRect: bg, xRadius: s * 0.2, yRadius: s * 0.2)
    NSGradient(colors: [NSColor(red: 0.20, green: 0.22, blue: 0.52, alpha: 1),
                        NSColor(red: 0.42, green: 0.33, blue: 0.86, alpha: 1)])!.draw(in: bgPath, angle: 90)

    let page = NSRect(x: s * 0.28, y: s * 0.22, width: s * 0.42, height: s * 0.54)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
    shadow.shadowBlurRadius = s * 0.02
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.01)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor.white.setFill()
    NSBezierPath(roundedRect: page, xRadius: s * 0.03, yRadius: s * 0.03).fill()
    NSGraphicsContext.restoreGraphicsState()

    NSColor(red: 0.20, green: 0.22, blue: 0.52, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: page.minX + s * 0.06, y: page.maxY - s * 0.10, width: page.width * 0.5, height: s * 0.028),
                 xRadius: s * 0.012, yRadius: s * 0.012).fill()
    NSColor(white: 0.78, alpha: 1).setFill()
    for i in 0..<5 {
        let w = page.width - s * 0.12 - (i == 4 ? s * 0.12 : 0)
        NSBezierPath(roundedRect: NSRect(x: page.minX + s * 0.06, y: page.maxY - s * 0.17 - CGFloat(i) * s * 0.06, width: w, height: s * 0.02),
                     xRadius: s * 0.01, yRadius: s * 0.01).fill()
    }

    let badge = NSRect(x: s * 0.56, y: s * 0.15, width: s * 0.25, height: s * 0.25)
    NSColor.white.setFill()
    NSBezierPath(ovalIn: badge.insetBy(dx: -s * 0.015, dy: -s * 0.015)).fill()
    NSColor(red: 0.16, green: 0.72, blue: 0.43, alpha: 1).setFill()
    NSBezierPath(ovalIn: badge).fill()
    let ck = NSBezierPath()
    ck.lineWidth = s * 0.03
    ck.lineCapStyle = .round
    ck.lineJoinStyle = .round
    ck.move(to: NSPoint(x: badge.minX + badge.width * 0.27, y: badge.minY + badge.height * 0.52))
    ck.line(to: NSPoint(x: badge.minX + badge.width * 0.44, y: badge.minY + badge.height * 0.33))
    ck.line(to: NSPoint(x: badge.minX + badge.width * 0.75, y: badge.minY + badge.height * 0.68))
    NSColor.white.setStroke()
    ck.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try! render(size).write(to: URL(fileURLWithPath: "\(outDir)/icon_\(size)x\(size).png"))
    try! render(size * 2).write(to: URL(fileURLWithPath: "\(outDir)/icon_\(size)x\(size)@2x.png"))
}
