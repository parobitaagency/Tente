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
        let shape = IslandShape(topRadius: tall ? 14 : 6, bottomRadius: expanded ? 34 : (tall ? 26 : 12))

        ZStack(alignment: .top) {
            background(shape: shape, mode: mode)
            content(mode: mode)
                .frame(width: size.width, height: size.height, alignment: .top)
                .clipShape(shape)
            if model.showTuningOutline {
                IslandShape(topRadius: 6, bottomRadius: 12)
                    .stroke(Color.red, lineWidth: 1.5)
                    .frame(width: model.notchSize.width, height: model.notchSize.height)
            }
        }
        .frame(width: size.width, height: size.height)
        .opacity(hidden(mode) ? 0 : 1)
        .shadow(color: .black.opacity(expanded ? 0.4 : 0), radius: 20, y: 8)
        .animation(IslandModel.spring, value: mode)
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

    @ViewBuilder
    private func background(shape: IslandShape, mode: IslandMode) -> some View {
        let glass = mode == .expanded && prefs.playerStyle == "glass"
        ZStack {
            if glass {
                Color.clear.glassEffect(.regular.tint(.black.opacity(0.35)), in: shape)
            } else {
                shape.fill(Color.black)
            }
            if mode == .expanded, model.page == .player, prefs.matchSongColor, music.hasTrack {
                LinearGradient(colors: music.palette.gradientColors.map { $0.opacity(0.55) } + [.clear],
                               startPoint: .bottom, endPoint: .top)
                    .clipShape(shape)
                    .transition(.opacity)
            }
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
            Visualizer(playing: music.isPlaying,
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
        let notch = model.notchSize
        VStack(spacing: 0) {
            HStack {
                TopLeftLabel(model: model)
                Spacer(minLength: notch.width + 20)
                PageDots(model: model)
            }
            .padding(.horizontal, 24)
            .frame(height: notch.height)

            ZStack {
                switch model.page {
                case .player: PlayerPage(model: model).transition(pageTransition)
                case .weather: WeatherPage().transition(pageTransition)
                case .shelf: ShelfPage(model: model).transition(pageTransition)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(.white)
    }

    private var pageTransition: AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .offset(x: 30)), removal: .opacity.combined(with: .offset(x: -30)))
    }
}

private struct TopLeftLabel: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var music = NowPlaying.shared

    var body: some View {
        switch model.page {
        case .player:
            if let icon = music.appIcon {
                Image(nsImage: icon).resizable().frame(width: 16, height: 16)
            }
        case .weather:
            Image(systemName: "cloud.sun.fill").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
        case .shelf:
            Image(systemName: "tray.fill").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
        }
    }
}

private struct PageDots: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        let pages = model.availablePages
        if pages.count > 1 {
            HStack(spacing: 5) {
                ForEach(pages, id: \.self) { page in
                    Circle()
                        .fill(.white.opacity(page == model.page ? 0.9 : 0.3))
                        .frame(width: 5, height: 5)
                        .onTapGesture {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { model.page = page }
                        }
                }
            }
        }
    }
}

// MARK: - Player

struct PlayerPage: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var music = NowPlaying.shared
    @ObservedObject var lyrics = Lyrics.shared
    @ObservedObject var accessories = AccessoryMonitor.shared

    var body: some View {
        let accent = Prefs.shared.matchSongColor ? music.palette.accentColor : .white
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                Artwork(image: music.artwork, size: 62, corner: 14)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(music.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text(music.artist).font(.system(size: 13)).foregroundStyle(.white.opacity(0.62)).lineLimit(1)
                    if Prefs.shared.notchLyrics, !lyrics.lines.isEmpty {
                        TimelineView(.periodic(from: .now, by: 0.4)) { context in
                            Text(lyrics.currentLine(at: music.position(at: context.date)) ?? "♪")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(accent)
                                .lineLimit(1)
                                .contentTransition(.opacity)
                                .animation(.easeInOut(duration: 0.25), value: lyrics.currentIndex(at: music.position(at: context.date)))
                        }
                    }
                }
                Spacer(minLength: 8)
                Visualizer(playing: music.isPlaying, color: accent, bars: 5, height: 20)
                    .opacity(Prefs.shared.visualizer ? 1 : 0)
            }
            ScrubBar(accent: accent)
            ControlsRow(accent: accent, large: false)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 14)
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
            HStack(spacing: 8) {
                if showTimes { time(position).frame(width: 38, alignment: .trailing) }
                GeometryReader { proxy in
                    let fraction = CGFloat(min(max(position / duration, 0), 1))
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule().fill(accent.opacity(0.95)).frame(width: proxy.size.width * fraction)
                    }
                    .frame(height: dragValue == nil ? 5 : 8)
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
                if showTimes { time(-(duration - position)).frame(width: 38, alignment: .leading) }
            }
        }
    }

    private func time(_ seconds: Double) -> some View {
        let total = Int(abs(seconds).rounded())
        let text = (seconds < 0 ? "-" : "") + String(format: "%d:%02d", total / 60, total % 60)
        return Text(text).font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.55))
    }
}

struct ControlsRow: View {
    var accent: Color
    var large: Bool
    @ObservedObject var music = NowPlaying.shared
    @ObservedObject var audio = AudioOutput.shared
    @ObservedObject var accessories = AccessoryMonitor.shared

    var body: some View {
        let big: CGFloat = large ? 30 : 24
        let small: CGFloat = large ? 20 : 16
        HStack {
            leftButton(size: small)
                .frame(width: 36)
            Spacer()
            HStack(spacing: large ? 38 : 30) {
                button("backward.fill", size: small + 2) { music.previous() }
                button(music.isPlaying ? "pause.fill" : "play.fill", size: big) { music.playPause() }
                    .contentTransition(.symbolEffect(.replace))
                button("forward.fill", size: small + 2) { music.next() }
            }
            Spacer()
            outputButton(size: small)
                .frame(width: 36)
        }
    }

    @ViewBuilder
    private func leftButton(size: CGFloat) -> some View {
        switch Prefs.shared.leftButton {
        case "heart":
            button(music.isLiked ? "heart.fill" : "heart", size: size, tint: music.isLiked ? accent : .white.opacity(0.75)) {
                music.toggleLike()
            }
        case "shuffle":
            button("shuffle", size: size, tint: music.shuffleOn ? accent : .white.opacity(0.6)) { music.toggleShuffle() }
        case "repeat":
            button("repeat", size: size, tint: music.repeatOn ? accent : .white.opacity(0.6)) { music.toggleRepeat() }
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
        if Prefs.shared.glyphInPlayer, let accessory = accessories.connected,
           audio.current?.isBluetooth ?? false {
            AccessoryGlyph(accessory: accessory, size: size + 6)
        } else {
            Image(systemName: audio.current?.isBuiltIn ?? true ? "airplay.audio" : (audio.current?.symbol ?? "airplay.audio"))
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
        }
    }

    private func button(_ symbol: String, size: CGFloat, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size + 14, height: size + 10)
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
