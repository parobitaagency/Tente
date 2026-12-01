import AppKit
import Combine
import SwiftUI

/// Short-lived things the island shows: volume, brightness, charging,
/// earbuds connecting, output switches, Focus changes.
enum Overlay: Equatable {
    case volume(level: Float, muted: Bool)
    case brightness(level: Float)
    case battery(percent: Int, charging: Bool)
    case accessory(Accessory)
    case output(name: String, symbol: String)
    case focus(name: String, symbol: String, on: Bool)
    case listening(mode: String, symbol: String)

    /// Overlays of the same kind replace each other in place.
    var kind: String {
        switch self {
        case .volume: "volume"
        case .brightness: "brightness"
        case .battery: "battery"
        case .accessory: "accessory"
        case .output: "output"
        case .focus: "focus"
        case .listening: "listening"
        }
    }

    var isSensory: Bool { kind == "volume" || kind == "brightness" }
}

/// Earbuds and headphones the island knows how to draw.
struct Accessory: Equatable {
    enum Model: Equatable {
        case airPods, airPodsPro, airPodsMax, galaxyBuds
    }

    var model: Model
    var name: String
    var left: Int?
    var right: Int?
    var caseLevel: Int?
    var single: Int?

    /// The lowest bud, for one-number displays.
    var headline: Int? {
        let buds = [left, right].compactMap { $0 }
        return buds.min() ?? single
    }
}

@MainActor
final class OverlayCenter: ObservableObject {
    static let shared = OverlayCenter()

    @Published private(set) var current: Overlay?
    private var hideTask: Task<Void, Never>?

    func show(_ overlay: Overlay, for seconds: Double) {
        guard allowedDuringFocus(overlay) else { return }
        if current?.kind == overlay.kind {
            current = overlay
        } else {
            withAnimation(IslandModel.spring) { current = overlay }
        }
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            withAnimation(IslandModel.spring) { self?.current = nil }
        }
    }

    func dismiss() {
        hideTask?.cancel()
        withAnimation(IslandModel.spring) { current = nil }
    }

    private func allowedDuringFocus(_ overlay: Overlay) -> Bool {
        guard FocusMonitor.shared.active != nil else { return true }
        let prefs = Prefs.shared
        switch overlay {
        case .volume, .brightness: return prefs.focusAllowsSensory
        case .battery: return prefs.focusAllowsBattery
        case .accessory, .output, .listening: return prefs.focusAllowsAccessories
        case .focus: return true
        }
    }
}
