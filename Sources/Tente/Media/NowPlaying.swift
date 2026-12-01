import AppKit
import Combine
import SwiftUI

/// What is playing, from any app, read through MediaRemoteAdapter.
///
/// macOS 15.4 closed MediaRemote to ordinary apps; `/usr/bin/perl` still has
/// the entitlement, so the adapter runs inside a perl process and streams
/// JSON lines to us. One long-lived process, no polling.
@MainActor
final class NowPlaying: ObservableObject {
    static let shared = NowPlaying()

    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var album = ""
    @Published private(set) var artwork: NSImage?
    @Published private(set) var palette = Palette.neutral
    @Published private(set) var isPlaying = false
    @Published private(set) var duration: Double = 0
    @Published private(set) var bundleID: String?
    @Published private(set) var shuffleOn = false
    @Published private(set) var repeatOn = false
    @Published private(set) var isLiked = false
    /// Bumps on every seek or position report, so views can resync.
    @Published private(set) var positionStamp = 0

    private var elapsed: Double = 0
    private var elapsedAt = Date()
    private var rate: Double = 1
    private var state: [String: Any] = [:]
    private var artworkKey = ""

    private var process: Process?
    private var buffer = Data()
    private var restartDelay: Double = 1
    private let commandQueue = DispatchQueue(label: "com.parobita.tente.mediacommands", qos: .userInitiated)

    /// Something is loaded and the chosen source allows it.
    var hasTrack: Bool { !title.isEmpty && bundleID != nil }

    var appName: String {
        guard let bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return "" }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    var appIcon: NSImage? {
        guard let bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    func position(at date: Date = Date()) -> Double {
        let value = isPlaying ? elapsed + date.timeIntervalSince(elapsedAt) * rate : elapsed
        return max(0, duration > 0 ? min(value, duration) : value)
    }

    // MARK: Adapter process

    private static var resources: URL { Bundle.main.resourceURL ?? URL(fileURLWithPath: ".") }
    private static var script: URL { resources.appendingPathComponent("mediaremote-adapter.pl") }
    private static var framework: URL { resources.appendingPathComponent("MediaRemoteAdapter.framework") }

    func start() {
        guard process == nil else { return }
        guard FileManager.default.fileExists(atPath: Self.script.path) else {
            NSLog("Tente: mediaremote-adapter.pl is missing from the app bundle")
            return
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        task.arguments = [Self.script.path, Self.framework.path, "stream", "--micros", "--debounce=40"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            Task { @MainActor in self?.receive(data) }
        }
        task.terminationHandler = { [weak self] _ in
            Task { @MainActor in self?.processEnded() }
        }
        do {
            try task.run()
            process = task
        } catch {
            NSLog("Tente: could not start media adapter: \(error)")
        }
        if prefsWatch == nil {
            // The source filter may have changed.
            prefsWatch = Prefs.shared.didChange.sink { [weak self] in MainActor.assumeIsolated { self?.apply() } }
        }
    }

    private var prefsWatch: AnyCancellable?

    func stop() {
        process?.terminationHandler = nil
        process?.terminate()
        process = nil
    }

    private func processEnded() {
        process = nil
        // Back off so a broken adapter does not spin.
        let delay = restartDelay
        restartDelay = min(restartDelay * 2, 60)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.start() }
    }

    private func receive(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            guard !line.isEmpty,
                  let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let payload = object["payload"] as? [String: Any] else { continue }
            restartDelay = 1
            let diff = object["diff"] as? Bool ?? false
            if diff {
                for (key, value) in payload {
                    if value is NSNull { state.removeValue(forKey: key) } else { state[key] = value }
                }
            } else {
                state = payload
            }
            apply()
        }
        if buffer.count > 8_000_000 { buffer.removeAll() } // a runaway line
    }

    // MARK: State

    private func apply() {
        let prefs = Prefs.shared
        let bundle = (state["parentApplicationBundleIdentifier"] as? String) ?? (state["bundleIdentifier"] as? String)
        let allowed: Bool = {
            guard let bundle else { return false }
            switch prefs.mediaSource {
            case "spotify": return bundle == "com.spotify.client"
            case "music": return bundle == "com.apple.Music"
            default: return true
            }
        }()
        let newTitle = allowed ? (state["title"] as? String ?? "") : ""
        guard allowed, !newTitle.isEmpty else {
            if bundleID != nil || !title.isEmpty { clear() }
            return
        }

        if bundleID != bundle { bundleID = bundle }
        if title != newTitle { title = newTitle }
        let newArtist = state["artist"] as? String ?? ""
        if artist != newArtist { artist = newArtist }
        let newAlbum = state["album"] as? String ?? ""
        if album != newAlbum { album = newAlbum }

        let playing = state["playing"] as? Bool ?? false
        if isPlaying != playing { isPlaying = playing }
        rate = (state["playbackRate"] as? Double).map { $0 > 0 ? $0 : 1 } ?? 1
        if let micros = number(state["durationMicros"]) {
            let seconds = micros / 1_000_000
            if abs(duration - seconds) > 0.25 { duration = seconds }
        }
        if let micros = number(state["elapsedTimeMicros"]) {
            elapsed = micros / 1_000_000
            if let stamp = number(state["timestampEpochMicros"]) {
                elapsedAt = Date(timeIntervalSince1970: stamp / 1_000_000)
            } else {
                elapsedAt = Date()
            }
            positionStamp &+= 1
        }
        let shuffle = (number(state["shuffleMode"]) ?? 1) > 1
        if shuffleOn != shuffle { shuffleOn = shuffle }
        let repeating = (number(state["repeatMode"]) ?? 1) > 1
        if repeatOn != repeating { repeatOn = repeating }
        if let liked = state["isLiked"] as? Bool, liked != isLiked { isLiked = liked }

        let key = "\(bundle ?? ""):\(newTitle):\(newArtist):\(newAlbum)"
        if let base64 = state["artworkData"] as? String, key != artworkKey || artwork == nil {
            artworkKey = key
            decodeArtwork(base64, key: key)
        } else if key != artworkKey {
            artworkKey = key
            // New song, artwork not here yet; keep the old one briefly.
        }
    }

    private func clear() {
        bundleID = nil
        title = ""; artist = ""; album = ""
        isPlaying = false
        duration = 0
        elapsed = 0
        artwork = nil
        palette = .neutral
        artworkKey = ""
    }

    private func decodeArtwork(_ base64: String, key: String) {
        Task.detached(priority: .utility) {
            guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
                  let image = NSImage(data: data) else { return }
            let palette = Palette.extract(from: image)
            await MainActor.run {
                guard self.artworkKey == key else { return }
                withAnimation(.easeInOut(duration: 0.5)) {
                    self.artwork = image
                    self.palette = palette
                }
            }
        }
    }

    private func number(_ value: Any?) -> Double? {
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        if let value = value as? NSNumber { return value.doubleValue }
        return nil
    }

    // MARK: Controls

    func playPause() {
        elapsed = position()
        elapsedAt = Date()
        isPlaying.toggle()
        send(["send", "2"])
    }

    func next() { send(["send", "4"]) }
    func previous() { send(["send", "5"]) }

    func seek(to seconds: Double) {
        let clamped = max(0, min(seconds, duration))
        elapsed = clamped
        elapsedAt = Date()
        positionStamp &+= 1
        send(["seek", String(Int(clamped * 1_000_000))])
    }

    func toggleShuffle() {
        shuffleOn.toggle()
        send(["shuffle", shuffleOn ? "3" : "1"])
    }

    func toggleRepeat() {
        repeatOn.toggle()
        send(["repeat", repeatOn ? "3" : "1"])
    }

    /// Music takes a favourite through AppleScript; other apps through
    /// MediaRemote's like command when they support it.
    func toggleLike() {
        isLiked.toggle()
        if bundleID == "com.apple.Music" {
            let value = isLiked ? "true" : "false"
            commandQueue.async {
                let script = NSAppleScript(source: "tell application \"Music\" to set favorited of current track to \(value)")
                var error: NSDictionary?
                script?.executeAndReturnError(&error)
            }
        } else {
            send(["send", "106", "--force"])
        }
    }

    private func send(_ arguments: [String]) {
        let script = Self.script.path, framework = Self.framework.path
        commandQueue.async {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            task.arguments = [script, framework] + arguments
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            try? task.run()
            task.waitUntilExit()
        }
    }
}
