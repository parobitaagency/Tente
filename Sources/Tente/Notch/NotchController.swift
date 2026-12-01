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

/// A tiny, practically invisible window over the notch's hot zone. The
/// window server tells it when the pointer or a file drag arrives, so Tente
/// sleeps while the mouse moves anywhere else (a global mouse monitor woke
/// the app on every move and cost ~1 % CPU on its own).
final class SensorPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class SensorView: NSView {
    var onEnter: (() -> Void)?
    var onClick: (() -> Void)?
    var onDrag: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // Not fully clear: the window server routes events only to pixels
        // with some alpha. 1 % black over the black notch is invisible.
        layer?.backgroundColor = NSColor(white: 0, alpha: 0.01).cgColor
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { onEnter?() }
    override func mouseDown(with event: NSEvent) { onClick?() }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        onDrag?()
        return []
    }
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
    private var sensor: SensorPanel!
    private var leaveTask: Task<Void, Never>?
    private var openTask: Task<Void, Never>?
    private var modelWatch: AnyCancellable?

    /// Pointer arrived over the notch, or a file drag did.
    var onWake: (() -> Void)?

    /// Room for the largest island and its shadow.
    static let panelSize = CGSize(width: 760, height: 340)

    init(screen: NSScreen) {
        self.screen = screen
        measureNotch()
        buildPanel()
        buildSensor()
    }

    func close() {
        modelWatch = nil
        sensor.orderOut(nil)
        sensor.close()
        panel.orderOut(nil)
        panel.close()
    }

    private func buildSensor() {
        let sensor = SensorPanel(contentRect: triggerRect(), styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        sensor.isFloatingPanel = true
        sensor.isOpaque = false
        sensor.backgroundColor = .clear
        sensor.hasShadow = false
        sensor.isMovable = false
        sensor.level = .mainMenu + 2   // under the island, which draws over it
        sensor.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        sensor.sharingType = .none
        let view = SensorView(frame: NSRect(origin: .zero, size: sensor.frame.size))
        view.autoresizingMask = [.width, .height]
        view.onEnter = { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.onWake?()
                self.pointerMoved(to: NSEvent.mouseLocation, dragging: false)
            }
        }
        view.onClick = { [weak self] in MainActor.assumeIsolated { self?.clicked() } }
        view.onDrag = { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.onWake?()
                if !self.model.dragActive { self.dragEntered() }
            }
        }
        sensor.contentView = view
        sensor.orderFrontRegardless()
        self.sensor = sensor
        // Follow the island's size (idle notch, compact wings, open body).
        modelWatch = model.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.updateSensor() } }
    }

    func updateSensor() {
        guard let sensor else { return }
        if model.fullscreenHidden {
            if sensor.isVisible { sensor.orderOut(nil) }
            return
        }
        let frame = triggerRect()
        if sensor.frame != frame { sensor.setFrame(frame, display: false) }
        if !sensor.isVisible { sensor.orderFrontRegardless() }
    }

    /// Nothing near the notch: the app may stop listening to the mouse.
    var isQuiet: Bool {
        !model.hovering && !model.expanded && !model.dragActive && leaveTask == nil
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
        for island in islands {
            island.onWake = { [weak self] in self?.installMonitors() }
        }
        updateFullscreen()
    }

    func showWelcome() {
        islands.first?.showWelcome()
        installMonitors()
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

    /// Mouse monitors run only while the pointer is at the island (the
    /// sensor window wakes them); they remove themselves once it is quiet.
    private func installMonitors() {
        guard monitors.isEmpty else { return }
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
        if !dragging, islands.allSatisfy(\.isQuiet) { removeMonitors() }
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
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
