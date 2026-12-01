import AppKit
import Combine

/// The active Focus mode, read from the Do Not Disturb database macOS keeps
/// in ~/Library/DoNotDisturb/DB. Reading it needs Full Disk Access; without
/// it Focus features simply stay quiet. The folder is watched, not polled.
@MainActor
final class FocusMonitor: ObservableObject {
    static let shared = FocusMonitor()

    struct Mode: Equatable {
        let identifier: String
        let name: String
        let symbol: String
    }

    @Published private(set) var active: Mode?
    @Published private(set) var hasAccess = false

    private var source: DispatchSourceFileSystemObject?
    private var folderDescriptor: Int32 = -1
    private var debounce: DispatchWorkItem?

    private static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/DoNotDisturb/DB")

    func start() {
        read(announce: false)
        watch()
    }

    /// Opens System Settings at Full Disk Access.
    func requestAccess() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    private func watch() {
        let descriptor = open(Self.folder.path, O_EVTONLY)
        guard descriptor >= 0 else {
            // Try again later, e.g. after access is granted.
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
                guard let self, self.source == nil else { return }
                self.read(announce: false)
                self.watch()
            }
            return
        }
        folderDescriptor = descriptor
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete],
                                                               queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleRead() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
    }

    private func scheduleRead() {
        debounce?.cancel()
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.read(announce: true) } }
        debounce = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
    }

    private func read(announce: Bool) {
        let assertionsURL = Self.folder.appendingPathComponent("Assertions.json")
        guard let data = try? Data(contentsOf: assertionsURL),
              let assertions = try? JSONSerialization.jsonObject(with: data) else {
            hasAccess = false
            return
        }
        hasAccess = true
        let modeID = Self.findStrings(in: assertions, key: "assertionDetailsModeIdentifier").first
        let previous = active
        if let modeID {
            active = Self.describe(modeID)
        } else {
            active = nil
        }
        guard announce, active != previous, Prefs.shared.focusOverlay else { return }
        if let active {
            OverlayCenter.shared.show(.focus(name: active.name, symbol: active.symbol, on: true), for: 3)
        } else if let previous {
            OverlayCenter.shared.show(.focus(name: previous.name, symbol: previous.symbol, on: false), for: 2.5)
        }
    }

    private static func describe(_ identifier: String) -> Mode {
        let url = folder.appendingPathComponent("ModeConfigurations.json")
        if let data = try? Data(contentsOf: url), let json = try? JSONSerialization.jsonObject(with: data),
           let mode = findMode(in: json, identifier: identifier) {
            let name = mode["name"] as? String ?? "Focus"
            let symbol = mode["symbolImageName"] as? String ?? "moon.fill"
            return Mode(identifier: identifier, name: name, symbol: symbol)
        }
        if identifier.contains("sleep") { return Mode(identifier: identifier, name: "Sleep", symbol: "bed.double.fill") }
        if identifier.contains("work") { return Mode(identifier: identifier, name: "Work", symbol: "briefcase.fill") }
        return Mode(identifier: identifier, name: "Do Not Disturb", symbol: "moon.fill")
    }

    private static func findStrings(in object: Any, key: String) -> [String] {
        var found: [String] = []
        if let dict = object as? [String: Any] {
            for (k, v) in dict {
                if k == key, let s = v as? String { found.append(s) } else { found += findStrings(in: v, key: key) }
            }
        } else if let array = object as? [Any] {
            for item in array { found += findStrings(in: item, key: key) }
        }
        return found
    }

    /// The dictionary with `modeIdentifier == identifier`.
    private static func findMode(in object: Any, identifier: String) -> [String: Any]? {
        if let dict = object as? [String: Any] {
            if dict["modeIdentifier"] as? String == identifier { return dict }
            for value in dict.values { if let hit = findMode(in: value, identifier: identifier) { return hit } }
        } else if let array = object as? [Any] {
            for item in array { if let hit = findMode(in: item, identifier: identifier) { return hit } }
        }
        return nil
    }
}
