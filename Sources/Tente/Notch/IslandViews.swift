import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct IslandRootView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var music = NowPlaying.shared
    @ObservedObject var overlays = OverlayCenter.shared
    @ObservedObject var prefs = Prefs.shared

    var body: some View {
        let mode = model.mode
        let size = model.size(for: mode)
        let expanded = mode == .expanded
        let tall = size.height > model.notchSize.height + 4
        let shape = IslandShape(topRadius: tall ? IslandModel.flare : 6, bottomRadius: expanded ? 30 : (tall ? 26 : 12))

        ZStack(alignment: .top) {
            background(shape: shape, mode: mode)
            content(mode: mode)
                .frame(width: size.width, height: size.height, alignment: .top)
                .clipShape(shape)
            if model.showTuningOutline && mode != .expanded {
                IslandShape(topRadius: 6, bottomRadius: 12)
                    .stroke(Color.red, lineWidth: 1.5)
                    .frame(width: model.notchSize.width, height: model.notchSize.height)
            }
        }
        .frame(width: size.width, height: size.height)
        .opacity(hidden(mode) ? 0 : 1)
        .shadow(color: .black.opacity(expanded ? 0.4 : 0), radius: 20, y: 8)
        .animation(mode == .expanded ? IslandModel.openSpring : IslandModel.closeSpring, value: mode)
        .animation(mode == .expanded ? IslandModel.openSpring : IslandModel.closeSpring, value: model.page)
        .animation(IslandModel.spring, value: model.hovering)
        .animation(IslandModel.spring, value: overlays.current?.kind)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            ShelfStore.shared.accept(providers)
        }
    }

    private func hidden(_ mode: IslandMode) -> Bool {
        if model.fullscreenHidden { return true }
        if mode == .idle && !model.hasNotch && !prefs.simulateNotch { return true }
        return false
    }

    /// Black and glass layers share one shape and cross-fade, so the
    /// open/close spring is the same in both styles. The album colours
    /// spread into the background only in Black; Glass stays clear.
    private func background(shape: IslandShape, mode: IslandMode) -> some View {
        let glass = mode == .expanded && prefs.playerStyle == "glass" && model.page != .welcome
        let tinted = mode == .expanded && model.page == .player && prefs.matchSongColor && music.hasAnyTrack && !glass
        return ZStack {
            shape.fill(Color.black).opacity(glass ? 0 : 1)
            // Window-server backdrop + Apple's glass filter, like Canopy.
            // Taller than the island so its top corners sit off screen.
            if glass {
                GeometryReader { proxy in
                    BackdropGlass(settings: GlassSettings.current, cornerRadius: 30)
                        .frame(width: max(0, proxy.size.width - 2 * IslandModel.flare), height: proxy.size.height + 30)
                        .offset(x: IslandModel.flare, y: -30)
                }
                .transition(.opacity)
            }
            // Black only right around the notch, fading out quickly, like Canopy.
            LinearGradient(stops: [.init(color: .black, location: 0),
                                   .init(color: .black.opacity(0.8), location: 0.13),
                                   .init(color: .black.opacity(0.3), location: 0.27),
                                   .init(color: .clear, location: 0.42)],
                           startPoint: .top, endPoint: .bottom)
                .clipShape(shape)
                .opacity(glass ? 1 : 0)
            LinearGradient(colors: music.palette.gradientColors.map { $0.opacity(0.55) } + [.clear],
                           startPoint: .bottom, endPoint: .top)
                .clipShape(shape)
                .opacity(tinted ? 1 : 0)
        }
    }

    @ViewBuilder
    private func content(mode: IslandMode) -> some View {
        switch mode {
        case .idle:
            Color.clear
        case .compact:
            CompactMusic(model: model)
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
        case .overlay:
            if let overlay = overlays.current {
                OverlayContent(overlay: overlay, model: model)
                    .transition(.opacity)
            }
        case .expanded:
            ExpandedIsland(model: model)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
        }
    }
}

// MARK: - Compact

private struct CompactMusic: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var music = NowPlaying.shared

    var body: some View {
        let notch = model.notchSize
        let art = notch.height - 10
        HStack(spacing: 0) {
            Artwork(image: music.artwork, size: art, corner: 6)
                .frame(width: model.wing, alignment: .center)
            Spacer(minLength: notch.width)
            Visualizer(playing: music.isPlaying && Prefs.shared.visualizer,
                       color: Prefs.shared.matchSongColor ? music.palette.accentColor : .white,
                       height: art * 0.7)
                .opacity(Prefs.shared.visualizer ? 1 : 0)
                .frame(width: model.wing, alignment: .center)
        }
        .frame(height: notch.height)
        .padding(.horizontal, model.hovering ? 6 : 0)
    }
}

// MARK: - Expanded

private struct ExpandedIsland: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        ZStack(alignment: .top) {
            switch model.page {
            case .player:
                PlayerPage(model: model).transition(pageTransition)
            case .weather:
                WeatherPage().padding(.top, model.notchSize.height + 6).transition(pageTransition)
            case .shelf:
                ShelfPage(model: model).padding(.top, model.notchSize.height + 6).transition(pageTransition)
            case .welcome:
                WelcomeCard(model: model).padding(.top, model.notchSize.height + 6).transition(.opacity)
            }
        }
        .padding(.horizontal, IslandModel.flare)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
    }

    private var pageTransition: AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .offset(x: 24)), removal: .opacity.combined(with: .offset(x: -24)))
    }
}

/// First launch: a hello card in the notch.
private struct WelcomeCard: View {
    @ObservedObject var model: IslandModel
    @State private var drawn: CGFloat = 0

    var body: some View {
        VStack(spacing: 8) {
            Text("hello")
                .font(.system(size: 54, weight: .semibold, design: .rounded))
                .foregroundStyle(LinearGradient(colors: [Color(red: 0.42, green: 0.55, blue: 1.0),
                                                         Color(red: 0.72, green: 0.45, blue: 0.95),
                                                         Color(red: 1.0, green: 0.55, blue: 0.62)],
                                                startPoint: .leading, endPoint: .trailing))
                .mask(alignment: .leading) {
                    GeometryReader { proxy in
                        Rectangle().frame(width: proxy.size.width * drawn)
                    }
                }
            Text("Welcome to Tente")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
            Button {
                model.finishWelcome()
                AppDelegate.shared?.showSettings()
            } label: {
                Text("Get Started")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(.white))
            }
            .buttonStyle(PressScaleStyle())
            .padding(.top, 4)
        }
        .onAppear { withAnimation(.easeInOut(duration: 1.6).delay(0.3)) { drawn = 1 } }
    }
}

// MARK: - Player

/// The open player, laid out on Canopy's measurements (360 × 184 pt):
/// cover top-left beside the notch, text under the notch, a thin progress
/// line with times, and centred transport controls. Scaled as a whole.
struct PlayerPage: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var music = NowPlaying.shared
    @ObservedObject var lyrics = Lyrics.shared
    @ObservedObject var prefs = Prefs.shared

    static let base = CGSize(width: 360, height: 184)

    var body: some View {
        let scale = CGFloat(prefs.playerScale)
        let size = model.expandedSize(for: .player)
        let width = (size.width - 2 * IslandModel.flare) / scale
        content(width: width)
            .frame(width: width, height: size.height / scale, alignment: .top)
            .scaleEffect(scale, anchor: .top)
            .frame(width: size.width - 2 * IslandModel.flare, height: size.height, alignment: .top)
    }

    private func content(width: CGFloat) -> some View {
        let accent = prefs.matchSongColor ? music.palette.accentColor : .white
        // Text starts just under the notch.
        let textTop = max(0, model.notchSize.height - 20)
        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 15) {
                Artwork(image: music.artwork, size: 58, corner: 13)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                    .opacity(music.isActive ? 1 : 0.8)
                VStack(alignment: .leading, spacing: 4) {
                    MarqueeText(text: music.title, font: .system(size: 13.5, weight: .semibold))
                    subtitle(accent: accent)
                }
                .padding(.top, textTop)
                Visualizer(playing: music.isPlaying && prefs.visualizer, color: accent, bars: 5, height: 13)
                    .opacity(prefs.visualizer ? 0.95 : 0)
                    .padding(.top, textTop + 2)
            }
            .frame(height: 64, alignment: .top)
            .padding(.top, 20)
            ScrubBar(accent: .white)
                .padding(.top, 9)
            ControlsRow(accent: accent, large: false)
                .padding(.top, 14)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 17)
    }

    @ViewBuilder
    private func subtitle(accent: Color) -> some View {
        if prefs.notchLyrics, music.isActive, !lyrics.lines.isEmpty {
            TimelineView(.periodic(from: .now, by: 0.4)) { context in
                Text(lyrics.currentLine(at: music.position(at: context.date)) ?? music.artist)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(accent.opacity(0.9))
                    .lineLimit(1)
                    .contentTransition(.opacity)
            }
        } else {
            Text(music.isActive ? music.artist : "Last played")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
        }
    }
}

/// A single line that scrolls slowly when it does not fit.
struct MarqueeText: View {
    let text: String
    let font: Font
    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0
    @State private var offset: CGFloat = 0

    private var overflows: Bool { textWidth > boxWidth + 1 && boxWidth > 0 }
    private let gap: CGFloat = 36

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                label
                if overflows {
                    Text("·").font(font).foregroundStyle(.white.opacity(0.5)).frame(width: gap)
                    label
                }
            }
            .offset(x: offset)
            .frame(width: proxy.size.width, alignment: .leading)
            .clipped()
            .onAppear { boxWidth = proxy.size.width; restart() }
            .onChange(of: proxy.size.width) { _, width in boxWidth = width; restart() }
        }
        .frame(height: 18)
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: overflows ? 0.04 : 0),
                                     .init(color: .black, location: overflows ? 0.92 : 1), .init(color: .clear, location: 1)],
                             startPoint: .leading, endPoint: .trailing))
        .onChange(of: text) { _, _ in restart() }
    }

    private var label: some View {
        Text(text)
            .font(font)
            .lineLimit(1)
            .fixedSize()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                if abs(width - textWidth) > 0.5 { textWidth = width; restart() }
            }
    }

    private func restart() {
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) { offset = 0 }
        guard overflows else { return }
        let distance = textWidth + gap
        let duration = Double(distance) / 28
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            guard overflows else { return }
            withAnimation(.linear(duration: duration).delay(0).repeatForever(autoreverses: false)) {
                offset = -distance
            }
        }
    }
}

struct ScrubBar: View {
    var accent: Color
    var showTimes = true
    @ObservedObject var music = NowPlaying.shared
    @State private var dragValue: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: music.isPlaying ? 0.5 : 3600)) { context in
            let duration = max(music.duration, 0.01)
            let position = dragValue ?? music.position(at: context.date)
            HStack(spacing: 10) {
                if showTimes { time(position).frame(width: 30, alignment: .leading) }
                GeometryReader { proxy in
                    let fraction = CGFloat(min(max(position / duration, 0), 1))
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.16))
                        Capsule().fill(accent.opacity(0.9)).frame(width: proxy.size.width * fraction)
                    }
                    .frame(height: dragValue == nil ? 4 : 7)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let f = min(max(value.location.x / proxy.size.width, 0), 1)
                            dragValue = Double(f) * duration
                        }
                        .onEnded { value in
                            let f = min(max(value.location.x / proxy.size.width, 0), 1)
                            music.seek(to: Double(f) * duration)
                            dragValue = nil
                        })
                    .animation(.easeOut(duration: 0.15), value: dragValue == nil)
                }
                .frame(height: 14)
                if showTimes { time(duration).frame(width: 30, alignment: .trailing) }
            }
        }
    }

    private func time(_ seconds: Double) -> some View {
        let total = Int(abs(seconds).rounded())
        let text = (seconds < 0 ? "-" : "") + String(format: "%d:%02d", total / 60, total % 60)
        return Text(text).font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.45))
    }
}

struct ControlsRow: View {
    var accent: Color
    var large: Bool
    @ObservedObject var music = NowPlaying.shared
    @ObservedObject var audio = AudioOutput.shared
    @ObservedObject var accessories = AccessoryMonitor.shared

    var body: some View {
        let big: CGFloat = large ? 30 : 25
        let small: CGFloat = large ? 20 : 18
        HStack(spacing: 0) {
            leftButton(size: small - 2)
                .frame(width: 44, alignment: .leading)
            Spacer()
            HStack(spacing: large ? 40 : 30) {
                button("backward.fill", size: small) { music.previous() }
                button(music.isPlaying ? "pause.fill" : "play.fill", size: big) { music.playPause() }
                    .contentTransition(.symbolEffect(.replace))
                button("forward.fill", size: small) { music.next() }
            }
            Spacer()
            outputButton(size: small)
                .frame(width: 44, alignment: .trailing)
                .padding(.trailing, 8)
        }
    }

    @ViewBuilder
    private func leftButton(size: CGFloat) -> some View {
        switch Prefs.shared.leftButton {
        case "heart":
            button(music.isLiked ? "heart.fill" : "heart", size: size, tint: music.isLiked ? accent : .white.opacity(0.45)) {
                music.toggleLike()
            }
        case "shuffle":
            button("shuffle", size: size, tint: music.shuffleOn ? accent : .white.opacity(0.45)) { music.toggleShuffle() }
        case "repeat":
            button("repeat", size: size, tint: music.repeatOn ? accent : .white.opacity(0.45)) { music.toggleRepeat() }
        default:
            Color.clear.frame(width: size, height: size)
        }
    }

    private func outputButton(size: CGFloat) -> some View {
        Menu {
            ForEach(audio.devices) { device in
                Button {
                    audio.select(device)
                } label: {
                    Label(device.name, systemImage: device.id == audio.current?.id ? "checkmark" : device.symbol)
                }
            }
        } label: {
            outputGlyph(size: size)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    @ViewBuilder
    private func outputGlyph(size: CGFloat) -> some View {
        if Prefs.shared.glyphInPlayer, let accessory = accessories.connected, audio.current?.isBluetooth ?? false {
            AccessoryGlyph(accessory: accessory, size: size + 6)
        } else {
            Image(systemName: audio.current.map { $0.isBuiltIn ? "headphones" : $0.symbol } ?? "headphones")
                .font(.system(size: size, weight: .regular))
                .foregroundStyle(.white.opacity(0.45))
        }
    }

    private func button(_ symbol: String, size: CGFloat, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: size + 14, height: size + 8)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
    }
}

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

// MARK: - Weather

struct WeatherPage: View {
    @ObservedObject var weather = WeatherService.shared
    @ObservedObject var prefs = Prefs.shared

    var body: some View {
        Group {
            if let report = weather.report {
                if prefs.weatherAltLayout { alternate(report) } else { standard(report) }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "location.slash").font(.system(size: 20))
                    Text("Allow location or set a city in Settings ▸ Weather")
                        .font(.system(size: 12)).multilineTextAlignment(.center)
                }
                .foregroundStyle(.white.opacity(0.6))
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 14)
    }

    private func standard(_ report: WeatherService.Report) -> some View {
        VStack(spacing: 10) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(report.place.isEmpty ? "Weather" : report.place)
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
                    Text(WeatherService.format(report.temperature))
                        .font(.system(size: 38, weight: .light, design: .rounded))
                    Text("\(report.summary)  H:\(WeatherService.format(report.high)) L:\(WeatherService.format(report.low))")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                Image(systemName: report.symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 40))
            }
            HStack {
                ForEach(report.hours) { hour in
                    VStack(spacing: 3) {
                        Text(hour.id.formatted(.dateTime.hour()))
                            .font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                        Image(systemName: hour.symbol).symbolRenderingMode(.multicolor).font(.system(size: 13))
                        Text(WeatherService.format(hour.temperature)).font(.system(size: 11, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func alternate(_ report: WeatherService.Report) -> some View {
        HStack(spacing: 18) {
            Image(systemName: report.symbol).symbolRenderingMode(.multicolor).font(.system(size: 52))
            VStack(alignment: .leading, spacing: 2) {
                Text(WeatherService.format(report.temperature)).font(.system(size: 44, weight: .semibold, design: .rounded))
                Text(report.summary).font(.system(size: 14, weight: .medium))
                Text("\(report.place)  ·  H:\(WeatherService.format(report.high)) L:\(WeatherService.format(report.low))")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
        }
    }
}
