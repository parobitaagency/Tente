import AppKit
import QuartzCore

/// Makes the system Liquid Glass inside the island look like the real
/// thing instead of frosted.
///
/// SwiftUI's glass is built from Core Animation backdrop layers with
/// private filters. In a floating panel the backdrop does not sample the
/// window server by default and the blur is strong, which reads as
/// frosted. This walks the island's layer tree and:
///   • turns on window-server sampling on backdrop layers, so the glass
///     sees whatever is really behind it (no screen recording needed),
///   • lowers blur radii, and raises refraction and chromatic aberration,
///     scaled by Settings ▸ Media ▸ Glass Intensity.
/// Everything goes through KVC with checks, so a macOS change only means
/// the glass falls back to Apple's default look.
@MainActor
enum GlassTuner {
    /// Original filter values, so repeated passes never compound.
    private static var originals: [String: Double] = [:]
    private static var dumped = false

    static func tune(_ root: CALayer?, intensity: Double) {
        guard let root else { return }
        var lines: [String] = []
        visit(root, depth: 0, intensity: min(max(intensity, 0), 1), lines: &lines)
        if !dumped, lines.contains(where: { $0.contains("Backdrop") || $0.contains("filter") }) {
            dumped = true
            writeDiagnostics(lines)
        }
    }

    private static func visit(_ layer: CALayer, depth: Int, intensity: Double, lines: inout [String]) {
        let name = NSStringFromClass(type(of: layer))
        lines.append(String(repeating: "  ", count: depth) + name)

        if name.contains("Backdrop") {
            for key in ["windowServerAware", "samplesWindowServer", "allowsInPlaceFiltering"] {
                setBool(true, key, on: layer)
            }
            // Sample the backdrop at a higher resolution: sharper refraction.
            if responds(layer, "setScale:") {
                let id = "\(ObjectIdentifier(layer).hashValue).scale"
                let base = originals[id] ?? ((layer.value(forKey: "scale") as? NSNumber)?.doubleValue ?? 0.25)
                originals[id] = base
                layer.setValue(max(base, 0.5 + 0.5 * intensity), forKey: "scale")
            }
        }

        if let filters = layer.filters as? [NSObject], !filters.isEmpty,
           let tuned = tune(filters, owner: layer, intensity: intensity, lines: &lines, depth: depth) {
            layer.filters = tuned
        }
        if let filters = layer.backgroundFilters as? [NSObject], !filters.isEmpty,
           let tuned = tune(filters, owner: layer, intensity: intensity, lines: &lines, depth: depth) {
            layer.backgroundFilters = tuned
        }

        for sublayer in layer.sublayers ?? [] {
            visit(sublayer, depth: depth + 1, intensity: intensity, lines: &lines)
        }
    }

    /// Returns new filter copies when anything changed.
    private static func tune(_ filters: [NSObject], owner: CALayer, intensity s: Double,
                             lines: inout [String], depth: Int) -> [NSObject]? {
        var changed = false
        var result: [NSObject] = []
        for filter in filters {
            guard responds(filter, "inputKeys"),
                  let keys = filter.value(forKey: "inputKeys") as? [String],
                  let copy = filter.copy() as? NSObject else {
                result.append(filter)
                continue
            }
            let filterName = responds(filter, "name") ? (filter.value(forKey: "name") as? String ?? "?") : "?"
            lines.append(String(repeating: "  ", count: depth + 1) + "filter \(filterName): " + keys.joined(separator: ","))
            for key in keys {
                guard let number = copy.value(forKey: key) as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { continue }
                let id = "\(ObjectIdentifier(owner).hashValue).\(filterName).\(key)"
                let base = originals[id] ?? number.doubleValue
                originals[id] = base
                let lower = key.lowercased()
                let factor: Double?
                if lower.contains("blurradius") || (filterName.lowercased().contains("blur") && key == "inputRadius") {
                    factor = 1 - 0.9 * s          // much less frost
                } else if lower.contains("refractionamount") || lower.contains("refractionheight") {
                    factor = 1 + 1.6 * s          // stronger lens at the rim
                } else if lower.contains("aberrationamount") || lower.contains("aberrationheight") {
                    factor = 1 + 3.0 * s          // the rainbow fringe
                } else if lower.contains("faceopacity") || lower.contains("bleedopacity") {
                    factor = 1 - 0.75 * s         // less milky fill
                } else if lower.contains("keyfillhighlightamount") {
                    factor = 1 + 0.6 * s          // brighter rim highlight
                } else {
                    factor = nil
                }
                guard let factor else { continue }
                copy.setValue(base * factor, forKey: key)
                changed = true
            }
            result.append(copy)
        }
        return changed ? result : nil
    }

    private static func setBool(_ value: Bool, _ key: String, on object: NSObject) {
        let setter = "set" + key.prefix(1).uppercased() + key.dropFirst() + ":"
        if responds(object, setter) { object.setValue(value, forKey: key) }
    }

    private static func responds(_ object: NSObject, _ selector: String) -> Bool {
        object.responds(to: NSSelectorFromString(selector))
    }

    /// Writes the glass layer tree once, for tuning:
    /// ~/Library/Application Support/Tente/glass-layers.txt
    private static func writeDiagnostics(_ lines: [String]) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Tente", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try? lines.joined(separator: "\n").write(to: base.appendingPathComponent("glass-layers.txt"), atomically: true, encoding: .utf8)
    }
}
