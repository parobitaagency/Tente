import AppKit
import QuartzCore
import SwiftUI

/// Liquid glass built the way the system builds it: a Core Animation
/// backdrop layer that samples the window server (so it sees whatever is
/// really behind the island, no screen recording), with Apple's private
/// "glassBackground" filter on it. All parameters are set once when the
/// layer is made, so there is no delay or pop when the island opens.
///
/// Knobs (Settings ▸ Media ▸ Liquid Glass) scale the filter's own defaults:
/// refraction (lens strength and reach), rainbow (chromatic aberration),
/// frost (blur) and rim (edge highlight).
final class BackdropGlassNSView: NSView {
    private(set) var glassFilter: NSObject?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        configure()
        NotificationCenter.default.addObserver(forName: SystemGlass.didCapture, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply(GlassSettings.current) }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer {
        if let type = NSClassFromString("CABackdropLayer") as? CALayer.Type {
            return type.init()
        }
        return CALayer()
    }

    override var isFlipped: Bool { true }

    private func configure() {
        guard let layer else { return }
        set(true, "windowServerAware", on: layer)
        set(NSNumber(value: 1.0), "scale", on: layer)          // sample at full resolution: crisp
        set(NSNumber(value: 60.0), "marginWidth", on: layer)    // let the lens reach past the edge
        set(true, "allowsInPlaceFiltering", on: layer)
        layer.cornerCurve = .continuous
        layer.masksToBounds = true

        if let filter = Self.makeFilter("glassBackground") {
            filter.setValue("glassBackground", forKey: "name")
            glassFilter = filter
            GlassDiagnostics.record(filter: filter, layer: layer)
        } else if let blur = Self.makeFilter("gaussianBlur") {
            blur.setValue("gaussianBlur", forKey: "name")
            glassFilter = blur
        }
        apply(GlassSettings.current)
    }

    /// Starting values when Apple's could not be read (rough guesses).
    private static let fallback: [String: Double] = [
        "inputOuterRefractionAmount": 30, "inputOuterRefractionHeight": 20,
        "inputInnerRefractionAmount": 10, "inputInnerRefractionHeight": 12,
        "inputRefractionDistance0": 0, "inputRefractionDistance1": 24, "inputRefractionOpacity": 1,
        "inputBlurRadius": 3, "inputFaceOpacity": 0.1,
        "inputAberrationAmount": 0.6, "inputAberrationHeight": 12,
        "inputKeyFillHighlightAmount": 0.6, "inputKeyFillHighlightHeight": 2,
        "inputKeyFillHighlightAngle": 2.35, "inputKeyFillHighlightSpread": 1,
    ]

    func apply(_ settings: GlassSettings) {
        guard let layer, let original = glassFilter, let filter = original.copy() as? NSObject else { return }
        let keys = Set(Self.inputKeys(of: filter))
        let system = SystemGlass.values
        // 1. Apple's own values for clear glass (colour matrices included).
        for (key, value) in system where keys.contains(key) {
            filter.setValue(value, forKey: key)
        }
        // 2. Our knobs, as multipliers on those values.
        for key in keys {
            let base: Double
            if let number = system[key] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
                base = number.doubleValue
            } else if system.isEmpty, let guess = Self.fallback[key] {
                base = guess
            } else {
                continue
            }
            let lower = key.lowercased()
            var value: Double?
            if lower.contains("blurradius") && !lower.contains("shadow") && !lower.contains("bleed") {
                value = base * settings.frost
            } else if lower.contains("refractionamount") {
                value = base * settings.refraction
            } else if lower.contains("refractionheight") {
                value = base * (0.5 + 0.5 * settings.refraction)
            } else if lower.contains("aberrationamount") || lower.contains("aberrationheight") {
                value = base * settings.rainbow
            } else if lower.contains("keyfillhighlightamount") {
                value = base * settings.rim
            } else if lower == "inputfaceopacity" || lower == "inputbleedopacity" || lower.contains("blurfill") {
                value = base * settings.frost
            } else if system.isEmpty {
                value = base
            }
            if let value { filter.setValue(value, forKey: key) }
        }
        layer.filters = [filter]
    }

    // MARK: Helpers

    static func makeFilter(_ type: String) -> NSObject? {
        guard let cls = NSClassFromString("CAFilter") as? NSObject.Type else { return nil }
        let selector = NSSelectorFromString("filterWithType:")
        guard cls.responds(to: selector),
              let result = cls.perform(selector, with: type)?.takeUnretainedValue() as? NSObject else { return nil }
        // An unknown type still returns a filter with no inputs.
        return inputKeys(of: result).isEmpty && type == "glassBackground" ? nil : result
    }

    static func inputKeys(of filter: NSObject) -> [String] {
        guard filter.responds(to: NSSelectorFromString("inputKeys")) else { return [] }
        return filter.value(forKey: "inputKeys") as? [String] ?? []
    }

    private func set(_ value: Any, _ key: String, on object: NSObject) {
        let setter = "set" + key.prefix(1).uppercased() + key.dropFirst() + ":"
        if object.responds(to: NSSelectorFromString(setter)) { object.setValue(value, forKey: key) }
    }
}

/// The four knobs, each a multiplier on the filter's default (1 = Apple's).
struct GlassSettings: Equatable {
    var refraction: Double
    var rainbow: Double
    var frost: Double
    var rim: Double

    static var current: GlassSettings {
        let prefs = Prefs.shared
        return GlassSettings(refraction: prefs.glassRefraction, rainbow: prefs.glassRainbow,
                             frost: prefs.glassFrost, rim: prefs.glassRim)
    }
}

struct BackdropGlass: NSViewRepresentable {
    var settings: GlassSettings
    var cornerRadius: CGFloat

    func makeNSView(context: Context) -> BackdropGlassNSView {
        BackdropGlassNSView(frame: .zero)
    }

    func updateNSView(_ view: BackdropGlassNSView, context: Context) {
        view.layer?.cornerRadius = cornerRadius
        if context.coordinator.last != settings {
            context.coordinator.last = settings
            view.apply(settings)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var last: GlassSettings?
    }
}

/// Writes the glass filter's parameters and defaults once, to
/// ~/Downloads/Tente-glass.txt, so they can be matched to Canopy.
enum GlassDiagnostics {
    private static var written = false


    static func record(filter: NSObject, layer: CALayer) {
        guard !written else { return }
        written = true
        var lines = ["Tente glass diagnostics", "backdrop layer: \(NSStringFromClass(type(of: layer)))"]
        for key in ["windowServerAware", "scale", "marginWidth", "allowsInPlaceFiltering"] {
            if layer.responds(to: NSSelectorFromString(key)) {
                lines.append("  \(key) = \(layer.value(forKey: key) ?? "nil")")
            }
        }
        lines.append("filter glassBackground inputs:")
        for key in BackdropGlassNSView.inputKeys(of: filter) {
            let value = filter.value(forKey: key).map { "\($0)" } ?? "nil"
            lines.append("  \(key) = \(value.replacingOccurrences(of: "\n", with: " "))")
        }
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/Tente-glass.txt")
    }

    /// Adds the values Apple uses for clear glass on this Mac.
    static func appendSystemValues(_ values: [String: Any]) {
        var text = (try? String(contentsOf: url, encoding: .utf8)) ?? "Tente glass diagnostics"
        text += "\n\nsystem clear glass values:\n"
        for key in values.keys.sorted() {
            text += "  \(key) = \("\(values[key]!)".replacingOccurrences(of: "\n", with: " "))\n"
        }
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }
}
