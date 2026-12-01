import Combine
import Foundation
import IOKit.ps

/// The Mac's battery, from IOKit power source notifications.
@MainActor
final class BatteryMonitor: ObservableObject {
    static let shared = BatteryMonitor()

    @Published private(set) var percent = 100
    @Published private(set) var charging = false
    @Published private(set) var onAC = false
    @Published private(set) var hasBattery = false

    private var source: CFRunLoopSource?

    func start() {
        read(announce: false)
        let context = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<BatteryMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.read(announce: true) }
        }, context)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
    }

    private func read(announce: Bool) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        let wasOnAC = onAC
        var found = false
        for item in list {
            guard let description = IOPSGetPowerSourceDescription(info, item)?.takeUnretainedValue() as? [String: Any],
                  (description[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            found = true
            let current = description[kIOPSCurrentCapacityKey] as? Int ?? 100
            let max = description[kIOPSMaxCapacityKey] as? Int ?? 100
            percent = max > 0 ? Int((Double(current) / Double(max) * 100).rounded()) : current
            charging = description[kIOPSIsChargingKey] as? Bool ?? false
            onAC = (description[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
        }
        hasBattery = found
        if announce, found, onAC, !wasOnAC, Prefs.shared.chargerOverlay {
            OverlayCenter.shared.show(.battery(percent: percent, charging: true), for: Prefs.shared.batteryDuration)
        }
    }
}
