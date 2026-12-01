import AppKit
import QuartzCore
import SwiftUI

/// Apple fills in the glass filter's values only inside its own glass
/// views; a bare "glassBackground" filter has none. So at launch we make a
/// tiny system clear-glass view off screen, read the values Apple gave its
/// filter, and use them as the base our own backdrop glass starts from.
@MainActor
enum SystemGlass {
    static let didCapture = Notification.Name("TenteSystemGlassCaptured")
    /// Input key → value, as Apple configured clear glass on this Mac.
    private(set) static var values: [String: Any] = [:]
    private static var window: NSWindow?

    static func capture() {
        guard window == nil, values.isEmpty else { return }
        let window = NSWindow(contentRect: NSRect(x: -6000, y: -6000, width: 260, height: 140),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.contentView = NSHostingView(rootView:
            Color.clear
                .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                .frame(width: 260, height: 140)
        )
        window.orderFrontRegardless()
        self.window = window
        for delay in [0.25, 0.6, 1.2, 2.5, 5.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { scan() }
        }
    }

    private static func scan() {
        guard values.isEmpty, let root = window?.contentView?.layer else { return }
        var found: [String: Any] = [:]
        find(in: root, into: &found)
        guard !found.isEmpty else { return }
        values = found
        window?.orderOut(nil)
        window = nil
        GlassDiagnostics.appendSystemValues(found)
        NotificationCenter.default.post(name: didCapture, object: nil)
    }

    private static func find(in layer: CALayer, into found: inout [String: Any]) {
        let filters = ((layer.filters ?? []) + (layer.backgroundFilters ?? [])).compactMap { $0 as? NSObject }
        for filter in filters {
            let keys = BackdropGlassNSView.inputKeys(of: filter)
            guard keys.contains("inputOuterRefractionAmount") else { continue }
            for key in keys {
                if let value = filter.value(forKey: key) { found[key] = value }
            }
            if !found.isEmpty { return }
        }
        for sublayer in layer.sublayers ?? [] {
            find(in: sublayer, into: &found)
            if !found.isEmpty { return }
        }
    }
}
