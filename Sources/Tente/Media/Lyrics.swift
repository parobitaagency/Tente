import Combine
import Foundation

/// Time-synced lyrics from LRCLIB (free, no key). Fetched once per song.
@MainActor
final class Lyrics: ObservableObject {
    static let shared = Lyrics()

    struct Line: Equatable {
        let time: Double
        let text: String
    }

    @Published private(set) var lines: [Line] = []
    private var songKey = ""
    private var cache: [String: [Line]] = [:]
    private var watch: AnyCancellable?

    func start() {
        let music = NowPlaying.shared
        watch = music.$title.combineLatest(music.$artist)
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] title, artist in
                MainActor.assumeIsolated { self?.load(title: title, artist: artist) }
            }
    }

    /// The line playing at a position, with the user's sync nudge applied.
    func currentIndex(at position: Double) -> Int? {
        let t = position + Prefs.shared.lyricsSync / 1000
        guard let first = lines.first, t >= first.time - 0.2 else { return nil }
        var low = 0, high = lines.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lines[mid].time <= t { low = mid } else { high = mid - 1 }
        }
        return low
    }

    func currentLine(at position: Double) -> String? {
        guard let index = currentIndex(at: position) else { return nil }
        let text = lines[index].text
        return text.isEmpty ? nil : text
    }

    private func load(title: String, artist: String) {
        let key = "\(artist)\u{1}\(title)"
        guard key != songKey else { return }
        songKey = key
        lines = []
        guard !title.isEmpty else { return }
        if let cached = cache[key] {
            lines = cached
            return
        }
        let duration = NowPlaying.shared.duration
        let album = NowPlaying.shared.album
        Task {
            let found = await Self.fetch(title: title, artist: artist, album: album, duration: duration)
            guard self.songKey == key else { return }
            self.cache[key] = found
            self.lines = found
        }
    }

    nonisolated private static func fetch(title: String, artist: String, album: String, duration: Double) async -> [Line] {
        var exact = URLComponents(string: "https://lrclib.net/api/get")!
        exact.queryItems = [
            .init(name: "track_name", value: title),
            .init(name: "artist_name", value: artist),
            .init(name: "album_name", value: album),
            .init(name: "duration", value: String(Int(duration.rounded()))),
        ]
        if let synced = await request(exact.url), let lines = parse(synced), !lines.isEmpty {
            return lines
        }
        var search = URLComponents(string: "https://lrclib.net/api/search")!
        search.queryItems = [.init(name: "track_name", value: title), .init(name: "artist_name", value: artist)]
        guard let url = search.url,
              let data = try? await session.data(from: url).0,
              let results = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        let best = results.first { result in
            guard result["syncedLyrics"] is String else { return false }
            let length = result["duration"] as? Double ?? 0
            return duration == 0 || abs(length - duration) < 4
        }
        return (best?["syncedLyrics"] as? String).flatMap(parse) ?? []
    }

    nonisolated private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpAdditionalHeaders = ["User-Agent": "Tente/0.1 (https://github.com/parobitaagency/tente)"]
        config.timeoutIntervalForRequest = 10
        return URLSession(configuration: config)
    }()

    nonisolated private static func request(_ url: URL?) async -> String? {
        guard let url, let result = try? await session.data(from: url),
              (result.1 as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: result.0) as? [String: Any] else { return nil }
        return json["syncedLyrics"] as? String
    }

    /// "[01:23.45] text" lines into sorted times.
    nonisolated static func parse(_ lrc: String) -> [Line]? {
        var result: [Line] = []
        for raw in lrc.split(separator: "\n", omittingEmptySubsequences: true) {
            var rest = Substring(raw)
            var times: [Double] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                let parts = tag.split(separator: ":")
                if parts.count == 2, let minutes = Double(parts[0]),
                   let seconds = Double(parts[1].replacingOccurrences(of: ",", with: ".")) {
                    times.append(minutes * 60 + seconds)
                }
                rest = rest[rest.index(after: close)...]
            }
            let text = rest.trimmingCharacters(in: .whitespaces)
            for time in times { result.append(Line(time: time, text: text)) }
        }
        return result.isEmpty ? nil : result.sorted { $0.time < $1.time }
    }
}
