import AppKit
import Combine
import ServiceManagement

/// Everything the person can change.
final class Prefs: ObservableObject {
    static let shared = Prefs()
    /// Fires after any preference has been written.
    let didChange = PassthroughSubject<Void, Never>()

    // MARK: General
    var showMenuBarIcon: Bool { get { value("showMenuBarIcon", true) } set { store("showMenuBarIcon", newValue) } }
    var expandOnHover: Bool { get { value("expandOnHover", true) } set { store("expandOnHover", newValue) } }
    var haptics: Bool { get { value("haptics", true) } set { store("haptics", newValue) } }
    var hideInFullscreen: Bool { get { value("hideInFullscreen", true) } set { store("hideInFullscreen", newValue) } }
    var hideFromCapture: Bool { get { value("hideFromCapture", false) } set { store("hideFromCapture", newValue) } }
    /// "notch" (built-in display only) or "all".
    var screens: String { get { value("screens", "notch") } set { store("screens", newValue) } }
    var simulateNotch: Bool { get { value("simulateNotch", true) } set { store("simulateNotch", newValue) } }
    var notchWidthAdjust: Double { get { value("notchWidthAdjust", 0.0) } set { store("notchWidthAdjust", newValue) } }
    var notchHeightAdjust: Double { get { value("notchHeightAdjust", 0.0) } set { store("notchHeightAdjust", newValue) } }
    /// Seconds the pointer rests on the notch before it opens.
    var hoverDelay: Double { get { value("hoverDelay", 0.3) } set { store("hoverDelay", newValue) } }
    /// "auto", "player", "weather", "shelf" or "last".
    var hoverPage: String { get { value("hoverPage", "auto") } set { store("hoverPage", newValue) } }
    var swipePages: Bool { get { value("swipePages", true) } set { store("swipePages", newValue) } }

    // MARK: Media
    var mediaPlayer: Bool { get { value("mediaPlayer", true) } set { store("mediaPlayer", newValue) } }
    /// "auto", "spotify" or "music".
    var mediaSource: String { get { value("mediaSource", "auto") } set { store("mediaSource", newValue) } }
    /// "heart", "shuffle", "repeat" or "none".
    var leftButton: String { get { value("leftButton", "heart") } set { store("leftButton", newValue) } }
    /// "instant", "delay" or "never".
    var collapseOnPause: String { get { value("collapseOnPause", "delay") } set { store("collapseOnPause", newValue) } }
    var matchSongColor: Bool { get { value("matchSongColor", true) } set { store("matchSongColor", newValue) } }
    /// "black" or "glass".
    var playerStyle: String { get { value("playerStyle", "black") } set { store("playerStyle", newValue) } }
    /// Open player scale, 0.8...1.3.
    var playerScale: Double { get { value("playerScale", 1.0) } set { store("playerScale", newValue) } }
    /// Extra width for the open player, in points.
    var playerExtraWidth: Double { get { value("playerExtraWidth", 0.0) } set { store("playerExtraWidth", newValue) } }
    /// Liquid Glass knobs: 1 = the Canopy look (new keys; the old ones never worked).
    var glassRefraction: Double { get { value("glass2Refraction", 1.0) } set { store("glass2Refraction", newValue) } }
    var glassRainbow: Double { get { value("glass2Rainbow", 1.0) } set { store("glass2Rainbow", newValue) } }
    var glassFrost: Double { get { value("glass2Frost", 1.0) } set { store("glass2Frost", newValue) } }
    var glassRim: Double { get { value("glass2Rim", 1.0) } set { store("glass2Rim", newValue) } }
    /// Liquid Glass strength, 0...1 (old).
    var glassIntensity: Double { get { value("glassIntensity", 0.5) } set { store("glassIntensity", newValue) } }
    var notchLyrics: Bool { get { value("notchLyrics", true) } set { store("notchLyrics", newValue) } }
    var visualizer: Bool { get { value("visualizer", true) } set { store("visualizer", newValue) } }

    // MARK: Lock screen
    var lockScreen: Bool { get { value("lockScreen", true) } set { store("lockScreen", newValue) } }
    /// "clear" or "frosted".
    var glassStyle: String { get { value("glassStyle", "clear") } set { store("glassStyle", newValue) } }
    var glassCard: Bool { get { value("glassCard", true) } set { store("glassCard", newValue) } }
    /// 0 is low on the screen, 1 high. Default 0.36.
    var cardPosition: Double { get { value("cardPosition", 0.36) } set { store("cardPosition", newValue) } }
    var lockWidgets: Bool { get { value("lockWidgets", true) } set { store("lockWidgets", newValue) } }
    /// The artwork fills the lock screen behind the card.
    var fullArt: Bool { get { value("fullArt", false) } set { store("fullArt", newValue) } }
    /// Full Art plays Apple Music's animated cover when the album has one.
    var motionArt: Bool { get { value("motionArt", true) } set { store("motionArt", newValue) } }
    var keepAwake: Bool { get { value("keepAwake", false) } set { store("keepAwake", newValue) } }
    var lockLyrics: Bool { get { value("lockLyrics", true) } set { store("lockLyrics", newValue) } }
    /// Lyrics timing nudge in milliseconds.
    var lyricsSync: Double { get { value("lyricsSync", 0.0) } set { store("lyricsSync", newValue) } }

    // MARK: Sensory
    /// "notch" or "apple".
    var sensoryStyle: String { get { value("sensoryStyle", "notch") } set { store("sensoryStyle", newValue) } }
    var brightnessOverlay: Bool { get { value("brightnessOverlay", true) } set { store("brightnessOverlay", newValue) } }
    var volumeOverlay: Bool { get { value("volumeOverlay", true) } set { store("volumeOverlay", newValue) } }
    var sensoryMatchColor: Bool { get { value("sensoryMatchColor", true) } set { store("sensoryMatchColor", newValue) } }
    /// "icon" or "name".
    var labelStyle: String { get { value("labelStyle", "icon") } set { store("labelStyle", newValue) } }
    var sensoryDuration: Double { get { value("sensoryDuration", 3.0) } set { store("sensoryDuration", newValue) } }

    // MARK: Battery
    var chargerOverlay: Bool { get { value("chargerOverlay", true) } set { store("chargerOverlay", newValue) } }
    /// "26" (bolt) or "27" (filled green bar).
    var batteryStyle: String { get { value("batteryStyle", "27") } set { store("batteryStyle", newValue) } }
    var batteryDuration: Double { get { value("batteryDuration", 5.0) } set { store("batteryDuration", newValue) } }

    // MARK: Focus
    var focusOverlay: Bool { get { value("focusOverlay", true) } set { store("focusOverlay", newValue) } }
    var focusOnLockScreen: Bool { get { value("focusOnLockScreen", true) } set { store("focusOnLockScreen", newValue) } }
    /// While a Focus is on, overlays switched off here stay hidden.
    var focusAllowsSensory: Bool { get { value("focusAllowsSensory", true) } set { store("focusAllowsSensory", newValue) } }
    var focusAllowsBattery: Bool { get { value("focusAllowsBattery", true) } set { store("focusAllowsBattery", newValue) } }
    var focusAllowsAccessories: Bool { get { value("focusAllowsAccessories", true) } set { store("focusAllowsAccessories", newValue) } }

    // MARK: Weather
    var weather: Bool { get { value("weather", true) } set { store("weather", newValue) } }
    /// "c" or "f".
    var weatherUnit: String { get { value("weatherUnit", "c") } set { store("weatherUnit", newValue) } }
    var weatherAltLayout: Bool { get { value("weatherAltLayout", false) } set { store("weatherAltLayout", newValue) } }
    /// Used when location is off. Empty means "use location".
    var weatherCity: String { get { value("weatherCity", "") } set { store("weatherCity", newValue) } }

    // MARK: Accessories
    var accessoryConnect: Bool { get { value("accessoryConnect", true) } set { store("accessoryConnect", newValue) } }
    var outputChange: Bool { get { value("outputChange", true) } set { store("outputChange", newValue) } }
    var listeningMode: Bool { get { value("listeningMode", true) } set { store("listeningMode", newValue) } }
    var accessoryDuration: Double { get { value("accessoryDuration", 4.0) } set { store("accessoryDuration", newValue) } }
    /// "single" (one bud) or "pair".
    var accessoryStyle: String { get { value("accessoryStyle", "pair") } set { store("accessoryStyle", newValue) } }
    var glyphInPlayer: Bool { get { value("glyphInPlayer", true) } set { store("glyphInPlayer", newValue) } }
    /// Galaxy Buds colour for the drawing: "graphite", "white", "olive", "lavender".
    var budsColor: String { get { value("budsColor", "graphite") } set { store("budsColor", newValue) } }

    private init() {}

    private func value<T>(_ key: String, _ fallback: T) -> T {
        (UserDefaults.standard.object(forKey: key) as? T) ?? fallback
    }

    private func store(_ key: String, _ newValue: some Any) {
        objectWillChange.send()
        UserDefaults.standard.set(newValue, forKey: key)
        DispatchQueue.main.async { self.didChange.send() }
    }

    var launchesAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Tente: launch at login change failed: \(error)")
            }
            objectWillChange.send()
        }
    }

    /// Every preference back to its default. Launch at Login is left alone.
    func resetAll() {
        objectWillChange.send()
        let defaults = UserDefaults.standard
        if let domain = Bundle.main.bundleIdentifier {
            defaults.removePersistentDomain(forName: domain)
        }
        didChange.send()
    }
}
