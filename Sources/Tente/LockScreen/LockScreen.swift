import AVFoundation
import AppKit
import Combine
import IOKit.pwr_mgt
import SkyLightWindow
import SwiftUI

/// A now-playing card on the macOS lock screen, in Liquid Glass.
///
/// The windows join the SkyLight space that sits above the lock screen
/// (private API, may break with macOS updates). The card takes clicks for
/// the controls; the optional artwork background takes none, so the
/// password field and Touch ID keep working.
private final class LockPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(frame: NSRect, level: NSWindow.Level, clickThrough: Bool) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = clickThrough
        self.level = level
        appearance = NSAppearance(named: .darkAqua)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        alphaValue = 0
    }
}

private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Full Art's cover and background: only a real click (press and release
/// in place, quickly) goes back to the normal lock screen.
private final class ClickToDismissHostingView<Content: View>: NSHostingView<Content> {
    var onClick: (() -> Void)?
    private var down: NSEvent?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        down = event.type == .leftMouseDown && event.clickCount >= 1 ? event : nil
    }

    override func mouseUp(with event: NSEvent) {
        defer { down = nil }
        guard let down, event.type == .leftMouseUp, event.clickCount >= 1,
              event.timestamp - down.timestamp < 0.8,
              hypot(event.locationInWindow.x - down.locationInWindow.x,
                    event.locationInWindow.y - down.locationInWindow.y) < 8 else { return }
        onClick?()
    }
}

/// What the lock screen windows show right now (the card reads it).
@MainActor
final class LockLayout: ObservableObject {
    static let shared = LockLayout()
    /// Full Art is up: big animated cover, cover-tinted clock.
    @Published var fullArt = false
    /// A motion cover exists, so the card's small cover can bring Full Art back.
    @Published var canExpand = false
    var expand: (() -> Void)?
}

private enum SkyLight {
    typealias RemoveWindows = @convention(c) (Int32, CFArray, CFArray) -> Int32
    static let remove: RemoveWindows? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW),
              let symbol = dlsym(handle, "SLSRemoveWindowsFromSpaces") else { return nil }
        return unsafeBitCast(symbol, to: RemoveWindows.self)
    }()

    @MainActor static func add(_ window: NSWindow) {
        SkyLightOperator.shared.delegateWindow(window)
    }

    @MainActor static func removeFromSky(_ window: NSWindow) {
        let sky = SkyLightOperator.shared
        _ = remove?(sky.connection, [window.windowNumber] as CFArray, [sky.space] as CFArray)
    }
}

@MainActor
final class LockScreenPlayer {
    static let shared = LockScreenPlayer()

    private var background: LockPanel?
    private var art: LockPanel?
    private var widgets: LockPanel?
    private var card: LockPanel?
    private var screenFrame: NSRect = .zero
    private(set) var isLocked = false
    /// Clicking the cover or the background brings back the normal lock
    /// screen; clicking the card's cover brings Full Art back.
    private var fullArtDismissed = false
    private var awakeAssertion: IOPMAssertionID = 0
    private var cancellables = Set<AnyCancellable>()

    static let cardSize = CGSize(width: 340, height: 158)

    func start() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isLocked = true
                self?.fullArtDismissed = false
                self?.update()
            }
        }
        center.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isLocked = false
                self?.update()
            }
        }
        NowPlaying.shared.$title
            .map { !$0.isEmpty }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.update() } }
            .store(in: &cancellables)
        NowPlaying.shared.$isPlaying
            .removeDuplicates()
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.updateAwake() } }
            .store(in: &cancellables)
        // A song with (or without) a motion cover came on while locked.
        MotionArtwork.shared.$url
            .map { $0 != nil }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.applyMode(animated: true) } }
            .store(in: &cancellables)
        Prefs.shared.didChange
            .sink { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.isLocked else { return }
                    self.hide(animated: false)
                    self.update()
                }
            }
            .store(in: &cancellables)
        LockLayout.shared.expand = { [weak self] in self?.expandFullArt() }
    }

    private var shouldShow: Bool {
        isLocked && Prefs.shared.lockScreen && NowPlaying.shared.hasTrack
    }

    /// Like Canopy, Full Art only for covers Apple Music animates: a still
    /// cover blown up to the whole screen looks soft and blocky.
    private var hasMotion: Bool { Prefs.shared.fullArt && MotionArtwork.shared.url != nil }
    private var showsFullArt: Bool { hasMotion && !fullArtDismissed }

    /// Back to the plain lock screen (system clock, password field).
    private func dismissFullArt() {
        guard showsFullArt else { return }
        fullArtDismissed = true
        applyMode(animated: true)
    }

    /// The card's cover was clicked: Full Art again.
    private func expandFullArt() {
        guard hasMotion, fullArtDismissed else { return }
        fullArtDismissed = false
        applyMode(animated: true)
    }

    private func update() {
        if shouldShow { show() } else { hide(animated: isLocked) }
        updateAwake()
    }

    /// Keeps the display on while locked and playing, if asked to.
    private func updateAwake() {
        let want = isLocked && Prefs.shared.keepAwake && NowPlaying.shared.isPlaying
        if want, awakeAssertion == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertionTypeNoDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                        "Tente lock screen player" as CFString, &awakeAssertion)
        } else if !want, awakeAssertion != 0 {
            IOPMAssertionRelease(awakeAssertion)
            awakeAssertion = 0
        }
    }

    /// The card and widgets, made once per lock. Switching to and from Full
    /// Art only moves the card: recreating it cross-faded two glass cards,
    /// which flashed white and purple.
    private func show() {
        guard card == nil,
              let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        screenFrame = screen.frame
        let frame = screenFrame

        // Widgets sit just under the system clock.
        if Prefs.shared.lockWidgets {
            let size = CGSize(width: 520, height: 34)
            let widgetFrame = NSRect(x: frame.midX - size.width / 2, y: frame.maxY - frame.height * 0.262,
                                     width: size.width, height: size.height)
            let window = LockPanel(frame: widgetFrame, level: .mainMenu + 2, clickThrough: true)
            window.contentView = NSHostingView(rootView: LockWidgets())
            window.setFrame(widgetFrame, display: false)
            present(window)
            widgets = window
        }

        let full = showsFullArt
        let window = LockPanel(frame: cardFrame(fullArt: full), level: .mainMenu + 2, clickThrough: false)
        window.contentView = FirstClickHostingView(rootView: LockCard())
        window.setFrame(cardFrame(fullArt: full), display: false)
        card = window
        applyMode(animated: false)
        present(window)
    }

    private func cardFrame(fullArt: Bool) -> NSRect {
        let frame = screenFrame
        let size = Self.cardSize
        let prefs = Prefs.shared
        let position = fullArt ? min(prefs.cardPosition, 0.2) : min(max(prefs.cardPosition, 0.12), 0.7)
        return NSRect(x: frame.midX - size.width / 2, y: frame.minY + frame.height * position,
                      width: size.width, height: size.height)
    }

    /// Full Art on or off, without touching the card's glass: the cover
    /// and background fade, the card glides to its place.
    private func applyMode(animated: Bool) {
        let layout = LockLayout.shared
        layout.canExpand = hasMotion
        guard let card, isLocked else { return }
        let full = showsFullArt
        MotionArtwork.shared.setActive(full)
        if full == layout.fullArt, (background != nil) == full { return }
        layout.fullArt = full

        let target = cardFrame(fullArt: full)
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.4
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                card.animator().setFrame(target, display: true)
            }
        } else {
            card.setFrame(target, display: true)
        }

        if full {
            guard background == nil else { return }
            let frame = screenFrame
            let window = LockPanel(frame: frame, level: .mainMenu + 1, clickThrough: false)
            let host = ClickToDismissHostingView(rootView: LockArtBackground())
            host.onClick = { [weak self] in self?.dismissFullArt() }
            window.contentView = host
            window.setFrame(frame, display: false)
            present(window)
            background = window

            let top = frame.maxY - frame.height * 0.28
            let bottom = target.maxY + 24
            let side = (min(360, max(160, top - bottom))).rounded()
            let artFrame = NSRect(x: (frame.midX - side / 2).rounded(), y: (bottom + (top - bottom - side) / 2).rounded(),
                                  width: side, height: side)
            let artWindow = LockPanel(frame: artFrame, level: .mainMenu + 2, clickThrough: false)
            let artHost = ClickToDismissHostingView(rootView: LockArtwork())
            artHost.onClick = { [weak self] in self?.dismissFullArt() }
            artWindow.contentView = artHost
            artWindow.setFrame(artFrame, display: false)
            present(artWindow)
            art = artWindow
        } else {
            for window in [background, art].compactMap({ $0 }) {
                close(window, animated: animated)
            }
            background = nil
            art = nil
        }
    }

    private func present(_ window: LockPanel) {
        window.orderFrontRegardless()
        SkyLight.add(window)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.35
            window.animator().alphaValue = 1
        }
    }

    private func close(_ window: LockPanel, animated: Bool) {
        let finish = {
            SkyLight.removeFromSky(window)
            window.orderOut(nil)
            window.close()
        }
        if animated {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.3
                window.animator().alphaValue = 0
            }, completionHandler: { MainActor.assumeIsolated(finish) })
        } else {
            finish()
        }
    }

    private func hide(animated: Bool) {
        MotionArtwork.shared.setActive(false)
        LockLayout.shared.fullArt = false
        for window in [background, art, widgets, card].compactMap({ $0 }) {
            close(window, animated: animated)
        }
        background = nil
        art = nil
        widgets = nil
        card = nil
    }
}

// MARK: - Views

/// Full Art: the cover fills the screen, like Canopy.
///
/// Measured on a locked Mac (2 Dec 2026, probe windows at space levels
/// 200–400): the lock screen is opaque and draws its wallpaper, clock and
/// password field in one layer. Only space levels above it (350, 400) show
/// at all, and those cover the system clock. So this window covers the
/// clock and draws its own in the same place, tinted with the cover.
/// Like Canopy it covers the whole screen, so the avatar and password field
/// are hidden underneath; Touch ID and typing the password still work.
private struct LockArtBackground: View {
    @ObservedObject var music = NowPlaying.shared
    @ObservedObject var motion = MotionArtwork.shared

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                ZStack {
                    Color.black
                    if let image = music.artwork {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped()
                            .id(ObjectIdentifier(image))
                            .transition(.opacity)
                    }
                    // Apple Music's animated cover, sharp, over the still one.
                    if let player = motion.player {
                        MotionVideo(player: player)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                    }
                    Color.black.opacity(0.12)
                }
                .animation(.easeInOut(duration: 0.45), value: music.artwork.map(ObjectIdentifier.init))
                LockClock(height: proxy.size.height)
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }
}

/// Date and time where the system draws them (measured on this Mac's lock
/// screen), tinted with the cover. Redraws once a minute, only while locked.
private struct LockClock: View {
    let height: CGFloat
    @ObservedObject var music = NowPlaying.shared

    private static let timeFormat = DateFormatter.dateFormat(fromTemplate: "jjmm", options: 0, locale: .current) ?? "HH:mm"
    private static let dateFormat = (DateFormatter.dateFormat(fromTemplate: "EEEMMMd", options: 0, locale: .current)
        ?? "EEE MMM d").replacingOccurrences(of: ",", with: "")

    var body: some View {
        let tint = Color(nsColor: music.palette.accent.liftedForDarkBackground())
        TimelineView(.everyMinute) { context in
            ZStack(alignment: .top) {
                Text(Self.format(context.date, Self.dateFormat))
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(maxWidth: .infinity)
                    .frame(height: 34)
                    .offset(y: height * 0.107 - 17)
                Text(Self.format(context.date, Self.timeFormat))
                    .font(.system(size: 130, weight: .semibold))
                    .foregroundStyle(LinearGradient(colors: [tint.opacity(0.95), tint.opacity(0.72)],
                                                    startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(0.22), radius: 10, y: 3)
                    .frame(maxWidth: .infinity)
                    .frame(height: 150)
                    .offset(y: height * 0.186 - 75)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private static func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}

/// The cover, large and rounded, for Full Art; animated when Apple Music
/// has a motion cover. A click goes back to the normal lock screen.
private struct LockArtwork: View {
    @ObservedObject var music = NowPlaying.shared
    @ObservedObject var motion = MotionArtwork.shared

    var body: some View {
        GeometryReader { proxy in
            // Fills its window exactly. No shadow: it spilled past the
            // window and was cut into a grey square frame around the cover.
            let side = proxy.size.width
            ZStack {
                Artwork(image: music.artwork, size: side, corner: 14)
                if let player = motion.player {
                    // Rounded by the layer itself: SwiftUI's clipShape does
                    // not reliably clip an AppKit view, which left one corner
                    // square.
                    MotionVideo(player: player, cornerRadius: 14)
                        .frame(width: side, height: side)
                }
            }
        }
    }
}

/// Weather, Mac battery, earbuds battery and Focus, in a line under the clock.
private struct LockWidgets: View {
    @ObservedObject var prefs = Prefs.shared
    @ObservedObject var weather = WeatherService.shared
    @ObservedObject var battery = BatteryMonitor.shared
    @ObservedObject var focus = FocusMonitor.shared
    @ObservedObject var accessories = AccessoryMonitor.shared

    var body: some View {
        HStack(spacing: 22) {
            if prefs.weather, let report = weather.report {
                item(report.symbol, WeatherService.format(report.temperature))
            }
            if battery.hasBattery {
                item(battery.charging ? "bolt.fill" : "battery.75percent", "\(battery.percent)%")
            }
            if let buds = accessories.connected, let level = buds.headline {
                item("headphones", "\(level)%")
            }
            if prefs.focusOnLockScreen, let mode = focus.active {
                Image(systemName: mode.symbol)
            }
        }
        .font(.system(size: 17, weight: .semibold, design: .rounded))
        .foregroundStyle(.white.opacity(0.78))
        .shadow(color: .black.opacity(0.25), radius: 6, y: 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
    }

    private func item(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
            Text(text).monospacedDigit()
        }
    }
}

/// The glass player card: same layout as the notch player, smaller type.
struct LockCard: View {
    @ObservedObject var music = NowPlaying.shared
    @ObservedObject var prefs = Prefs.shared
    @ObservedObject var lyrics = Lyrics.shared
    @ObservedObject var layout = LockLayout.shared

    var body: some View {
        let accent = prefs.matchSongColor ? music.palette.accentColor : .white
        let fullArt = layout.fullArt
        VStack(spacing: 8) {
            HStack(spacing: 11) {
                if !fullArt {
                    // With a motion cover, clicking the small cover brings
                    // Full Art back.
                    Button { layout.expand?() } label: {
                        Artwork(image: music.artwork, size: 46, corner: 9)
                            .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                    }
                    .buttonStyle(PressScaleStyle())
                    .disabled(!layout.canExpand)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
                VStack(alignment: fullArt ? .center : .leading, spacing: 1) {
                    MarqueeText(text: music.title, font: .system(size: 13, weight: .semibold))
                    Group {
                        if prefs.lockLyrics, !lyrics.lines.isEmpty {
                            TimelineView(.periodic(from: .now, by: 0.4)) { context in
                                Text(lyrics.currentLine(at: music.position(at: context.date)) ?? music.artist)
                                    .foregroundStyle(accent)
                                    .contentTransition(.opacity)
                            }
                        } else {
                            Text(music.artist).foregroundStyle(.white.opacity(0.65))
                        }
                    }
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: fullArt ? .center : .leading)
                Visualizer(playing: music.isPlaying, color: .white.opacity(0.8), bars: 5, height: 12)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 4)
            }
            .frame(height: 46)
            ScrubBar(accent: .white)
                .font(.system(size: 9))
            ControlsRow(accent: accent, large: false)
                .scaleEffect(0.85)
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.9), value: fullArt)
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(width: LockScreenPlayer.cardSize.width, height: LockScreenPlayer.cardSize.height)
        .background(cardBackground)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var cardBackground: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        if prefs.glassCard {
            if prefs.glassStyle == "frosted" {
                Color.clear.glassEffect(.regular.tint(.black.opacity(0.18)), in: shape)
            } else {
                // The same window-server glass as the island.
                BackdropGlass(settings: GlassSettings.current, cornerRadius: 26)
            }
        } else {
            Color.clear
        }
    }
}

/// A muted, looping video layer that stays invisible until its first frame
/// is ready, so the still cover underneath never flashes black.
private struct MotionVideo: NSViewRepresentable {
    let player: AVPlayer
    var cornerRadius: CGFloat = 0

    func makeNSView(context: Context) -> MotionVideoView {
        MotionVideoView(player: player, cornerRadius: cornerRadius)
    }

    func updateNSView(_ view: MotionVideoView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }
}

private final class MotionVideoView: NSView {
    let playerLayer = AVPlayerLayer()
    private var readyWatch: NSKeyValueObservation?

    init(player: AVPlayer, cornerRadius: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = cornerRadius > 0
        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.opacity = 0
        layer?.addSublayer(playerLayer)
        readyWatch = playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { layer, _ in
            guard layer.isReadyForDisplay else { return }
            DispatchQueue.main.async {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = layer.presentation()?.opacity ?? 0
                fade.toValue = 1
                fade.duration = 0.45
                layer.opacity = 1
                layer.add(fade, forKey: "fade")
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }
}
