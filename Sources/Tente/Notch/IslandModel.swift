import AppKit
import Combine
import SwiftUI

enum IslandPage: String, CaseIterable {
    case player, weather, shelf, welcome
}

enum IslandMode: Equatable {
    /// Nothing to show: exactly the hardware notch (or nothing).
    case idle
    /// Artwork left, visualiser right.
    case compact
    /// A short-lived overlay.
    case overlay
    /// The full island: player, weather, shelf or the welcome card.
    case expanded
}

/// Per-screen state shared between the window controller and the views.
@MainActor
final class IslandModel: ObservableObject {
    @Published var expanded = false
    @Published var hovering = false
    @Published var page: IslandPage = .player
    @Published var dragActive = false
    /// The live player folded away after a pause.
    @Published var musicHidden = false
    @Published var showTuningOutline = false

    /// The real notch in points; a Mac without one gets a pill this size.
    @Published var baseNotchSize = CGSize(width: 190, height: 32)
    @Published var hasNotch = true
    @Published var fullscreenHidden = false
    /// The desktop picture behind this island, for the liquid glass.
    @Published var wallpaper: NSImage?
    var wallpaperURL: URL?
    var screenSize = CGSize(width: 1470, height: 956)

    /// Opening: a little bounce. Closing: none, like Boring Notch.
    static let openSpring = Animation.spring(response: 0.42, dampingFraction: 0.8)
    static let closeSpring = Animation.spring(response: 0.45, dampingFraction: 1.0)
    static let spring = Animation.interactiveSpring(response: 0.38, dampingFraction: 0.8)

    /// The top-corner flare of the open island; content stays inside it.
    static let flare: CGFloat = 12

    private var cancellables = Set<AnyCancellable>()
    private var pauseTask: Task<Void, Never>?

    init() {
        let music = NowPlaying.shared
        music.$isPlaying.removeDuplicates()
            .sink { [weak self] playing in MainActor.assumeIsolated { self?.playbackChanged(playing) } }
            .store(in: &cancellables)
        for publisher in [music.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
                          OverlayCenter.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
                          Prefs.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher()] {
            publisher.sink { [weak self] in
                MainActor.assumeIsolated { self?.objectWillChange.send() }
            }.store(in: &cancellables)
        }
    }

    var notchSize: CGSize {
        let prefs = Prefs.shared
        return CGSize(width: max(80, baseNotchSize.width + prefs.notchWidthAdjust),
                      height: max(20, baseNotchSize.height + prefs.notchHeightAdjust))
    }

    /// The compact player shows only for a live session.
    var showsMusic: Bool {
        Prefs.shared.mediaPlayer && NowPlaying.shared.hasTrack && !musicHidden
    }

    var mode: IslandMode {
        if expanded { return .expanded }
        if OverlayCenter.shared.current != nil { return .overlay }
        if showsMusic { return .compact }
        return .idle
    }

    var wing: CGFloat { notchSize.height + 8 }

    func size(for mode: IslandMode) -> CGSize {
        let notch = notchSize
        switch mode {
        case .idle:
            // Hovering a closed notch makes it swell a little.
            return hovering ? CGSize(width: notch.width + 14, height: notch.height + 4) : notch
        case .compact:
            let grow: CGFloat = hovering ? 14 : 0
            return CGSize(width: notch.width + 2 * wing + grow, height: notch.height + (hovering ? 4 : 0))
        case .overlay:
            return overlaySize(OverlayCenter.shared.current)
        case .expanded:
            return expandedSize(for: page)
        }
    }

    func expandedSize(for page: IslandPage) -> CGSize {
        let notch = notchSize
        switch page {
        case .player:
            // Measured from Canopy: a 360 × 184 pt body, plus the top flares.
            let scale = CGFloat(Prefs.shared.playerScale)
            let body = max(360 * scale, notch.width + 150) + CGFloat(Prefs.shared.playerExtraWidth)
            return CGSize(width: body + 2 * Self.flare, height: max(184 * scale, notch.height + 140))
        case .weather: return CGSize(width: max(400, notch.width + 170), height: notch.height + 142)
        case .shelf: return CGSize(width: max(420, notch.width + 190), height: notch.height + 132)
        case .welcome: return CGSize(width: max(320, notch.width + 110), height: notch.height + 158)
        }
    }

    private func overlaySize(_ overlay: Overlay?) -> CGSize {
        let notch = notchSize
        switch overlay {
        case .volume, .brightness:
            if Prefs.shared.sensoryStyle == "apple" {
                return CGSize(width: max(notch.width + 120, 320), height: notch.height + 52)
            }
            return CGSize(width: notch.width + 2 * (wing + 64), height: notch.height)
        case .accessory:
            return CGSize(width: max(notch.width + 200, 400), height: notch.height + 74)
        case .battery, .output, .focus, .listening:
            return CGSize(width: notch.width + 2 * (wing + 70), height: notch.height)
        case nil:
            return notch
        }
    }

    var currentSize: CGSize { size(for: mode) }

    var availablePages: [IslandPage] {
        if page == .welcome && expanded { return [.welcome] }
        var pages: [IslandPage] = []
        if Prefs.shared.mediaPlayer && NowPlaying.shared.hasAnyTrack { pages.append(.player) }
        if Prefs.shared.weather { pages.append(.weather) }
        pages.append(.shelf)
        return pages
    }

    /// The page hovering opens, from Settings ▸ General ▸ Hover Shows.
    var hoverTarget: IslandPage {
        let pages = availablePages
        let wanted: IslandPage?
        switch Prefs.shared.hoverPage {
        case "player": wanted = .player
        case "weather": wanted = .weather
        case "shelf": wanted = .shelf
        case "last": wanted = page
        default:
            // Auto: the player whenever there is a song (live or last played),
            // the shelf when it holds files, otherwise weather.
            if pages.contains(.player) { wanted = .player }
            else if !ShelfStore.shared.items.isEmpty { wanted = .shelf }
            else { wanted = .weather }
        }
        if let wanted, pages.contains(wanted) { return wanted }
        return pages.first ?? .shelf
    }

    func expand(to page: IslandPage? = nil) {
        let pages = availablePages
        if let page, pages.contains(page) || page == .welcome {
            self.page = page
        } else if !pages.contains(self.page) {
            self.page = pages.first ?? .shelf
        }
        if !expanded {
            withAnimation(Self.openSpring) { expanded = true }
        }
    }

    func collapse() {
        guard expanded, !dragActive, page != .welcome else { return }
        withAnimation(Self.closeSpring) { expanded = false }
    }

    func finishWelcome() {
        withAnimation(Self.closeSpring) {
            expanded = false
            page = .player
        }
    }

    func flipPage(forward: Bool) {
        guard Prefs.shared.swipePages, page != .welcome else { return }
        let pages = availablePages
        guard pages.count > 1, let index = pages.firstIndex(of: page) else { return }
        let next = forward ? min(index + 1, pages.count - 1) : max(index - 1, 0)
        guard next != index else { return }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { page = pages[next] }
    }

    private func playbackChanged(_ playing: Bool) {
        pauseTask?.cancel()
        if playing {
            if musicHidden { withAnimation(Self.openSpring) { musicHidden = false } }
            return
        }
        let delay: Double
        switch Prefs.shared.collapseOnPause {
        case "instant": delay = 0.3
        case "never": return
        default: delay = 6
        }
        pauseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, !NowPlaying.shared.isPlaying, !self.expanded else { return }
            withAnimation(Self.closeSpring) { self.musicHidden = true }
        }
    }
}

/// The notch outline: small outward flares at the top corners that meet the
/// menu bar, rounded corners at the bottom. Both radii animate.
struct IslandShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let top = min(topRadius, rect.width / 4)
        let bottom = min(bottomRadius, (rect.width - 2 * top) / 2, rect.height - top)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + top, y: rect.minY + top),
                          control: CGPoint(x: rect.minX + top, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + top, y: rect.maxY - bottom))
        path.addQuadCurve(to: CGPoint(x: rect.minX + top + bottom, y: rect.maxY),
                          control: CGPoint(x: rect.minX + top, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - top - bottom, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - top, y: rect.maxY - bottom),
                          control: CGPoint(x: rect.maxX - top, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - top, y: rect.minY + top))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                          control: CGPoint(x: rect.maxX - top, y: rect.minY))
        path.closeSubpath()
        return path
    }
}
