import AppKit
import SwiftUI

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, media, lockScreen, sensory, battery, focus, weather, accessories, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .media: "Media"
        case .lockScreen: "Lock Screen"
        case .sensory: "Sensory"
        case .battery: "Battery"
        case .focus: "Focus"
        case .weather: "Weather"
        case .accessories: "Accessories"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .media: "play.fill"
        case .lockScreen: "lock.fill"
        case .sensory: "speaker.wave.1.fill"
        case .battery: "bolt.fill"
        case .focus: "moon.fill"
        case .weather: "cloud.fill"
        case .accessories: "airpods"
        case .about: "info.circle.fill"
        }
    }

    /// Extra words the search box matches.
    var keywords: String {
        switch self {
        case .general: "launch login menu bar hover haptic fullscreen screen capture notch size screens reset"
        case .media: "music spotify player lyrics button color source collapse pause visualizer"
        case .lockScreen: "glass card widgets awake lyrics sync art"
        case .sensory: "volume brightness overlay hud display"
        case .battery: "charger charging power"
        case .focus: "do not disturb sleep work"
        case .weather: "temperature location city celsius fahrenheit"
        case .accessories: "airpods galaxy buds samsung earbuds headphones output listening noise"
        case .about: "version update github"
        }
    }

    static let sections: [(String?, [SettingsPage])] = [
        (nil, [.general]),
        ("Music", [.media, .lockScreen]),
        ("Notch", [.sensory, .battery, .focus, .weather, .accessories]),
        ("Tente", [.about]),
    ]
}

struct SettingsRoot: View {
    @State private var page: SettingsPage = .general
    @State private var search = ""

    var body: some View {
        ZStack {
            SettingsBackdrop()
            HStack(spacing: 0) {
                Sidebar(page: $page, search: $search)
                    .frame(width: 330)
                    .background(Color.black.opacity(0.22))
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        PageHeader(symbol: page.symbol, title: page.title)
                        pageContent
                    }
                    .padding(.horizontal, 44)
                    .padding(.top, 64)
                    .padding(.bottom, 40)
                    .frame(maxWidth: 820, alignment: .leading)
                }
                .scrollIndicators(.automatic)
                .id(page)
            }
        }
        .environment(\.colorScheme, .dark)
        .frame(minWidth: 980, minHeight: 700)
    }

    @ViewBuilder
    private var pageContent: some View {
        switch page {
        case .general: GeneralPage()
        case .media: MediaPage()
        case .lockScreen: LockScreenPage()
        case .sensory: SensoryPage()
        case .battery: BatteryPage()
        case .focus: FocusPage()
        case .weather: WeatherSettingsPage()
        case .accessories: AccessoriesPage()
        case .about: AboutPage()
        }
    }
}

private struct Sidebar: View {
    @Binding var page: SettingsPage
    @Binding var search: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.6))
                TextField("Search", text: $search)
                    .textFieldStyle(.plain)
                    .font(.system(size: 18))
            }
            .padding(.horizontal, 18)
            .frame(height: 50)
            .background(Capsule().fill(.white.opacity(0.08)))
            .padding(.top, 52)
            .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(SettingsPage.sections.enumerated()), id: \.offset) { _, section in
                        let pages = section.1.filter(matches)
                        if !pages.isEmpty {
                            if let title = section.0 {
                                Text(title).font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.4))
                                    .padding(.leading, 12).padding(.top, 16).padding(.bottom, 4)
                            }
                            ForEach(pages) { item in
                                SidebarItem(item: item, selected: item == page) { page = item }
                            }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .padding(.horizontal, 18)
        .foregroundStyle(.white)
    }

    private func matches(_ item: SettingsPage) -> Bool {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return true }
        return item.title.lowercased().contains(query) || item.keywords.contains(query)
    }
}

private struct SidebarItem: View {
    let item: SettingsPage
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 18) {
            Image(systemName: item.symbol)
                .font(.system(size: 19, weight: .semibold))
                .frame(width: 50, height: 50)
                .background(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(LinearGradient(colors: [.white.opacity(0.14), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(.white.opacity(0.12)))
                )
            Text(item.title).font(.system(size: 20, weight: .semibold))
            Spacer()
        }
        .padding(8)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(.white.opacity(selected ? 0.1 : (hovering ? 0.04 : 0)))
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: action)
    }
}

// MARK: - Pages

private struct GeneralPage: View {
    @ObservedObject var prefs = Prefs.shared
    @State private var launch = Prefs.shared.launchesAtLogin
    @State private var confirmReset = false

    var body: some View {
        Card {
            ToggleRow(title: "Launch at Login", isOn: Binding(get: { launch }, set: { launch = $0; prefs.launchesAtLogin = $0 }))
            ToggleRow(title: "Menu Bar Icon", isOn: $prefs.showMenuBarIcon)
        }
        SectionLabel("Behavior")
        Card {
            ToggleRow(title: "Expand on Hover", isOn: $prefs.expandOnHover)
            SliderRow(title: "Hover Delay", value: $prefs.hoverDelay, range: 0...1, step: 0.05) {
                String(format: "%.2f s", $0)
            }
            SegmentRow(title: "Hover Shows", options: [.init("auto", "Auto"), .init("player", "Player"),
                                                       .init("weather", "Weather"), .init("shelf", "Shelf"),
                                                       .init("last", "Last")],
                       selection: $prefs.hoverPage)
            ToggleRow(title: "Haptic Touch", isOn: $prefs.haptics)
            ToggleRow(title: "Swipe Between Pages", isOn: $prefs.swipePages)
        }
        Footnote("Auto opens the player whenever there is a song — playing or last played — otherwise the shelf or weather. Last reopens the page you left it on.")
        Footnote("Swipe left across the open island to flip between the player, the weather page and the shelf.")
        SectionLabel("Visibility")
        Card {
            ToggleRow(title: "Hide in Fullscreen", isOn: $prefs.hideInFullscreen)
            ToggleRow(title: "Hide from Screen Capture", isOn: $prefs.hideFromCapture)
            SegmentRow(title: "Screens", options: [.init("notch", "Notch Display"), .init("all", "All")], selection: $prefs.screens)
            ToggleRow(title: "Simulate Notch", isOn: $prefs.simulateNotch)
        }
        Footnote("Simulate Notch draws the island on displays without a notch, like an external monitor.")
        SectionLabel("Tuning")
        Card {
            SliderRow(title: "Width", value: $prefs.notchWidthAdjust, range: -40...60) { "\($0 > 0 ? "+" : "")\(Int($0)) pt" }
            SliderRow(title: "Height", value: $prefs.notchHeightAdjust, range: -8...12) { "\($0 > 0 ? "+" : "")\(Int($0)) pt" }
        }
        Footnote("Nudge the pill's size until the red outline matches your physical notch exactly.")
            .onChange(of: prefs.notchWidthAdjust) { _, _ in AppDelegate.shared?.notch.flashTuningOutline() }
            .onChange(of: prefs.notchHeightAdjust) { _, _ in AppDelegate.shared?.notch.flashTuningOutline() }
        Card {
            Row(title: "Reset All Settings") {
                Button("Reset…") { confirmReset = true }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
            }
        }
        Footnote("Returns every preference to its default. Launch at Login is not affected.")
            .alert("Reset all settings?", isPresented: $confirmReset) {
                Button("Reset", role: .destructive) { prefs.resetAll() }
                Button("Cancel", role: .cancel) {}
            }
    }
}

private struct MediaPage: View {
    @ObservedObject var prefs = Prefs.shared

    var body: some View {
        Card { ToggleRow(title: "Media Player", isOn: $prefs.mediaPlayer) }
        StylePicker(title: "Source", options: [
            .init(id: "auto", title: "Auto", preview: AnyView(
                Image(systemName: "person.2.wave.2.fill").font(.system(size: 40)).foregroundStyle(.white))),
            .init(id: "spotify", title: "Spotify", preview: AnyView(AppIconView(bundleID: "com.spotify.client"))),
            .init(id: "music", title: "Music", preview: AnyView(AppIconView(bundleID: "com.apple.Music"))),
        ], selection: $prefs.mediaSource)
        Footnote("Auto shows whatever app is playing music. Pick Spotify or Music to only ever show that app.")
        StylePicker(title: "Left Button", options: [
            .init(id: "heart", title: "Like", preview: AnyView(symbolTile("heart.fill"))),
            .init(id: "shuffle", title: "Shuffle", preview: AnyView(symbolTile("shuffle"))),
            .init(id: "repeat", title: "Repeat", preview: AnyView(symbolTile("repeat"))),
            .init(id: "none", title: "None", preview: AnyView(symbolTile("nosign"))),
        ], selection: $prefs.leftButton, height: 170)
        Footnote("Pick what the player's left button does, or None to leave the slot empty. The right button always switches your audio output.")
        SectionLabel("Appearance")
        Card {
            SegmentRow(title: "Player", options: [.init("black", "Black"), .init("glass", "Liquid Glass")], selection: $prefs.playerStyle)
            if prefs.playerStyle == "glass" {
                SliderRow(title: "Refraction", value: $prefs.glassRefraction, range: 0...3, step: 0.1) { String(format: "%.1f×", $0) }
                SliderRow(title: "Rainbow", value: $prefs.glassRainbow, range: 0...3, step: 0.1) { String(format: "%.1f×", $0) }
                SliderRow(title: "Frost", value: $prefs.glassFrost, range: 0...4, step: 0.1) { String(format: "%.1f×", $0) }
                SliderRow(title: "Rim Light", value: $prefs.glassRim, range: 0...3, step: 0.1) { String(format: "%.1f×", $0) }
            }
            SliderRow(title: "Player Size", value: $prefs.playerScale, range: 0.8...1.3, step: 0.05) { "\(Int($0 * 100))%" }
            SliderRow(title: "Player Width", value: $prefs.playerExtraWidth, range: -40...120, step: 5) {
                "\($0 > 0 ? "+" : "")\(Int($0)) pt"
            }
            ToggleRow(title: "Match Song Color", isOn: $prefs.matchSongColor)
            ToggleRow(title: "Visualizer", isOn: $prefs.visualizer)
            ToggleRow(title: "Lyrics", isOn: $prefs.notchLyrics)
        }
        Footnote("Match Song Color spreads the cover's colours into the black player. Liquid Glass sees what is really behind it. Each glass slider multiplies Apple's own value (1× = Apple's default).")
        SectionLabel("Behavior")
        Card {
            SegmentRow(title: "Collapse on Pause", options: [.init("instant", "Instantly"), .init("delay", "After Delay"), .init("never", "Never")],
                       selection: $prefs.collapseOnPause)
        }
        Footnote("Hide the player when music pauses — instantly, after a delay, or never.")
    }

    private func symbolTile(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 26, weight: .semibold))
            .frame(width: 70, height: 70)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.black.opacity(0.35)))
            .foregroundStyle(.white)
    }
}

struct AppIconView: View {
    let bundleID: String

    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 68, height: 68)
        } else {
            Image(systemName: "app.dashed").font(.system(size: 40)).foregroundStyle(.white.opacity(0.6))
        }
    }
}

private struct LockScreenPage: View {
    @ObservedObject var prefs = Prefs.shared

    var body: some View {
        Card { ToggleRow(title: "Lock Screen Player", isOn: $prefs.lockScreen) }
        LockPreview()
        Card {
            Row(title: "Glass Style") { EmptyView() }
            HStack(spacing: 18) {
                glassButton("clear", "Clear")
                glassButton("frosted", "Frosted")
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 20)
        }
        Card {
            ToggleRow(title: "Glass Card", isOn: $prefs.glassCard)
            SliderRow(title: "Card Position", value: $prefs.cardPosition, range: 0.12...0.7, step: 0.01) { value in
                abs(value - 0.36) < 0.015 ? "Default" : "\(Int(value * 100))%"
            }
            ToggleRow(title: "Widgets", isOn: $prefs.lockWidgets)
            ToggleRow(title: "Full Art", isOn: $prefs.fullArt)
            if prefs.fullArt {
                ToggleRow(title: "Animated Covers", isOn: $prefs.motionArt)
            }
        }
        if prefs.fullArt {
            Footnote("Animated covers come from Apple Music when the album has one. Click the cover or the background to go back to the normal lock screen.")
        }
        Card { ToggleRow(title: "Keep Awake", isOn: $prefs.keepAwake) }
        Footnote("Keeps the display on while the Mac is locked and music is playing.")
        Card {
            ToggleRow(title: "Lyrics", isOn: $prefs.lockLyrics)
            SliderRow(title: "Sync", value: $prefs.lyricsSync, range: -1500...1500, step: 50) { "\(Int($0)) ms" }
        }
        Footnote("Lyrics come from LRCLIB. Move Sync if they run early or late.")
    }

    private func glassButton(_ value: String, _ label: String) -> some View {
        let selected = prefs.glassStyle == value
        return Text(label)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.white.opacity(selected ? 0.95 : 0.55))
            .frame(maxWidth: .infinity, minHeight: 58)
            .background {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(.white.opacity(selected ? 0.14 : 0.03))
                    .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.white.opacity(selected ? 0.35 : 0.12), lineWidth: 1.5))
            }
            .contentShape(Rectangle())
            .onTapGesture { withAnimation { prefs.glassStyle = value } }
    }
}

/// The desktop picture with a clock and a mini card, as a preview.
private struct LockPreview: View {
    @ObservedObject var prefs = Prefs.shared
    @State private var wallpaper: NSImage?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let image = wallpaper {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                } else {
                    PickerArt()
                }
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(context.date.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 70, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.25), radius: 10)
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 50)
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(.clear)
                    .glassEffect(prefs.glassStyle == "frosted" ? .regular : .clear,
                                 in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .frame(width: 200, height: 90)
                    .opacity(prefs.glassCard ? 1 : 0.25)
                    .position(x: proxy.size.width / 2, y: proxy.size.height * (1 - prefs.cardPosition) - 10)
            }
        }
        .frame(height: 400)
        .task {
            guard wallpaper == nil, let url = NSScreen.main.flatMap({ NSWorkspace.shared.desktopImageURL(for: $0) }) else { return }
            let image = await Task.detached { NSImage(contentsOf: url) }.value
            wallpaper = image
        }
        .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous).strokeBorder(.white.opacity(0.3), lineWidth: 2))
    }
}

private struct SensoryPage: View {
    @ObservedObject var prefs = Prefs.shared

    var body: some View {
        SectionLabel("Style")
        Card {
            SegmentRow(title: "Style", options: [.init("notch", "Notch"), .init("apple", "Apple Style")], selection: $prefs.sensoryStyle)
        }
        SectionLabel("Overlays")
        Card {
            ToggleRow(title: "Brightness", symbol: "display", isOn: $prefs.brightnessOverlay)
            ToggleRow(title: "Volume", symbol: "speaker.wave.1.fill", isOn: $prefs.volumeOverlay)
        }
        SectionLabel("Appearance")
        Card {
            ToggleRow(title: "Match Song Color", isOn: $prefs.sensoryMatchColor)
            SegmentRow(title: "Label Style", options: [.init("icon", "Icon"), .init("name", "Name")], selection: $prefs.labelStyle)
        }
        Footnote("Icon shows the display / speaker symbol in the overlay; Name shows \"Display\" or \"Volume\" as text.")
        Card {
            SliderRow(title: "Overlay Duration", value: $prefs.sensoryDuration, range: 1...8) { "\(Int($0)) sec" }
        }
    }
}

private struct BatteryPage: View {
    @ObservedObject var prefs = Prefs.shared

    var body: some View {
        Card { ToggleRow(title: "Charger Connect", isOn: $prefs.chargerOverlay) }
        StylePicker(title: "Battery Style", options: [
            .init(id: "26", title: "macOS 26", preview: AnyView(BatteryIcon(percent: 80, charging: true, style: "26").scaleEffect(1.8))),
            .init(id: "27", title: "macOS 27", preview: AnyView(BatteryIcon(percent: 80, charging: true, style: "27").scaleEffect(1.8))),
        ], selection: $prefs.batteryStyle)
        Card {
            SliderRow(title: "Overlay Duration", value: $prefs.batteryDuration, range: 1...10) { "\(Int($0)) sec" }
        }
    }
}

private struct FocusPage: View {
    @ObservedObject var prefs = Prefs.shared
    @ObservedObject var focus = FocusMonitor.shared

    var body: some View {
        if !focus.hasAccess {
            Card {
                Row(title: "Full Disk Access needed", symbol: "lock.shield") {
                    Button("Open Settings") { focus.requestAccess() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                }
            }
            Footnote("macOS keeps the active Focus in a protected folder. Give Tente Full Disk Access so it can see which Focus is on.")
        }
        Card {
            ToggleRow(title: "Focus Overlay", isOn: $prefs.focusOverlay)
            ToggleRow(title: "Focus on Lock Screen", isOn: $prefs.focusOnLockScreen)
        }
        Footnote("Show an overlay in the pill when a Focus mode turns on or off.")
        SectionLabel("While in Focus, also show")
        Card {
            ToggleRow(title: "Sensory Overlay", isOn: $prefs.focusAllowsSensory)
            ToggleRow(title: "Battery Overlay", isOn: $prefs.focusAllowsBattery)
            ToggleRow(title: "Accessory Overlay", isOn: $prefs.focusAllowsAccessories)
        }
        Footnote("Overlays switched off here stay hidden while a Focus mode is active.")
    }
}

private struct WeatherSettingsPage: View {
    @ObservedObject var prefs = Prefs.shared
    @ObservedObject var weather = WeatherService.shared
    @State private var city = Prefs.shared.weatherCity

    var body: some View {
        Card {
            ToggleRow(title: "Weather", isOn: $prefs.weather)
            SegmentRow(title: "Unit", options: [.init("c", "°C"), .init("f", "°F")], selection: $prefs.weatherUnit)
            ToggleRow(title: "Detailed View", isOn: Binding(get: { !prefs.weatherAltLayout }, set: { prefs.weatherAltLayout = !$0 }))
        }
        Footnote("Show the weather page in an alternate layout instead of the default widget style.")
        SectionLabel("Location")
        Card {
            Row(title: "Precise Location") {
                Button(weather.authorization == .authorizedAlways ? "Allowed" : "Allow") { weather.requestLocation() }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(weather.authorization == .authorizedAlways)
            }
            Row(title: "City") {
                TextField("Use location", text: $city)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16))
                    .multilineTextAlignment(.trailing)
                    .frame(width: 220)
                    .onSubmit { prefs.weatherCity = city }
            }
        }
        Footnote("Type a city and press Return to use it instead of your location. Weather data by Open-Meteo.")
        if let report = weather.report {
            Card {
                Row(title: report.place.isEmpty ? "Now" : report.place, symbol: report.symbol) {
                    Text("\(WeatherService.format(report.temperature))  \(report.summary)")
                        .font(.system(size: 16, weight: .medium))
                }
            }
        }
    }
}

private struct AccessoriesPage: View {
    @ObservedObject var prefs = Prefs.shared

    var body: some View {
        Card {
            ToggleRow(title: "Accessory Connect", isOn: $prefs.accessoryConnect)
            ToggleRow(title: "Output Change", isOn: $prefs.outputChange)
            ToggleRow(title: "Listening Mode", isOn: $prefs.listeningMode)
            SliderRow(title: "Overlay Duration", value: $prefs.accessoryDuration, range: 1...8) { "\(Int($0)) sec" }
        }
        Footnote("Listening Mode shows when your Galaxy Buds switch between noise cancelling and ambient sound.")
        StylePicker(title: "Accessory Style", options: [
            .init(id: "single", title: "Single", preview: AnyView(HStack(spacing: 30) {
                Image(systemName: Symbol.earbuds(.airPods, single: true)).font(.system(size: 34)).foregroundStyle(.white)
                GalaxyBudsGlyph(single: true, size: 46)
            }.id(prefs.budsColor + "s"))),
            .init(id: "pair", title: "Pair", preview: AnyView(HStack(spacing: 30) {
                Image(systemName: Symbol.earbuds(.airPods, single: false)).font(.system(size: 34)).foregroundStyle(.white)
                GalaxyBudsGlyph(single: false, size: 46)
            }.id(prefs.budsColor + "p"))),
        ], selection: $prefs.accessoryStyle)
        SectionLabel("Galaxy Buds")
        Card {
            SegmentRow(title: "Color", options: [.init("graphite", "Graphite"), .init("white", "White"),
                                                 .init("olive", "Olive"), .init("lavender", "Lavender")],
                       selection: $prefs.budsColor)
        }
        Footnote("Battery for Galaxy Buds is read over Samsung's own Bluetooth channel. Quit other Galaxy Buds apps on this Mac, or they will hold the channel.")
        Card { ToggleRow(title: "3D Glyph in Media Player", isOn: $prefs.glyphInPlayer) }
    }
}

private struct AboutPage: View {
    var body: some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        Card {
            Row(title: "Current Version") { Text(version).font(.system(size: 16, weight: .medium)).foregroundStyle(.white.opacity(0.7)) }
            Row(title: "Latest Build") {
                Button("Open on GitHub") {
                    NSWorkspace.shared.open(URL(string: "https://github.com/parobitaagency/tente/releases/latest")!)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        }
        Footnote("Tente is a personal Dynamic Island for the Mac. Now-playing data via MediaRemoteAdapter (BSD-3), lyrics via LRCLIB, weather via Open-Meteo.")
        Card {
            Row(title: "Quit Tente") {
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.bordered).controlSize(.large)
            }
        }
    }
}
