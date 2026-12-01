import AppKit
import SwiftUI

/// Picks the first SF Symbol name that exists on this macOS.
enum Symbol {
    static func first(_ names: [String]) -> String {
        names.first { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil } ?? "headphones"
    }

    static func earbuds(_ model: Accessory.Model, single: Bool) -> String {
        switch model {
        case .airPodsMax: first(["airpods.max", "airpodsmax", "headphones"])
        case .airPodsPro: single ? first(["airpod.pro.right", "airpodpro.right", "airpods.pro"]) : first(["airpods.pro", "airpodspro"])
        case .airPods: single ? first(["airpod.gen3.right", "airpod.right", "airpods"]) : first(["airpods.gen3", "airpods"])
        case .galaxyBuds: "earbuds"
        }
    }
}

/// A drawing of an earbud: a rounded body with a short ear tip, in the
/// spirit of Galaxy Buds2. Drawn here, not taken from Samsung's artwork.
struct BudShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let body = CGRect(x: rect.minX, y: rect.minY + rect.height * 0.12,
                          width: rect.width * 0.82, height: rect.height * 0.8)
        path.addRoundedRect(in: body, cornerSize: CGSize(width: body.width * 0.48, height: body.height * 0.5),
                            style: .continuous)
        let tip = CGRect(x: rect.minX + rect.width * 0.56, y: rect.minY,
                         width: rect.width * 0.44, height: rect.height * 0.42)
        path.addEllipse(in: tip)
        return path
    }
}

struct GalaxyBudsGlyph: View {
    var single = false
    var size: CGFloat = 44

    private var colors: (Color, Color) {
        switch Prefs.shared.budsColor {
        case "white": (Color(white: 0.96), Color(white: 0.78))
        case "olive": (Color(red: 0.62, green: 0.65, blue: 0.48), Color(red: 0.42, green: 0.45, blue: 0.32))
        case "lavender": (Color(red: 0.78, green: 0.74, blue: 0.92), Color(red: 0.58, green: 0.53, blue: 0.75))
        default: (Color(white: 0.32), Color(white: 0.14))
        }
    }

    var body: some View {
        let (light, dark) = colors
        let bud = BudShape()
            .fill(LinearGradient(colors: [light, dark], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(BudShape().stroke(.white.opacity(0.25), lineWidth: 0.8))
            .overlay(alignment: .topTrailing) {
                Circle().fill(.black.opacity(0.55))
                    .frame(width: size * 0.16, height: size * 0.16)
                    .offset(x: -size * 0.1, y: size * 0.08)
            }
            .shadow(color: .black.opacity(0.4), radius: 3, y: 2)
            .frame(width: size * 0.62, height: size * 0.62)
        HStack(spacing: -size * 0.04) {
            if !single {
                bud.scaleEffect(x: -1, y: 1).rotationEffect(.degrees(-12))
            }
            bud.rotationEffect(.degrees(12))
        }
        .frame(height: size)
    }
}

/// The glyph for any accessory, with a little depth.
struct AccessoryGlyph: View {
    let accessory: Accessory
    var size: CGFloat = 44
    var single: Bool { Prefs.shared.accessoryStyle == "single" }

    var body: some View {
        if accessory.model == .galaxyBuds {
            GalaxyBudsGlyph(single: single, size: size)
        } else {
            Image(systemName: Symbol.earbuds(accessory.model, single: single))
                .font(.system(size: size * 0.72, weight: .regular))
                .foregroundStyle(LinearGradient(colors: [.white, Color(white: 0.72)], startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.45), radius: 3, y: 2)
                .frame(height: size)
        }
    }
}

/// A small ring with a percentage, for earbud batteries.
struct BatteryRing: View {
    let label: String
    let level: Int?

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle().stroke(.white.opacity(0.15), lineWidth: 3)
                if let level {
                    Circle()
                        .trim(from: 0, to: CGFloat(level) / 100)
                        .stroke(level <= 20 ? Color.red : Color.green, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(level)").font(.system(size: 10, weight: .semibold)).monospacedDigit()
                } else {
                    Text("–").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                }
            }
            .frame(width: 28, height: 28)
            Text(label).font(.system(size: 9, weight: .medium)).foregroundStyle(.white.opacity(0.55))
        }
    }
}

/// Equaliser bars that dance while music plays.
struct Visualizer: View {
    let playing: Bool
    let color: Color
    var bars = 4
    var height: CGFloat = 14

    var body: some View {
        TimelineView(.periodic(from: .now, by: playing ? 0.16 : 3600)) { context in
            barStack(at: context.date.timeIntervalSinceReferenceDate)
        }
    }

    private func level(_ i: Int, _ t: Double) -> CGFloat {
        guard playing else { return 0.18 }
        let n = Double(i)
        let phase: Double = sin(t * (3.1 + n * 0.9) + n * 1.7) * 0.5 + 0.5
        let wobble: Double = sin(t * 7.3 + n * 2.3) * 0.5 + 0.5
        return CGFloat(0.25 + 0.75 * (phase * 0.7 + wobble * 0.3))
    }

    private func barStack(at t: Double) -> some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<bars, id: \.self) { i in
                Capsule()
                    .fill(color)
                    .frame(width: 3, height: max(3, height * level(i, t)))
            }
        }
        .frame(height: height)
        .animation(.easeInOut(duration: 0.16), value: t)
    }
}

/// Album art with rounded corners, or a placeholder.
struct Artwork: View {
    let image: NSImage?
    var size: CGFloat
    var corner: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(colors: [Color(white: 0.3), Color(white: 0.16)], startPoint: .top, endPoint: .bottom)
                    Image(systemName: "music.note").font(.system(size: size * 0.4)).foregroundStyle(.white.opacity(0.5))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}
