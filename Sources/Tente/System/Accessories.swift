import AppKit
import Combine
import IOBluetooth

/// Watches Bluetooth connections. AirPods report their battery through
/// IOBluetooth; Galaxy Buds through their own channel (see GalaxyBuds).
@MainActor
final class AccessoryMonitor: NSObject, ObservableObject {
    static let shared = AccessoryMonitor()

    /// The earbuds connected right now, if any; the player shows its glyph.
    @Published private(set) var connected: Accessory?

    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]
    private var galaxy: [String: GalaxyBudsLink] = [:]
    private var cancellables = Set<AnyCancellable>()
    private var startedAt = Date()

    func start() {
        startedAt = Date()
        connectNotification = IOBluetoothDevice.register(forConnectNotifications: self,
                                                         selector: #selector(deviceConnected(_:device:)))
        // Already connected at launch: track them, but do not announce.
        for case let device as IOBluetoothDevice in IOBluetoothDevice.pairedDevices() ?? [] where device.isConnected() {
            handleConnect(device, announce: false)
        }
        AudioOutput.shared.outputChanged
            .sink { [weak self] device in MainActor.assumeIsolated { self?.outputDidChange(device) } }
            .store(in: &cancellables)
    }

    @objc private func deviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        handleConnect(device, announce: true)
    }

    @objc private func deviceDisconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let address = device.addressString ?? ""
        disconnectNotifications.removeValue(forKey: address)?.unregister()
        galaxy.removeValue(forKey: address)?.close()
        if connected?.name == device.name { connected = nil }
    }

    private func handleConnect(_ device: IOBluetoothDevice, announce: Bool) {
        guard let model = Self.model(of: device) else { return }
        let address = device.addressString ?? UUID().uuidString
        if disconnectNotifications[address] == nil {
            disconnectNotifications[address] = device.register(forDisconnectNotification: self,
                                                               selector: #selector(deviceDisconnected(_:device:)))
        }
        let name = device.name ?? "Earbuds"
        if model == .galaxyBuds {
            let accessory = Accessory(model: .galaxyBuds, name: name)
            connected = accessory
            let link = GalaxyBudsLink(device: device)
            var announced = !announce
            link.onStatus = { [weak self] left, right, caseLevel in
                guard let self else { return }
                let updated = Accessory(model: .galaxyBuds, name: name, left: left, right: right, caseLevel: caseLevel)
                self.connected = updated
                if !announced {
                    announced = true
                    self.announce(updated)
                }
            }
            link.onNoiseControl = { [weak self] mode in self?.noiseControlChanged(mode) }
            galaxy[address] = link
            link.open()
            // If the buds never answer, still say they connected.
            if announce {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                    guard !announced, let self else { return }
                    announced = true
                    self.announce(accessory)
                }
            }
        } else {
            connected = Accessory(model: model, name: name)
            // AirPods fill in their battery a moment after connecting.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self else { return }
                let accessory = Self.airPodsBattery(device, model: model, name: name)
                self.connected = accessory
                if announce { self.announce(accessory) }
            }
        }
    }

    private func announce(_ accessory: Accessory) {
        let prefs = Prefs.shared
        guard prefs.accessoryConnect, Date().timeIntervalSince(startedAt) > 2 else { return }
        OverlayCenter.shared.show(.accessory(accessory), for: prefs.accessoryDuration)
    }

    private func outputDidChange(_ device: AudioOutput.Device) {
        let prefs = Prefs.shared
        guard prefs.outputChange, Date().timeIntervalSince(startedAt) > 2 else { return }
        // Earbuds that just connected already got their own overlay.
        if case .accessory = OverlayCenter.shared.current { return }
        OverlayCenter.shared.show(.output(name: device.name, symbol: device.symbol), for: prefs.accessoryDuration)
    }

    private func noiseControlChanged(_ mode: Int) {
        guard Prefs.shared.listeningMode else { return }
        let (title, symbol): (String, String) = switch mode {
        case 1: ("Noise Cancelling", "person.wave.2.fill")
        case 2: ("Ambient Sound", "ear.fill")
        case 3: ("Adaptive", "sparkles")
        default: ("Noise Control Off", "person.fill")
        }
        OverlayCenter.shared.show(.listening(mode: title, symbol: symbol), for: Prefs.shared.accessoryDuration)
    }

    // MARK: Device kinds

    private static func model(of device: IOBluetoothDevice) -> Accessory.Model? {
        let name = (device.name ?? "").lowercased()
        if name.contains("airpods max") { return .airPodsMax }
        if name.contains("airpods pro") { return .airPodsPro }
        if name.contains("airpods") { return .airPods }
        if name.contains("buds") { return .galaxyBuds }
        return nil
    }

    /// IOBluetoothDevice has undocumented battery properties for Apple
    /// headphones; read them only when present.
    private static func airPodsBattery(_ device: IOBluetoothDevice, model: Accessory.Model, name: String) -> Accessory {
        func level(_ key: String) -> Int? {
            guard device.responds(to: NSSelectorFromString(key)),
                  let value = device.value(forKey: key) as? NSNumber else { return nil }
            let number = value.intValue
            return number > 0 && number <= 100 ? number : nil
        }
        return Accessory(model: model, name: name,
                         left: level("batteryPercentLeft"), right: level("batteryPercentRight"),
                         caseLevel: level("batteryPercentCase"), single: level("batteryPercentSingle"))
    }
}
