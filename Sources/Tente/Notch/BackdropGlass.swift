import AppKit
import QuartzCore
import SwiftUI

/// Liquid glass built the way AppKit's own NSGlassEffectView builds it
/// (its layer tree was dumped on macOS 27):
///
///     CABackdropLayer  windowServerAware, filters = [glassBackground]
///       └ CASDFLayer "@0"            ← the filter's inputSourceSublayerName
///           └ CALayer
///               └ CASDFElementLayer  the rounded shape (cornerRadius)
///
/// The glassBackground filter draws nothing without that SDF shape, which
/// is why the earlier attempt was fully transparent. The backdrop samples
/// the window server, so real windows behind the island show through, not
/// only the wallpaper. Everything is set when the layer is made, so the
/// effect is there from the first frame of the open animation.
///
/// Knobs (Settings ▸ Media): 1× is the Canopy look.
final class BackdropGlassNSView: NSView {
    private let sdf: CALayer
    private let element: CALayer
    private var glassFilter: NSObject?

    override init(frame: NSRect) {
        sdf = (NSClassFromString("CASDFLayer") as? CALayer.Type)?.init() ?? CALayer()
        element = (NSClassFromString("CASDFElementLayer") as? CALayer.Type)?.init() ?? CALayer()
        super.init(frame: frame)
        wantsLayer = true
        configure()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer {
        (NSClassFromString("CABackdropLayer") as? CALayer.Type)?.init() ?? CALayer()
    }

    override var isFlipped: Bool { true }

    var cornerRadius: CGFloat = 30 {
        didSet {
            guard cornerRadius != oldValue else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            element.cornerRadius = cornerRadius
            CATransaction.commit()
        }
    }

    private func configure() {
        guard let layer else { return }
        set(true, "windowServerAware", on: layer)
        // Apple samples at half resolution; full keeps the background crisp.
        set(NSNumber(value: 1.0), "scale", on: layer)
        // Room for the lens to pull in pixels from just outside the edge.
        set(NSNumber(value: 40.0), "marginWidth", on: layer)

        sdf.name = "@0"
        let holder = CALayer()
        element.cornerRadius = cornerRadius
        element.cornerCurve = .continuous
        holder.addSublayer(element)
        sdf.addSublayer(holder)
        layer.addSublayer(sdf)

        glassFilter = Self.makeFilter("glassBackground")
        apply(GlassSettings.current)
    }

    // layout() is not called for a view without subviews, so the shape
    // follows the frame directly.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutShape()
    }

    override func layout() {
        super.layout()
        layoutShape()
    }

    private func layoutShape() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sdf.frame = bounds
        element.frame = bounds
        CATransaction.commit()
    }

    /// Apple's clear-glass values (dumped from NSGlassEffectView), with the
    /// lens, rainbow and highlight pushed towards Canopy and the frost
    /// taken almost away. Each knob scales its group.
    func apply(_ settings: GlassSettings) {
        guard let layer, let base = glassFilter, let filter = base.copy() as? NSObject else { return }
        let r = settings.refraction, c = settings.rainbow, f = settings.frost, h = settings.rim
        let values: [String: Any] = [
            "inputSourceSublayerName": "@0",
            // Lens: a band along the edge that bends the background inward.
            // Tuned against docs/reference/canopy-glass-player.png.
            "inputInnerRefractionAmount": -55 * r,
            "inputInnerRefractionHeight": 16 + 8 * r,
            "inputOuterRefractionAmount": 0,
            "inputOuterRefractionHeight": 0,
            "inputRefractionDistance0": -1,
            "inputRefractionDistance1": 0,
            "inputRefractionOpacity": 0,
            // Rainbow fringe on the bent band.
            "inputAberrationAmount": 0.6 * c,
            "inputAberrationHeight": 16 + 8 * r,
            "inputAberrationOffset": 0,
            "inputAberrationAngle": 0,
            // Clear, not frosted.
            "inputBlurRadius": 0.6 * f,
            "inputFaceOpacity": 1,
            "inputFaceColorMatrixWhite": 1.0 - 0.05 * max(0, f - 1),
            "inputFaceColorMatrixBlack": 0.02 * max(0, f - 1),
            "inputFaceColorMatrixSaturation": 1.05,
            // Thin rim light from the top.
            "inputKeyFillHighlightAmount": 0.4 * h,
            "inputKeyFillHighlightHeight": 0.6,
            "inputKeyFillHighlightAngle": Double.pi / 2,
            "inputKeyFillHighlightSpread": 1.309,
            "inputKeyFillHighlightSpreadSDR": 1.309,
            "inputKeyFillHighlightEffectOffset": -0.5,
            "inputKeyFillHighlightColorBias": -0.25,
            "inputShadowOpacity": 0,
            "inputBleedOpacity": 0,
            "inputClamp": 1,
        ]
        let keys = Set(Self.inputKeys(of: filter))
        for (key, value) in values where keys.contains(key) {
            filter.setValue(value, forKey: key)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.filters = [filter]
        CATransaction.commit()
    }

    // MARK: Helpers

    static func makeFilter(_ type: String) -> NSObject? {
        guard let cls = NSClassFromString("CAFilter") as? NSObject.Type else { return nil }
        let selector = NSSelectorFromString("filterWithType:")
        guard cls.responds(to: selector),
              let result = cls.perform(selector, with: type)?.takeUnretainedValue() as? NSObject else { return nil }
        result.setValue(type, forKey: "name")
        return result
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

/// The four knobs; 1× each is the Canopy look.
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
        let view = BackdropGlassNSView(frame: .zero)
        view.cornerRadius = cornerRadius
        context.coordinator.last = settings
        view.apply(settings)
        return view
    }

    func updateNSView(_ view: BackdropGlassNSView, context: Context) {
        view.cornerRadius = cornerRadius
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
