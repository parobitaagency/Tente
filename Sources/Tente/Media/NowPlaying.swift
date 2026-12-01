import AppKit
import Combine
import SwiftUI

/// What is playing, from any app, read through MediaRemoteAdapter.
///
/// macOS 15.4 closed MediaRemote to ordinary apps; `/usr/bin/perl` still has
/// the entitlement, so the adapter runs inside a perl process and streams
/// JSON lines to us. One long-lived process, no polling.
///
/// When nothing is playing, the last song stays here (also across launches)
/// so the player can show it and pressing play starts that app again.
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
    /// A media session is live right now (playing or paused in an app).
    @Published private(set) var isActive = false
    @Published private(set) var shuffleOn = false
    @Published private(set) var repeatOn = false
    @Published private(set) var isLiked = false
    /// Bumps on every seek or position report, so views can resync.
    @Published private(set) var positionStamp = 0

    private var elapsed: Double = 0
    private var elapsedAt = Date()
    private var rate: Double = 1
    private var state: [String: Any] = [:]
    private var songKey = ""
    /// Which artwork bytes are on screen, so a new song's art is never
    /// mistaken for the old one.
    private var artworkSignature = 0
    private var songArtworkCheck: Task<Void, Never>?

    private var process: Process?
    private var buffer = Data()
    private var restartDelay: Double = 1
    private var prefsWatch: AnyCancellable?
    private let commandQueue = DispatchQueue(label: "com.parobita.tente.mediacommands", qos: .userInitiated)

    /// A live session the chosen source allows.
    var hasTrack: Bool { isActive && !title.isEmpty }
    /// Live or remembered: something to show in the player.
    var hasAnyTrack: Bool { !title.isEmpty }

    var appName: String {
        guard let url = appURL else { return "" }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    var appIcon: NSImage? {
        appURL.map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    private var appURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID ?? "com.apple.Music")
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
        if title.isEmpty { restoreLastTrack() }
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

    func stop() {
        process?.terminationHandler = nil
        process?.terminate()
        process = nil
    }

    private func processEnded() {
        process = nil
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
            if object["diff"] as? Bool ?? false {
                for (key, value) in payload {
                    if value is NSNull { state.removeValue(forKey: key) } else { state[key] = value }
                }
            } else {
                state = payload
            }
            apply()
        }
        if buffer.count > 8_000_000 { buffer.removeAll() }
    }

    // MARK: State

    private func apply() {
        let bundle = (state["parentApplicationBundleIdentifier"] as? String) ?? (state["bundleIdentifier"] as? String)
        let allowed: Bool = {
            guard let bundle else { return false }
            switch Prefs.shared.mediaSource {
            case "spotify": return bundle == "com.spotify.client"
            case "music": return bundle == "com.apple.Music"
            default: return true
            }
        }()
        let newTitle = allowed ? (state["title"] as? String ?? "") : ""
        guard allowed, !newTitle.isEmpty else {
            endSession()
            return
        }

        if !isActive { isActive = true }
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

        let key = "\(bundle ?? "")\u{1}\(newTitle)\u{1}\(newArtist)\u{1}\(newAlbum)"
        let newSong = key != songKey
        if newSong {
            songKey = key
            saveLastTrack()
        }

        if let base64 = state["artworkData"] as? String {
            let signature = Self.signature(of: base64)
            if signature != artworkSignature {
                artworkSignature = signature
                decodeArtwork(base64, signature: signature)
            }
        }
        if newSong {
            // If the new song brings no art of its own, do not keep showing
            // the previous song's cover.
            let artBefore = artworkSignature
            songArtworkCheck?.cancel()
            songArtworkCheck = Task { [weak self] in
                try? await Task.sleep(for: .seconds(2.5))
                guard let self, !Task.isCancelled, self.songKey == key, self.artworkSignature == artBefore,
                      self.state["artworkData"] == nil else { return }
                withAnimation(.easeInOut(duration: 0.3)) {
                    self.artwork = nil
                    self.palette = .neutral
                }
            }
        }
    }

    /// The app stopped reporting: keep the song as "last played".
    private func endSession() {
        guard isActive else { return }
        isActive = false
        isPlaying = false
        elapsed = position()
        elapsedAt = Date()
        saveLastTrack()
    }

    private static func signature(of base64: String) -> Int {
        var hasher = Hasher()
        hasher.combine(base64.count)
        hasher.combine(base64.prefix(256))
        hasher.combine(base64.suffix(256))
        return hasher.finalize()
    }

    private func decodeArtwork(_ base64: String, signature: Int) {
        Task.detached(priority: .utility) {
            guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
                  let image = NSImage(data: data) else { return }
            let palette = Palette.extract(from: image)
            await MainActor.run {
                guard self.artworkSignature == signature else { return }
                withAnimation(.easeInOut(duration: 0.45)) {
                    self.artwork = image
                    self.palette = palette
                }
                self.saveLastArtwork(data)
            }
        }
    }

    private func number(_ value: Any?) -> Double? {
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        if let value = value as? NSNumber { return value.doubleValue }
        return nil
    }

    // MARK: Last played

    private static var supportFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("Tente", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func saveLastTrack() {
        guard !title.isEmpty else { return }
        UserDefaults.standard.set(["title": title, "artist": artist, "album": album,
                                   "bundleID": bundleID ?? "com.apple.Music", "duration": duration],
                                  forKey: "lastTrack")
    }

    private func saveLastArtwork(_ data: Data) {
        let url = Self.supportFolder.appendingPathComponent("last-artwork")
        DispatchQueue.global(qos: .utility).async { try? data.write(to: url) }
    }

    private func restoreLastTrack() {
        guard let saved = UserDefaults.standard.dictionary(forKey: "lastTrack"),
              let savedTitle = saved["title"] as? String, !savedTitle.isEmpty else { return }
        title = savedTitle
        artist = saved["artist"] as? String ?? ""
        album = saved["album"] as? String ?? ""
        bundleID = saved["bundleID"] as? String
        duration = saved["duration"] as? Double ?? 0
        elapsed = 0
        if let data = try? Data(contentsOf: Self.supportFolder.appendingPathComponent("last-artwork")),
           let image = NSImage(data: data) {
            artwork = image
            palette = Palette.extract(from: image)
        }
    }

    // MARK: Controls

    /// The script name for the remembered app, when AppleScript can drive it.
    private var scriptableApp: String? {
        switch bundleID ?? "com.apple.Music" {
        case "com.apple.Music": "Music"
        case "com.spotify.client": "Spotify"
        default: nil
        }
    }

    func playPause() {
        guard isActive else {
            resumeLastApp()
            return
        }
        elapsed = position()
        elapsedAt = Date()
        isPlaying.toggle()
        send(["send", "2"])
    }

    func next() {
        if isActive { send(["send", "4"]) } else { script("next track") }
    }

    func previous() {
        if isActive { send(["send", "5"]) } else { script("previous track") }
    }

    /// Nothing is playing: open the last app and play from where it was.
    private func resumeLastApp() {
        isPlaying = true
        if scriptableApp != nil {
            script("play")
        } else if let url = appURL {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.send(["send", "0", "--force"]) }
        }
    }

    /// Runs `tell application "<app>" to <command>`; this launches the app.
    private func script(_ command: String) {
        guard let app = scriptableApp else { return }
        commandQueue.async {
            var error: NSDictionary?
            NSAppleScript(source: "tell application \"\(app)\" to \(command)")?.executeAndReturnError(&error)
            if let error { NSLog("Tente: AppleScript \(command) failed: \(error)") }
        }
    }

    func seek(to seconds: Double) {
        let clamped = max(0, min(seconds, duration))
        elapsed = clamped
        elapsedAt = Date()
        positionStamp &+= 1
        if isActive { send(["seek", String(Int(clamped * 1_000_000))]) }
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
            script("set favorited of current track to \(isLiked ? "true" : "false")")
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
