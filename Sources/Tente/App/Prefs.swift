import AppKit
import Combine
import ServiceManagement

/// A UserDefaults-backed preference that also tells `Prefs` it changed, so
/// SwiftUI views and Combine subscribers update.
@propertyWrapper
struct Pref<Value> {
    let key: String
    let defaultValue: Value

    init(wrappedValue: Value, _ key: String) {
        self.key = key
        defaultValue = wrappedValue
    }

    static subscript(
        _enclosingInstance prefs: Prefs,
        wrapped _: ReferenceWritableKeyPath<Prefs, Value>,
        storage: ReferenceWritableKeyPath<Prefs, Pref<Value>>
    ) -> Value {
        get {
            let pref = prefs[keyPath: storage]
            return (UserDefaults.standard.object(forKey: pref.key) as? Value) ?? pref.defaultValue
        }
        set {
            prefs.objectWillChange.send()
            UserDefaults.standard.set(newValue, forKey: prefs[keyPath: storage].key)
            DispatchQueue.main.async { prefs.didChange.send() }
        }
    }

    @available(*, unavailable, message: "Pref only works inside Prefs")
    var wrappedValue: Value {
        get { fatalError() }
        set { fatalError() }
    }
}

/// Everything the person can change.
final class Prefs: ObservableObject {
    static let shared = Prefs()
    /// Fires after any preference has been written.
    let didChange = PassthroughSubject<Void, Never>()

    // MARK: General
    @Pref("showMenuBarIcon") var showMenuBarIcon = true
    @Pref("expandOnHover") var expandOnHover = true
    @Pref("haptics") var haptics = true
    @Pref("hideInFullscreen") var hideInFullscreen = true
    @Pref("hideFromCapture") var hideFromCapture = false
    /// "notch" (built-in display only) or "all".
    @Pref("screens") var screens = "notch"
    @Pref("simulateNotch") var simulateNotch = true
    @Pref("notchWidthAdjust") var notchWidthAdjust = 0.0
    @Pref("notchHeightAdjust") var notchHeightAdjust = 0.0
    @Pref("swipePages") var swipePages = true

    // MARK: Media
    @Pref("mediaPlayer") var mediaPlayer = true
    /// "auto", "spotify" or "music".
    @Pref("mediaSource") var mediaSource = "auto"
    /// "heart", "shuffle", "repeat" or "none".
    @Pref("leftButton") var leftButton = "heart"
    /// "instant", "delay" or "never".
    @Pref("collapseOnPause") var collapseOnPause = "delay"
    @Pref("matchSongColor") var matchSongColor = true
    /// "black" or "glass".
    @Pref("playerStyle") var playerStyle = "black"
    @Pref("notchLyrics") var notchLyrics = true
    @Pref("visualizer") var visualizer = true

    // MARK: Lock screen
    @Pref("lockScreen") var lockScreen = true
    /// "clear" or "frosted".
    @Pref("glassStyle") var glassStyle = "clear"
    @Pref("glassCard") var glassCard = true
    /// 0 is low on the screen, 1 high. Default 0.36.
    @Pref("cardPosition") var cardPosition = 0.36
    @Pref("lockWidgets") var lockWidgets = true
    /// The artwork fills the lock screen behind the card.
    @Pref("fullArt") var fullArt = false
    @Pref("keepAwake") var keepAwake = false
    @Pref("lockLyrics") var lockLyrics = true
    /// Lyrics timing nudge in milliseconds.
    @Pref("lyricsSync") var lyricsSync = 0.0

    // MARK: Sensory
    /// "notch" or "apple".
    @Pref("sensoryStyle") var sensoryStyle = "notch"
    @Pref("brightnessOverlay") var brightnessOverlay = true
    @Pref("volumeOverlay") var volumeOverlay = true
    @Pref("sensoryMatchColor") var sensoryMatchColor = true
    /// "icon" or "name".
    @Pref("labelStyle") var labelStyle = "icon"
    @Pref("sensoryDuration") var sensoryDuration = 3.0

    // MARK: Battery
    @Pref("chargerOverlay") var chargerOverlay = true
    /// "26" (bolt) or "27" (filled green bar).
    @Pref("batteryStyle") var batteryStyle = "27"
    @Pref("batteryDuration") var batteryDuration = 5.0

    // MARK: Focus
    @Pref("focusOverlay") var focusOverlay = true
    @Pref("focusOnLockScreen") var focusOnLockScreen = true
    /// While a Focus is on, overlays switched off here stay hidden.
    @Pref("focusAllowsSensory") var focusAllowsSensory = true
    @Pref("focusAllowsBattery") var focusAllowsBattery = true
    @Pref("focusAllowsAccessories") var focusAllowsAccessories = true

    // MARK: Weather
    @Pref("weather") var weather = true
    /// "c" or "f".
    @Pref("weatherUnit") var weatherUnit = "c"
    @Pref("weatherAltLayout") var weatherAltLayout = false
    /// Used when location is off. Empty means "use location".
    @Pref("weatherCity") var weatherCity = ""

    // MARK: Accessories
    @Pref("accessoryConnect") var accessoryConnect = true
    @Pref("outputChange") var outputChange = true
    @Pref("listeningMode") var listeningMode = true
    @Pref("accessoryDuration") var accessoryDuration = 4.0
    /// "single" (one bud) or "pair".
    @Pref("accessoryStyle") var accessoryStyle = "pair"
    @Pref("glyphInPlayer") var glyphInPlayer = true
    /// Galaxy Buds colour for the drawing: "graphite", "white", "olive", "lavender".
    @Pref("budsColor") var budsColor = "graphite"

    private init() {}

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
