import AudioToolbox
import Combine
import CoreAudio
import Foundation

/// Output devices, the default one, and its volume — all through CoreAudio
/// property listeners, so nothing is polled.
@MainActor
final class AudioOutput: ObservableObject {
    static let shared = AudioOutput()

    struct Device: Identifiable, Equatable {
        let id: AudioDeviceID
        let name: String
        let transport: UInt32

        var isBluetooth: Bool { transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE }
        var isBuiltIn: Bool { transport == kAudioDeviceTransportTypeBuiltIn }
        var isAirPlay: Bool { transport == kAudioDeviceTransportTypeAirPlay }

        var symbol: String {
            let lower = name.lowercased()
            if lower.contains("airpods max") { return "airpods.max" }
            if lower.contains("airpods pro") { return "airpods.pro" }
            if lower.contains("airpods") { return "airpods" }
            if lower.contains("buds") { return "earbuds" }
            if lower.contains("homepod") { return "homepod.fill" }
            if isAirPlay { return "airplay.audio" }
            if isBluetooth { return "headphones" }
            if lower.contains("display") || lower.contains("monitor") { return "display" }
            return "laptopcomputer"
        }
    }

    @Published private(set) var devices: [Device] = []
    @Published private(set) var current: Device?
    /// 0...1, and whether muted.
    @Published private(set) var volume: Float = 0
    @Published private(set) var muted = false
    /// Fires when the person (or macOS) switches output, not at launch.
    let outputChanged = PassthroughSubject<Device, Never>()
    /// Fires on a volume or mute change of the current device.
    let volumeChanged = PassthroughSubject<Void, Never>()

    private var watchedDevice: AudioDeviceID = 0
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        refreshDevices()
        current = devices.first { $0.id == Self.defaultOutputID() }
        watchVolume(of: Self.defaultOutputID())

        var defaultAddress = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultAddress, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.defaultDidChange() }
        }
        var devicesAddress = Self.address(kAudioHardwarePropertyDevices)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &devicesAddress, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.refreshDevices() }
        }
    }

    func select(_ device: Device) {
        var id = device.id
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                   UInt32(MemoryLayout<AudioDeviceID>.size), &id)
    }

    /// The next device in the list, for a one-click switch button.
    func selectNext() {
        guard devices.count > 1 else { return }
        let index = devices.firstIndex { $0.id == current?.id } ?? -1
        select(devices[(index + 1) % devices.count])
    }

    private func defaultDidChange() {
        let id = Self.defaultOutputID()
        refreshDevices()
        let device = devices.first { $0.id == id }
        current = device
        watchVolume(of: id)
        if let device { outputChanged.send(device) }
    }

    private func refreshDevices() {
        devices = Self.allDeviceIDs().filter(Self.isOutput).map {
            Device(id: $0, name: Self.name(of: $0), transport: Self.transport(of: $0))
        }
    }

    // MARK: Volume

    private func watchVolume(of id: AudioDeviceID) {
        guard id != watchedDevice else { return }
        watchedDevice = id
        readVolume()
        for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput,
                                                     mElement: kAudioObjectPropertyElementMain)
            AudioObjectAddPropertyListenerBlock(id, &address, .main) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    guard let self, self.watchedDevice == id else { return }
                    let before = (self.volume, self.muted)
                    self.readVolume()
                    if before != (self.volume, self.muted) { self.volumeChanged.send() }
                }
            }
        }
    }

    private func readVolume() {
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                                 mScope: kAudioDevicePropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        if AudioObjectGetPropertyData(watchedDevice, &address, 0, nil, &size, &value) == noErr {
            volume = value
        }
        var mute: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        address.mSelector = kAudioDevicePropertyMute
        if AudioObjectGetPropertyData(watchedDevice, &address, 0, nil, &size, &mute) == noErr {
            muted = mute != 0
        }
    }

    // MARK: CoreAudio helpers

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func defaultOutputID() -> AudioDeviceID {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return id
    }

    private static func allDeviceIDs() -> [AudioDeviceID] {
        var address = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids)
        return ids
    }

    private static func isOutput(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                                 mScope: kAudioDevicePropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size)
        return size > 0
    }

    private static func name(of id: AudioDeviceID) -> String {
        var address = address(kAudioObjectPropertyName)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr,
              let value = name?.takeRetainedValue() else { return "Output" }
        return value as String
    }

    private static func transport(of id: AudioDeviceID) -> UInt32 {
        var address = address(kAudioDevicePropertyTransportType)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value)
        return value
    }
}
