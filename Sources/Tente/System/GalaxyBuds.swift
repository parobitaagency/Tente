import Foundation
import IOBluetooth

/// Talks to Samsung Galaxy Buds (Buds+ and later, incl. Buds2) over their
/// RFCOMM serial channel to read battery and noise-control state.
///
/// Frame layout (as documented by the open-source GalaxyBudsClient project):
///   0xFD | header (2 bytes, little-endian; low 10 bits = size) | id | payload | crc16 (2) | 0xDD
/// where size counts id + payload + crc.
/// Messages used here:
///   0x60 STATUS_UPDATED          payload: rev, batL, batR, coupled, main, placement, batCase, …
///   0x61 EXTENDED_STATUS_UPDATED payload: rev, earType, batL, batR, coupled, main, placement, batCase, …
///   0x77 NOISE_CONTROLS_UPDATE   payload: mode (0 off, 1 ANC, 2 ambient, 3 adaptive)
@MainActor
final class GalaxyBudsLink: NSObject, IOBluetoothRFCOMMChannelDelegate {
    static let serviceUUID: [UInt8] = [0x2e, 0x73, 0xa4, 0xad, 0x33, 0x2d, 0x41, 0xfc,
                                       0x90, 0xe2, 0x16, 0xbe, 0xf0, 0x65, 0x23, 0xf2]

    var onStatus: (@MainActor (Int?, Int?, Int?) -> Void)?
    var onNoiseControl: (@MainActor (Int) -> Void)?

    private let device: IOBluetoothDevice
    private var channel: IOBluetoothRFCOMMChannel?
    private var buffer: [UInt8] = []
    private var attempts = 0
    private var lastNoiseMode: Int?

    init(device: IOBluetoothDevice) {
        self.device = device
    }

    func open() {
        attempts += 1
        let uuid = IOBluetoothSDPUUID(bytes: Self.serviceUUID, length: Self.serviceUUID.count)
        guard let record = device.getServiceRecord(for: uuid) else {
            // Not cached yet: ask the buds, then try again.
            if attempts <= 3 {
                device.performSDPQuery(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in self?.open() }
            }
            return
        }
        var channelID: BluetoothRFCOMMChannelID = 0
        guard record.getRFCOMMChannelID(&channelID) == kIOReturnSuccess else { return }
        var opened: IOBluetoothRFCOMMChannel?
        let status = device.openRFCOMMChannelSync(&opened, withChannelID: channelID, delegate: self)
        if status == kIOReturnSuccess, let opened {
            channel = opened
        } else if attempts <= 3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.open() }
        }
    }

    func close() {
        channel?.setDelegate(nil)
        channel?.close()
        channel = nil
    }

    // MARK: IOBluetoothRFCOMMChannelDelegate

    nonisolated func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        guard let dataPointer, dataLength > 0 else { return }
        let bytes = Array(UnsafeRawBufferPointer(start: dataPointer, count: dataLength))
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.receive(bytes) }
        }
    }

    nonisolated func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.channel = nil }
        }
    }

    // MARK: Framing

    private func receive(_ bytes: [UInt8]) {
        buffer.append(contentsOf: bytes)
        while true {
            guard let start = buffer.firstIndex(of: 0xFD) else { buffer.removeAll(); return }
            if start > 0 { buffer.removeFirst(start) }
            guard buffer.count >= 3 else { return }
            let header = Int(buffer[1]) | (Int(buffer[2]) << 8)
            let size = header & 0x3FF
            let total = 1 + 2 + size + 1
            guard size >= 3 else { buffer.removeFirst(); continue }
            guard buffer.count >= total else { return }
            guard buffer[total - 1] == 0xDD else { buffer.removeFirst(); continue }
            let id = buffer[3]
            let payload = Array(buffer[4..<(3 + size - 2)])
            buffer.removeFirst(total)
            handle(id: id, payload: payload)
        }
    }

    private func handle(id: UInt8, payload: [UInt8]) {
        func level(_ index: Int) -> Int? {
            guard index < payload.count else { return nil }
            let value = Int(payload[index])
            return value > 0 && value <= 100 ? value : nil
        }
        switch id {
        case 0x60 where payload.count >= 7:
            onStatus?(level(1), level(2), level(6))
        case 0x61 where payload.count >= 8:
            onStatus?(level(2), level(3), level(7))
        case 0x77 where !payload.isEmpty:
            let mode = Int(payload[0])
            if mode != lastNoiseMode {
                // The first report is the current state, not a change.
                if lastNoiseMode != nil { onNoiseControl?(mode) }
                lastNoiseMode = mode
            }
        default:
            break
        }
    }
}
