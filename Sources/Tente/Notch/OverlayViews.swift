import SwiftUI

/// What the island shows for a short-lived overlay.
struct OverlayContent: View {
    let overlay: Overlay
    @ObservedObject var model: IslandModel
    @ObservedObject var music = NowPlaying.shared
    @ObservedObject var prefs = Prefs.shared

    private var sensoryColor: Color {
        prefs.sensoryMatchColor && music.hasTrack ? music.palette.accentColor : .white
    }

    var body: some View {
        switch overlay {
        case let .volume(level, muted):
            sensory(symbol: volumeSymbol(level, muted), name: "Volume", level: muted ? 0 : level)
        case let .brightness(level):
            sensory(symbol: level < 0.3 ? "sun.min.fill" : "sun.max.fill", name: "Display", level: level)
        case let .battery(percent, charging):
            wings {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(charging ? Color.green : .white)
                    .symbolEffect(.bounce, value: percent)
            } right: {
                HStack(spacing: 6) {
                    Text("\(percent)%").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    BatteryIcon(percent: percent, charging: charging, style: prefs.batteryStyle)
                }
            }
        case let .accessory(accessory):
            AccessoryCard(accessory: accessory, model: model)
        case let .output(name, symbol):
            wings {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
            } right: {
                Text(name).font(.system(size: 11, weight: .semibold)).lineLimit(1).truncationMode(.tail)
            }
        case let .focus(name, symbol, on):
            wings {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(on ? Color.indigo : .white.opacity(0.5))
                    .symbolEffect(.bounce, value: on)
            } right: {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    Text(on ? "On" : "Off").font(.system(size: 9, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                }
            }
        case let .listening(mode, symbol):
            wings {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(.cyan)
            } right: {
                Text(mode).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }

    private func volumeSymbol(_ level: Float, _ muted: Bool) -> String {
        if muted || level == 0 { return "speaker.slash.fill" }
        if level < 0.34 { return "speaker.wave.1.fill" }
        if level < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    @ViewBuilder
    private func sensory(symbol: String, name: String, level: Float) -> some View {
        if prefs.sensoryStyle == "apple" {
            VStack(spacing: 0) {
                Color.clear.frame(height: model.notchSize.height)
                HStack(spacing: 12) {
                    Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).frame(width: 22)
                        .contentTransition(.symbolEffect(.replace))
                    SegmentedLevel(level: level, color: sensoryColor)
                }
                .padding(.horizontal, 22)
                .frame(maxHeight: .infinity)
            }
            .foregroundStyle(.white)
        } else {
            wings {
                Group {
                    if prefs.labelStyle == "name" {
                        Text(name).font(.system(size: 11, weight: .semibold))
                    } else {
                        Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
            } right: {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.2))
                        Capsule().fill(sensoryColor).frame(width: proxy.size.width * CGFloat(min(max(level, 0), 1)))
                    }
                }
                .frame(width: 64, height: 5)
                .animation(.spring(response: 0.25, dampingFraction: 0.9), value: level)
            }
        }
    }

    /// Content on both sides of the notch.
    private func wings<L: View, R: View>(@ViewBuilder left: () -> L, @ViewBuilder right: () -> R) -> some View {
        HStack(spacing: 0) {
            left().frame(maxWidth: .infinity, alignment: .center)
            Color.clear.frame(width: model.notchSize.width)
            right().frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(.horizontal, 14)
        .frame(height: model.notchSize.height)
        .foregroundStyle(.white)
    }
}

private struct SegmentedLevel: View {
    let level: Float
    let color: Color

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<16, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Float(i) < (level * 16).rounded() ? color : .white.opacity(0.18))
                    .frame(height: 6)
            }
        }
        .animation(.easeOut(duration: 0.12), value: level)
    }
}

/// The macOS 26 look (grey with a bolt) or the macOS 27 look (green fill).
struct BatteryIcon: View {
    let percent: Int
    let charging: Bool
    let style: String

    var body: some View {
        if style == "26" {
            Image(systemName: charging ? "battery.100percent.bolt" : "battery.75percent")
                .font(.system(size: 16))
                .symbolRenderingMode(.hierarchical)
        } else {
            HStack(spacing: 1) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(.white.opacity(0.2))
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(percent <= 20 ? Color.red : Color.green)
                        .frame(width: 26 * CGFloat(min(max(percent, 4), 100)) / 100)
                }
                .frame(width: 26, height: 12)
                RoundedRectangle(cornerRadius: 1).fill(.white.opacity(0.35)).frame(width: 2, height: 4)
            }
        }
    }
}

/// Earbuds connecting: glyph, name and battery rings under the notch.
private struct AccessoryCard: View {
    let accessory: Accessory
    @ObservedObject var model: IslandModel
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: model.notchSize.height)
            HStack(spacing: 14) {
                AccessoryGlyph(accessory: accessory, size: 48)
                    .scaleEffect(appeared ? 1 : 0.6)
                    .rotation3DEffect(.degrees(appeared ? 0 : -50), axis: (x: 0, y: 1, z: 0))
                    .opacity(appeared ? 1 : 0)
                VStack(alignment: .leading, spacing: 2) {
                    Text(accessory.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text("Connected").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                }
                Spacer(minLength: 6)
                if accessory.left != nil || accessory.right != nil || accessory.caseLevel != nil {
                    HStack(spacing: 8) {
                        BatteryRing(label: "L", level: accessory.left)
                        BatteryRing(label: "R", level: accessory.right)
                        if accessory.caseLevel != nil { BatteryRing(label: "Case", level: accessory.caseLevel) }
                    }
                } else if let single = accessory.single {
                    BatteryRing(label: "", level: single)
                }
            }
            .padding(.horizontal, 22)
            .frame(maxHeight: .infinity)
        }
        .foregroundStyle(.white)
        .onAppear {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.65).delay(0.08)) { appeared = true }
        }
    }
}
