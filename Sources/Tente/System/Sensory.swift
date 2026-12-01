import AppKit
import Combine
import CoreGraphics

/// Turns volume and brightness changes into overlays.
///
/// Volume comes from CoreAudio listeners. Brightness comes from the private
/// DisplayServices framework: a change notification where it exists, and a
/// slow (1 s) read otherwise. No Accessibility permission is needed, so
/// macOS still draws its own indicator alongside ours.
@MainActor
final class SensoryMonitor {
    static let shared = SensoryMonitor()

    private var cancellables = Set<AnyCancellable>()
    private var brightness: Float = -1
    private var startedAt = Date()
    private var fallbackTimer: Timer?

    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias RegisterForChanges = @convention(c) (CGDirectDisplayID, UnsafeRawPointer?, CFNotificationCallback) -> Int32

    private static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static let getBrightness: GetBrightness? = {
        guard let handle, let symbol = dlsym(handle, "DisplayServicesGetBrightness") else { return nil }
        return unsafeBitCast(symbol, to: GetBrightness.self)
    }()
    private static let register: RegisterForChanges? = {
        guard let handle, let symbol = dlsym(handle, "DisplayServicesRegisterForBrightnessChangeNotifications") else { return nil }
        return unsafeBitCast(symbol, to: RegisterForChanges.self)
    }()

    func start() {
        startedAt = Date()
        let audio = AudioOutput.shared
        audio.volumeChanged
            .sink { [weak self] in MainActor.assumeIsolated { self?.volumeDidChange() } }
            .store(in: &cancellables)

        brightness = readBrightness() ?? -1
        let display = CGMainDisplayID()
        if let register = Self.register {
            let observer = Unmanaged.passUnretained(self).toOpaque()
            let result = register(display, observer) { _, observer, _, _, _ in
                guard let observer else { return }
                let monitor = Unmanaged<SensoryMonitor>.fromOpaque(observer).takeUnretainedValue()
                DispatchQueue.main.async { MainActor.assumeIsolated { monitor.brightnessMaybeChanged() } }
            }
            if result != 0 { startFallback() }
        } else {
            startFallback()
        }
    }

    private func startFallback() {
        guard Self.getBrightness != nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.brightnessMaybeChanged() }
        }
        timer.tolerance = 0.4
        RunLoop.main.add(timer, forMode: .common)
        fallbackTimer = timer
    }

    private var settled: Bool { Date().timeIntervalSince(startedAt) > 2 }

    private func volumeDidChange() {
        let prefs = Prefs.shared
        guard settled, prefs.volumeOverlay else { return }
        let audio = AudioOutput.shared
        OverlayCenter.shared.show(.volume(level: audio.volume, muted: audio.muted), for: prefs.sensoryDuration)
    }

    private func brightnessMaybeChanged() {
        guard let value = readBrightness() else { return }
        defer { brightness = value }
        guard brightness >= 0, abs(value - brightness) > 0.004, settled, Prefs.shared.brightnessOverlay else { return }
        OverlayCenter.shared.show(.brightness(level: value), for: Prefs.shared.sensoryDuration)
    }

    private func readBrightness() -> Float? {
        guard let get = Self.getBrightness else { return nil }
        var value: Float = 0
        return get(CGMainDisplayID(), &value) == 0 ? value : nil
    }
}
