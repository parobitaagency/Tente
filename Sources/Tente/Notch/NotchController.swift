import AppKit
import Combine
import SwiftUI

/// A borderless panel above the menu bar, centred on the notch. It takes
/// clicks only while the pointer is over the island, so the menu bar and
/// windows underneath keep working everywhere else.
final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Hosting view that takes the first click and turns horizontal two-finger
/// swipes into page flips.
final class IslandHostingView<Content: View>: NSHostingView<Content> {
    var onSwipe: ((Bool) -> Void)?
    private var accumulated: CGFloat = 0
    private var fired = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began || event.phase == .mayBegin {
            accumulated = 0
            fired = false
        }
        guard abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else {
            super.scrollWheel(with: event)
            return
        }
        accumulated += event.scrollingDeltaX
        if !fired, abs(accumulated) > 40 {
            fired = true
            // Natural scrolling: fingers moving left give a negative delta.
            onSwipe?(accumulated < 0)
        }
        if event.phase == .ended || event.phase == .cancelled {
            accumulated = 0
            fired = false
        }
    }
}

/// One island on one screen.
@MainActor
final class ScreenIsland {
    let model = IslandModel()
    let screen: NSScreen
    private(set) var panel: IslandPanel!
    private var leaveTask: Task<Void, Never>?
    private var openTask: Task<Void, Never>?

    /// Room for the largest island and its shadow.
    static let panelSize = CGSize(width: 760, height: 340)

    init(screen: NSScreen) {
        self.screen = screen
        measureNotch()
        buildPanel()
        watchGlass()
    }

    func close() {
        panel.orderOut(nil)
        panel.close()
    }

    func measureNotch() {
        let inset = screen.safeAreaInsets.top
        if inset > 0,
           let left = screen.auxiliaryTopLeftArea?.width,
           let right = screen.auxiliaryTopRightArea?.width {
            model.hasNotch = true
            model.baseNotchSize = CGSize(width: screen.frame.width - left - right, height: inset)
        } else {
            model.hasNotch = false
            model.baseNotchSize = CGSize(width: 185, height: max(NSStatusBar.system.thickness, 24))
        }
    }

    private func buildPanel() {
        let size = Self.panelSize
        let frame = NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                           width: size.width, height: size.height)
        let panel = IslandPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.level = .mainMenu + 3
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.sharingType = Prefs.shared.hideFromCapture ? .none : .readOnly
        let host = IslandHostingView(rootView: IslandRootView(model: model))
        host.onSwipe = { [weak self] forward in
            MainActor.assumeIsolated { self?.model.flipPage(forward: forward) }
        }
        host.frame = NSRect(origin: .zero, size: size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func applyPrefs() {
        panel.sharingType = Prefs.shared.hideFromCapture ? .none : .readOnly
        retuneGlass()
    }

    private var glassWatch: AnyCancellable?
    private var glassPasses: [DispatchWorkItem] = []

    /// The glass layers appear (and get rebuilt) as the island opens, so
    /// tune them a few times across the opening animation.
    private func watchGlass() {
        glassWatch = model.$expanded.combineLatest(model.$page)
            .sink { [weak self] _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.retuneGlass() } }
            }
    }

    func retuneGlass() {
        guard Prefs.shared.playerStyle == "glass" else { return }
        glassPasses.forEach { $0.cancel() }
        glassPasses = [0.0, 0.08, 0.2, 0.45, 0.8].map { delay in
            let item = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    GlassTuner.tune(self.panel.contentView?.layer, intensity: Prefs.shared.glassIntensity)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
            return item
        }
    }

    /// The island's rectangle on screen, a little padded.
    func islandRect(padding: CGFloat) -> NSRect {
        let size = model.currentSize
        return NSRect(x: screen.frame.midX - size.width / 2 - padding,
                      y: screen.frame.maxY - size.height - padding,
                      width: size.width + 2 * padding, height: size.height + padding)
    }

    /// The hot zone that opens the island: the notch itself.
    private func triggerRect() -> NSRect {
        let notch = model.notchSize
        let width = model.mode == .idle ? notch.width : model.currentSize.width
        return NSRect(x: screen.frame.midX - width / 2 - 6, y: screen.frame.maxY - notch.height - 4,
                      width: width + 12, height: notch.height + 4)
    }

    func pointerMoved(to point: NSPoint, dragging: Bool) {
        guard !model.fullscreenHidden else { return }
        let expanded = model.expanded
        let inside = expanded ? islandRect(padding: 6).contains(point) : triggerRect().contains(point)
        let takesClicks = inside && (expanded || model.mode != .idle || dragging || !Prefs.shared.expandOnHover)
        if panel.ignoresMouseEvents == takesClicks { panel.ignoresMouseEvents = !takesClicks }

        if inside {
            leaveTask?.cancel()
            leaveTask = nil
            guard !model.hovering else { return }
            // Swell a little and tick, then open only if the pointer stays.
            withAnimation(IslandModel.spring) { model.hovering = true }
            if !expanded, Prefs.shared.haptics {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            guard !expanded, Prefs.shared.expandOnHover, OverlayCenter.shared.current == nil else { return }
            openTask?.cancel()
            openTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0, Prefs.shared.hoverDelay)))
                guard let self, !Task.isCancelled, self.model.hovering, !self.model.expanded else { return }
                self.model.expand(to: self.model.hoverTarget)
            }
        } else if model.hovering, leaveTask == nil {
            openTask?.cancel()
            leaveTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, !Task.isCancelled else { return }
                withAnimation(IslandModel.spring) { self.model.hovering = false }
                self.model.collapse()
                if !self.model.expanded { self.panel.ignoresMouseEvents = true }
                self.leaveTask = nil
            }
        }
    }

    /// A click on the closed island opens it when hover-to-open is off.
    func clicked() {
        guard !model.expanded else { return }
        openTask?.cancel()
        model.expand(to: model.hoverTarget)
    }

    /// The first-launch card in the notch.
    func showWelcome() {
        panel.ignoresMouseEvents = false
        model.expand(to: .welcome)
    }

    func dragEntered() {
        model.dragActive = true
        panel.ignoresMouseEvents = false
        model.expand(to: .shelf)
    }

    func dragEnded() {
        guard model.dragActive else { return }
        model.dragActive = false
    }
}

/// Owns the islands, one per chosen screen, and routes pointer events.
@MainActor
final class NotchController {
    private(set) var islands: [ScreenIsland] = []
    private var monitors: [Any] = []
    private var cancellables = Set<AnyCancellable>()
    private var dragChangeCount = 0
    private var dragging = false
    private var lastScreensPref = ""

    func start() {
        rebuild()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuild() }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateFullscreen() }
            }
        }
        Prefs.shared.didChange
            .sink { [weak self] in MainActor.assumeIsolated { self?.prefsChanged() } }
            .store(in: &cancellables)
        installMonitors()
        lastScreensPref = Prefs.shared.screens + String(Prefs.shared.simulateNotch)
    }

    private func prefsChanged() {
        let key = Prefs.shared.screens + String(Prefs.shared.simulateNotch)
        if key != lastScreensPref {
            lastScreensPref = key
            rebuild()
        }
        islands.forEach { $0.applyPrefs() }
        updateFullscreen()
    }

    private func targetScreens() -> [NSScreen] {
        let notched = NSScreen.screens.filter { $0.safeAreaInsets.top > 0 }
        if Prefs.shared.screens == "all" {
            return NSScreen.screens.filter { $0.safeAreaInsets.top > 0 || Prefs.shared.simulateNotch }
        }
        if !notched.isEmpty { return notched }
        // No notch anywhere: draw a pill on the main screen if allowed.
        return Prefs.shared.simulateNotch ? [NSScreen.main ?? NSScreen.screens[0]] : []
    }

    func rebuild() {
        islands.forEach { $0.close() }
        islands = targetScreens().map { ScreenIsland(screen: $0) }
        updateFullscreen()
    }

    func showWelcome() {
        islands.first?.showWelcome()
    }

    /// Shows the red tuning outline on every island (Settings ▸ General).
    func setTuningOutline(_ on: Bool) {
        islands.forEach { $0.model.showTuningOutline = on }
    }

    private var outlineTask: Task<Void, Never>?

    /// The outline while the size sliders move, gone 3 s later.
    func flashTuningOutline() {
        setTuningOutline(true)
        outlineTask?.cancel()
        outlineTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.setTuningOutline(false)
        }
    }

    private func installMonitors() {
        let handler: (NSEvent) -> Void = { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseDown, .leftMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: handler) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { event in
            handler(event)
            return event
        }) {
            monitors.append(local)
        }
    }

    private func handle(_ event: NSEvent) {
        let point = NSEvent.mouseLocation
        switch event.type {
        case .leftMouseDown:
            dragChangeCount = NSPasteboard(name: .drag).changeCount
            dragging = false
            for island in islands where island.islandRect(padding: 0).contains(point) {
                if event.window === island.panel, !island.model.expanded { island.clicked() }
            }
        case .leftMouseDragged:
            let pasteboard = NSPasteboard(name: .drag)
            if !dragging, pasteboard.changeCount != dragChangeCount,
               pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
                dragging = true
            }
            if dragging {
                for island in islands {
                    let zone = island.islandRect(padding: 40)
                    if zone.contains(point), !island.model.dragActive { island.dragEntered() }
                }
            }
        case .leftMouseUp:
            if dragging {
                dragging = false
                // Let the drop land before the shelf may fold.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    self?.islands.forEach { $0.dragEnded() }
                    let point = NSEvent.mouseLocation
                    self?.islands.forEach { $0.pointerMoved(to: point, dragging: false) }
                }
            }
        default:
            break
        }
        for island in islands where island.screen.frame.insetBy(dx: -2, dy: -2).contains(point) || island.model.hovering {
            island.pointerMoved(to: point, dragging: dragging)
        }
    }

    /// Hides an island while an app is full screen on its display.
    private func updateFullscreen() {
        let hide = Prefs.shared.hideInFullscreen
        let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]) ?? []
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        for island in islands {
            var fullscreen = false
            if hide {
                let frame = island.screen.frame
                // CoreGraphics measures from the top-left of the primary display.
                let cgFrame = CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
                fullscreen = windows.contains { info in
                    guard (info[kCGWindowLayer as String] as? Int) == 0,
                          let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
                          let owner = info[kCGWindowOwnerName as String] as? String, owner != "Finder" else { return false }
                    let rect = CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0,
                                      width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
                    return rect.equalTo(cgFrame)
                }
            }
            if island.model.fullscreenHidden != fullscreen {
                withAnimation(IslandModel.spring) { island.model.fullscreenHidden = fullscreen }
            }
        }
    }
}
