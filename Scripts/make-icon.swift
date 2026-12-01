// Draws Tente's app icon into an .iconset folder: a warm glass squircle with
// a black island across the top and a soft music glow under it.
// Usage: swift Scripts/make-icon.swift OUTPUT.iconset
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try? FileManager.default.removeItem(at: output)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func draw(size: CGFloat) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = size / 1024
    let body = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let squircle = NSBezierPath(roundedRect: body, xRadius: 185 * s, yRadius: 185 * s)

    NSGraphicsContext.current?.saveGraphicsState()
    squircle.addClip()
    NSGradient(colors: [NSColor(srgbRed: 0.16, green: 0.20, blue: 0.30, alpha: 1),
                        NSColor(srgbRed: 0.36, green: 0.25, blue: 0.20, alpha: 1)])!
        .draw(in: body, angle: -60)
    // Glow where the music would be.
    NSGradient(colors: [NSColor(srgbRed: 1.0, green: 0.62, blue: 0.32, alpha: 0.75), .clear])!
        .draw(fromCenter: NSPoint(x: 512 * s, y: 610 * s), radius: 0,
              toCenter: NSPoint(x: 512 * s, y: 610 * s), radius: 330 * s, options: [])
    NSGradient(colors: [NSColor(srgbRed: 0.35, green: 0.55, blue: 1.0, alpha: 0.45), .clear])!
        .draw(fromCenter: NSPoint(x: 300 * s, y: 260 * s), radius: 0,
              toCenter: NSPoint(x: 300 * s, y: 260 * s), radius: 360 * s, options: [])
    // The island.
    let island = NSBezierPath(roundedRect: NSRect(x: 252 * s, y: 640 * s, width: 520 * s, height: 150 * s),
                              xRadius: 75 * s, yRadius: 75 * s)
    NSColor.black.setFill()
    island.fill()
    // Equaliser bars inside it.
    let heights: [CGFloat] = [40, 70, 52, 84, 46]
    for (i, h) in heights.enumerated() {
        let bar = NSBezierPath(roundedRect: NSRect(x: (560 + CGFloat(i) * 32) * s, y: (715 - h / 2) * s,
                                                   width: 16 * s, height: h * s), xRadius: 8 * s, yRadius: 8 * s)
        NSColor(srgbRed: 1.0, green: 0.70, blue: 0.42, alpha: 1).setFill()
        bar.fill()
    }
    let art = NSBezierPath(roundedRect: NSRect(x: 300 * s, y: 667 * s, width: 96 * s, height: 96 * s),
                           xRadius: 22 * s, yRadius: 22 * s)
    NSGradient(colors: [NSColor(srgbRed: 1.0, green: 0.55, blue: 0.35, alpha: 1),
                        NSColor(srgbRed: 0.55, green: 0.35, blue: 0.95, alpha: 1)])!.draw(in: art, angle: -45)
    NSGraphicsContext.current?.restoreGraphicsState()

    NSColor.white.withAlphaComponent(0.18).setStroke()
    squircle.lineWidth = 4 * s
    squircle.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try draw(size: CGFloat(base * scale)).write(to: output.appendingPathComponent(name))
    }
}
