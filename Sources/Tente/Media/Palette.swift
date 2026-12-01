import AppKit
import SwiftUI

/// Colours sampled from album art, for Apple-Music-style gradients.
struct Palette: Equatable, Sendable {
    /// The most characteristic colour, lifted to read on black.
    var accent: NSColor
    /// Two or three colours for a background gradient.
    var gradient: [NSColor]

    static let neutral = Palette(accent: .white, gradient: [NSColor(white: 0.25, alpha: 1), NSColor(white: 0.12, alpha: 1)])

    var accentColor: Color { Color(nsColor: accent) }
    var gradientColors: [Color] { gradient.map { Color(nsColor: $0) } }

    /// Buckets a 32×32 downsample by hue and brightness and keeps the
    /// biggest buckets, preferring colourful ones over greys.
    static func extract(from image: NSImage) -> Palette {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return .neutral }
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return .neutral }

        struct Bucket { var r = 0.0, g = 0.0, b = 0.0, count = 0.0, weight = 0.0 }
        var buckets: [Int: Bucket] = [:]
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255, g = Double(pixels[i + 1]) / 255, b = Double(pixels[i + 2]) / 255
            let color = NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
            var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0
            color.getHue(&h, saturation: &s, brightness: &v, alpha: nil)
            let grey = s < 0.18 || v < 0.12
            let key = grey ? 100 + Int(v * 4) : Int(h * 12) * 4 + Int(v * 3.99)
            var bucket = buckets[key] ?? Bucket()
            bucket.r += r; bucket.g += g; bucket.b += b
            bucket.count += 1
            bucket.weight += grey ? 0.35 : (0.6 + Double(s))
            buckets[key] = bucket
        }
        let ranked = buckets.values.sorted { $0.weight > $1.weight }
        let colors = ranked.prefix(3).map {
            NSColor(srgbRed: $0.r / $0.count, green: $0.g / $0.count, blue: $0.b / $0.count, alpha: 1)
        }
        guard let first = colors.first else { return .neutral }
        let gradient = colors.count > 1 ? Array(colors) : [first, first.blended(withFraction: 0.5, of: .black) ?? first]
        return Palette(accent: first.liftedForDarkBackground(), gradient: gradient.map { $0.dimmedForBackground() })
    }
}

extension NSColor {
    /// Brighter and a little more saturated, so it reads on black and glass.
    func liftedForDarkBackground() -> NSColor {
        guard let c = usingColorSpace(.sRGB) else { return self }
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &v, alpha: nil)
        if s < 0.15 { return NSColor(white: max(v, 0.85), alpha: 1) }
        return NSColor(hue: h, saturation: min(s * 1.1, 0.85), brightness: max(v, 0.82), alpha: 1)
    }

    /// Deep enough for white text on top.
    func dimmedForBackground() -> NSColor {
        guard let c = usingColorSpace(.sRGB) else { return self }
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &v, alpha: nil)
        return NSColor(hue: h, saturation: min(s, 0.8), brightness: min(max(v, 0.25), 0.55), alpha: 1)
    }
}
