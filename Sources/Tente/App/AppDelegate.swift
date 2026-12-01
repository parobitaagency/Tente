import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private(set) static weak var shared: AppDelegate?

    let notch = NotchController()
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()

    override init() {
        super.init()
        AppDelegate.shared = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The island first: if a later service throws (IOBluetooth does when
        // Bluetooth permission is missing), AppKit skips the rest of this
        // method, and the notch must exist regardless.
        AudioOutput.shared.start()
        NowPlaying.shared.start()
        notch.start()
        LockScreenPlayer.shared.start()
        MotionArtwork.shared.start()
        Lyrics.shared.start()
        BatteryMonitor.shared.start()
        SensoryMonitor.shared.start()
        FocusMonitor.shared.start()
        WeatherService.shared.start()
        // Last, and on the next turn of the run loop, so a throw here
        // cannot take anything else down.
        DispatchQueue.main.async { AccessoryMonitor.shared.start() }

        updateStatusItem()
        Prefs.shared.didChange
            .sink { [weak self] in MainActor.assumeIsolated { self?.updateStatusItem() } }
            .store(in: &cancellables)

        if !UserDefaults.standard.bool(forKey: "launchedBefore") {
            UserDefaults.standard.set(true, forKey: "launchedBefore")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.notch.showWelcome() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        NowPlaying.shared.stop()
    }

    /// Opening the app again (Finder, Spotlight) shows Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    // MARK: Menu bar

    private func updateStatusItem() {
        let wanted = Prefs.shared.showMenuBarIcon
        if wanted, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: "capsule.portrait.tophalf.filled", accessibilityDescription: "Tente")
                ?? NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: "Tente")
            item.button?.image?.isTemplate = true
            let menu = NSMenu()
            menu.addItem(ActionItem(title: "Settings…", key: ",") { [weak self] in self?.showSettings() })
            menu.addItem(.separator())
            menu.addItem(ActionItem(title: "Quit Tente", key: "q") { NSApp.terminate(nil) })
            item.menu = menu
            statusItem = item
        } else if !wanted, let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    // MARK: Settings window

    func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 820),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = NSHostingView(rootView: SettingsRoot())
            window.setContentSize(NSSize(width: 1080, height: 820))
            window.center()
            window.delegate = self
            settingsWindow = window
        }
        NSApp.setActivationPolicy(.regular)
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === settingsWindow else { return }
        notch.setTuningOutline(false)
        // Back to a menu-bar-only app.
        NSApp.setActivationPolicy(.accessory)
    }
}

/// A menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(title: String, key: String = "", action: @escaping @MainActor () -> Void) {
        handler = action
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func fire() {
        MainActor.assumeIsolated { handler() }
    }
}
