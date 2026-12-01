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
    private var card: LockPanel?
    private(set) var isLocked = false
    private var awakeAssertion: IOPMAssertionID = 0
    private var cancellables = Set<AnyCancellable>()

    static let cardSize = CGSize(width: 460, height: 250)

    func start() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isLocked = true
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
        Prefs.shared.didChange
            .sink { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.isLocked else { return }
                    self.hide(animated: false)
                    self.update()
                }
            }
            .store(in: &cancellables)
    }

    private var shouldShow: Bool {
        isLocked && Prefs.shared.lockScreen && NowPlaying.shared.hasTrack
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

    private func show() {
        guard card == nil,
              let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        let frame = screen.frame
        let prefs = Prefs.shared

        if prefs.fullArt {
            let window = LockPanel(frame: frame, level: .mainMenu + 1, clickThrough: true)
            window.contentView = NSHostingView(rootView: LockArtBackground())
            window.setFrame(frame, display: false)
            present(window)
            background = window
        }

        let size = Self.cardSize
        let position = min(max(prefs.cardPosition, 0.12), 0.7)
        let cardFrame = NSRect(x: frame.midX - size.width / 2, y: frame.minY + frame.height * position,
                               width: size.width, height: size.height)
        let window = LockPanel(frame: cardFrame, level: .mainMenu + 2, clickThrough: false)
        window.contentView = FirstClickHostingView(rootView: LockCard())
        window.setFrame(cardFrame, display: false)
        present(window)
        card = window
    }

    private func present(_ window: LockPanel) {
        window.orderFrontRegardless()
        SkyLight.add(window)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.35
            window.animator().alphaValue = 1
        }
    }

    private func hide(animated: Bool) {
        for window in [background, card].compactMap({ $0 }) {
            let finish = {
                SkyLight.removeFromSky(window)
                window.orderOut(nil)
                window.close()
            }
            if animated {
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.25
                    window.animator().alphaValue = 0
                }, completionHandler: { MainActor.assumeIsolated(finish) })
            } else {
                finish()
            }
        }
        background = nil
        card = nil
    }
}

// MARK: - Views

private struct LockArtBackground: View {
    @ObservedObject var music = NowPlaying.shared

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black
                if let image = music.artwork {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .blur(radius: 30)
                        .clipped()
                        .id(ObjectIdentifier(image))
                        .transition(.opacity)
                }
                LinearGradient(colors: [.black.opacity(0.3), .clear, .black.opacity(0.35)], startPoint: .top, endPoint: .bottom)
            }
            .animation(.easeInOut(duration: 0.45), value: music.artwork.map(ObjectIdentifier.init))
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.72),
                                         .init(color: .clear, location: 0.9)], startPoint: .top, endPoint: .bottom))
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }
}

struct LockCard: View {
    @ObservedObject var music = NowPlaying.shared
    @ObservedObject var prefs = Prefs.shared
    @ObservedObject var lyrics = Lyrics.shared
    @ObservedObject var weather = WeatherService.shared
    @ObservedObject var battery = BatteryMonitor.shared
    @ObservedObject var focus = FocusMonitor.shared

    var body: some View {
        let accent = prefs.matchSongColor ? music.palette.accentColor : .white
        VStack(spacing: 10) {
            if prefs.lockWidgets { widgets }
            VStack(spacing: 12) {
                HStack(spacing: 14) {
                    Artwork(image: music.artwork, size: 60, corner: 12)
                        .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(music.title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                        Text(music.artist).font(.system(size: 14)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                if prefs.lockLyrics, !lyrics.lines.isEmpty {
                    TimelineView(.periodic(from: .now, by: 0.4)) { context in
                        Text(lyrics.currentLine(at: music.position(at: context.date)) ?? "♪")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(accent)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .contentTransition(.opacity)
                    }
                }
                ScrubBar(accent: accent)
                ControlsRow(accent: accent, large: true)
            }
            .padding(20)
            .background(cardBackground)
        }
        .foregroundStyle(.white)
        .frame(width: LockScreenPlayer.cardSize.width, height: LockScreenPlayer.cardSize.height, alignment: .bottom)
        .environment(\.colorScheme, .dark)
    }

    private var widgets: some View {
        HStack(spacing: 10) {
            if prefs.weather, let report = weather.report {
                pill {
                    Image(systemName: report.symbol).symbolRenderingMode(.multicolor)
                    Text(WeatherService.format(report.temperature))
                }
            }
            if battery.hasBattery {
                pill {
                    BatteryIcon(percent: battery.percent, charging: battery.charging, style: prefs.batteryStyle)
                    Text("\(battery.percent)%")
                }
            }
            if prefs.focusOnLockScreen, let mode = focus.active {
                pill {
                    Image(systemName: mode.symbol).foregroundStyle(.indigo)
                    Text(mode.name)
                }
            }
        }
        .font(.system(size: 13, weight: .semibold))
    }

    private func pill<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 6) { content() }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassEffect(.clear, in: Capsule())
    }

    @ViewBuilder
    private var cardBackground: some View {
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        if prefs.glassCard {
            if prefs.glassStyle == "frosted" {
                Color.clear.glassEffect(.regular.tint(.black.opacity(0.2)), in: shape)
            } else {
                Color.clear.glassEffect(.clear, in: shape)
            }
        } else {
            Color.clear
        }
    }
}
