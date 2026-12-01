import AVFoundation
import AppKit
import Combine

/// Apple Music's animated album covers ("motion artwork"), as iPhone and
/// Canopy show them on the lock screen.
///
/// No account or developer token: the iTunes Search API gives the album's
/// id, and the public music.apple.com album page carries the square motion
/// cover as an HLS stream (`motionDetailSquare` → `video`). Looked up once
/// per album and cached. The player exists only while the lock screen shows
/// Full Art, muted and looping, so it costs nothing the rest of the time.
@MainActor
final class MotionArtwork: ObservableObject {
    static let shared = MotionArtwork()

    /// The square motion cover of the current album, when it has one.
    @Published private(set) var url: URL?
    /// Playing while active (lock screen Full Art), otherwise nil.
    @Published private(set) var player: AVQueuePlayer?

    private var looper: AVPlayerLooper?
    private var active = false
    private var cache: [String: URL?] = [:]
    private var lookup: Task<Void, Never>?
    private var currentKey = ""
    private var cancellables = Set<AnyCancellable>()

    func start() {
        let music = NowPlaying.shared
        music.$album.combineLatest(music.$artist)
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] album, artist in
                MainActor.assumeIsolated { self?.songChanged(album: album, artist: artist) }
            }
            .store(in: &cancellables)
        Prefs.shared.didChange
            .sink { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.songChanged(album: NowPlaying.shared.album, artist: NowPlaying.shared.artist)
                }
            }
            .store(in: &cancellables)
    }

    /// Lock screen Full Art appeared or went away.
    func setActive(_ on: Bool) {
        guard on != active else { return }
        active = on
        rebuildPlayer()
    }

    private var wanted: Bool { Prefs.shared.fullArt && Prefs.shared.motionArt }

    private func songChanged(album: String, artist: String) {
        let key = Self.normalize(artist) + "|" + Self.normalize(album)
        guard wanted, !album.isEmpty, !artist.isEmpty else {
            setURL(nil)
            return
        }
        guard key != currentKey else { return }
        currentKey = key
        lookup?.cancel()
        if let cached = cache[key] {
            setURL(cached)
            return
        }
        setURL(nil)
        lookup = Task { [weak self] in
            let found = await Self.find(artist: artist, album: album)
            guard !Task.isCancelled, let self else { return }
            self.cache[key] = found
            if self.currentKey == key { self.setURL(found) }
        }
    }

    private func setURL(_ new: URL?) {
        guard new != url else { return }
        url = new
        rebuildPlayer()
    }

    private func rebuildPlayer() {
        player?.pause()
        looper?.disableLooping()
        looper = nil
        player = nil
        guard active, let url else { return }
        let item = AVPlayerItem(url: url)
        // It also fills the whole screen behind the clock: ask for a sharp
        // variant, but not the 4K one.
        item.preferredMaximumResolution = CGSize(width: 2048, height: 2048)
        let queue = AVQueuePlayer()
        queue.isMuted = true
        queue.preventsDisplaySleepDuringVideoPlayback = false
        looper = AVPlayerLooper(player: queue, templateItem: item)
        queue.play()
        player = queue
    }

    // MARK: Lookup

    private static var storefront: String {
        (Locale.current.region?.identifier ?? "US").lowercased()
    }

    private static func find(artist: String, album: String) async -> URL? {
        for store in Set([storefront, "us"]) {
            guard let id = await albumID(artist: artist, album: album, store: store) else { continue }
            if let url = await motionURL(albumID: id, store: store) { return url }
        }
        return nil
    }

    private struct SearchResult: Decodable {
        struct Item: Decodable {
            let collectionId: Int
            let collectionName: String
            let artistName: String
        }
        let results: [Item]
    }

    private static func albumID(artist: String, album: String, store: String) async -> Int? {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: "\(artist) \(cleanAlbum(album))"),
            URLQueryItem(name: "entity", value: "album"),
            URLQueryItem(name: "limit", value: "10"),
            URLQueryItem(name: "country", value: store),
        ]
        guard let url = components.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let decoded = try? JSONDecoder().decode(SearchResult.self, from: data) else { return nil }
        let wantAlbum = normalize(cleanAlbum(album))
        let wantArtist = normalize(artist)
        let byArtist = decoded.results.filter {
            let name = normalize($0.artistName)
            return name.contains(wantArtist) || wantArtist.contains(name)
        }
        // Exact title first; then one containing the other ("Album" vs
        // "Album (Bonus)"). Never a different album: its cover would be wrong.
        if let exact = byArtist.first(where: { normalize(cleanAlbum($0.collectionName)) == wantAlbum }) {
            return exact.collectionId
        }
        return byArtist.first(where: {
            let name = normalize(cleanAlbum($0.collectionName))
            return !name.isEmpty && (name.contains(wantAlbum) || wantAlbum.contains(name))
        })?.collectionId
    }

    private static func motionURL(albumID: Int, store: String) async -> URL? {
        guard let url = URL(string: "https://music.apple.com/\(store)/album/\(albumID)") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              var html = String(data: data, encoding: .utf8) else { return nil }
        html = html.replacingOccurrences(of: "\\u002F", with: "/")
        guard let start = html.range(of: "\"motionDetailSquare\"") else { return nil }
        let window = html[start.upperBound...].prefix(6000)
        guard let match = window.range(of: #""video":"https://[^"]+?\.m3u8""#, options: .regularExpression) else { return nil }
        let quoted = window[match].dropFirst("\"video\":\"".count).dropLast()
        return URL(string: String(quoted))
    }

    /// "Money On Money (feat. Future) - Single" → "Money On Money (feat. Future)".
    private static func cleanAlbum(_ album: String) -> String {
        var name = album
        for suffix in [" - Single", " - EP", " (Deluxe)", " (Deluxe Edition)"] where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
        }
        return name
    }

    private static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }
}
