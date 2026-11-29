import Foundation
import CoreBluetooth
import SwiftUI

/// One JSON reply from the ESP32.
struct Reply: Decodable {
    var cmd: String
    var ok: Bool
    var msg: String?
    var v: String?
    var setup: Bool?
    var power: Bool?
    var backup: Bool?
    var ota: Bool?
    var ready: Bool?
    var ssid: String?
    var pass: String?
    var url: String?
    var field: String?
}

enum LinkError: LocalizedError {
    case notConnected, timeout, pairing, failed(String)

    var errorDescription: String? {
        switch self {
        case .notConnected: return "Not connected to the Town Car."
        case .timeout: return "No answer from the Town Car."
        case .pairing: return "Pairing didn't finish. Try again and type your 6-digit PIN."
        case .failed(let m): return m
        }
    }
}

/// Finds the ESP32 ("Town Car") over Bluetooth, keeps the connection, and sends commands.
final class CarLink: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    static let serviceID = CBUUID(string: "7A3F0001-5C1E-4B8A-9D2E-1F0B2C3D4E5F")
    static let commandID = CBUUID(string: "7A3F0002-5C1E-4B8A-9D2E-1F0B2C3D4E5F")
    static let replyID   = CBUUID(string: "7A3F0003-5C1E-4B8A-9D2E-1F0B2C3D4E5F")

    enum State: Equatable {
        case starting, bluetoothOff, unauthorized, unsupported, searching, connecting, ready
    }

    @Published private(set) var state: State = .starting
    @Published private(set) var info: Reply?
    /// Replies nobody was waiting for (for example "Update installed").
    @Published private(set) var lastEvent: Reply?
    /// Set when something needs the user (pairing failed, old pairing). Searching pauses until retry().
    @Published private(set) var problem: String?
    /// True once we've reached the remote screen this session (keeps it on screen while reconnecting).
    @Published private(set) var everReady = false
    /// Shown on the search screen right after setup.
    @Published var pairHint = false

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var commandChr: CBCharacteristic?
    private var replyChr: CBCharacteristic?
    private var waiting: [String: CheckedContinuation<Reply, Error>] = [:]
    private var lastKey: String?
    private var paused = false

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)   // callbacks on the main thread
    }

    // MARK: - Sending

    @MainActor
    func send(_ command: String, timeout: Double = 8) async throws -> Reply {
        guard state == .ready, let p = peripheral, let c = commandChr else { throw LinkError.notConnected }
        let key = String(command.split(separator: ":", maxSplits: 1).first ?? "")
        if let old = waiting.removeValue(forKey: key) { old.resume(throwing: LinkError.timeout) }
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Reply, Error>) in
            waiting[key] = cont
            lastKey = key
            p.writeValue(Data(command.utf8), for: c, type: .withResponse)
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                if let w = self?.waiting.removeValue(forKey: key) { w.resume(throwing: LinkError.timeout) }
            }
        }
    }

    func retry() {
        problem = nil
        paused = false
        startSearching()
    }

    func refreshInfo() {
        Task { @MainActor in _ = try? await self.send("info") }
    }

    // MARK: - Connection

    private func startSearching() {
        guard central.state == .poweredOn, !paused else { return }
        if let p = peripheral, p.state == .connected || p.state == .connecting { return }
        state = .searching
        if let known = central.retrieveConnectedPeripherals(withServices: [Self.serviceID]).first {
            connect(known)
            return
        }
        central.scanForPeripherals(withServices: [Self.serviceID], options: nil)
    }

    private func connect(_ p: CBPeripheral) {
        central.stopScan()
        peripheral = p
        p.delegate = self
        state = .connecting
        central.connect(p, options: nil)
    }

    private func dropConnection(reason: Error?) {
        let err = reason ?? LinkError.notConnected
        for (_, w) in waiting { w.resume(throwing: err) }
        waiting.removeAll()
        commandChr = nil
        replyChr = nil
        info = nil   // ask again after reconnecting (setup may have finished)
        if state == .ready || state == .connecting { state = .searching }
    }

    private func pause(with message: String) {
        problem = message
        paused = true
        if let p = peripheral { central.cancelPeripheralConnection(p) }
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn: startSearching()
        case .poweredOff: state = .bluetoothOff; dropConnection(reason: nil)
        case .unauthorized: state = .unauthorized
        case .unsupported: state = .unsupported
        default: state = .starting
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        connect(p)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        p.discoverServices([Self.serviceID])
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        handleLost(error)
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        handleLost(error)
    }

    private func handleLost(_ error: Error?) {
        dropConnection(reason: nil)
        if let e = error as? CBError, e.code == .peerRemovedPairingInformation {
            pause(with: "Your iPhone has an old pairing with the Town Car. Open Settings → Bluetooth → Town Car → Forget This Device, then tap Try again.")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.startSearching() }
    }

    // MARK: - GATT

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = p.services?.first(where: { $0.uuid == Self.serviceID }) else {
            central.cancelPeripheralConnection(p); return
        }
        p.discoverCharacteristics([Self.commandID, Self.replyID], for: s)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        for c in s.characteristics ?? [] {
            if c.uuid == Self.commandID { commandChr = c }
            if c.uuid == Self.replyID { replyChr = c }
        }
        guard let r = replyChr, commandChr != nil else { central.cancelPeripheralConnection(p); return }
        // After setup this needs encryption, so iOS shows the pairing popup here.
        p.setNotifyValue(true, for: r)
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        if let error = error {
            if isPairingError(error) {
                pause(with: "Pairing didn't finish. Tap Try again, and when your iPhone asks for a code, type your 6-digit PIN.")
            } else {
                central.cancelPeripheralConnection(p)
            }
            return
        }
        state = .ready
        problem = nil
        refreshInfo()
    }

    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        guard let error = error, let key = lastKey, let w = waiting.removeValue(forKey: key) else { return }
        w.resume(throwing: isPairingError(error) ? LinkError.pairing : LinkError.failed(error.localizedDescription))
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard c.uuid == Self.replyID, let data = c.value,
              let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return }
        if reply.cmd == "info" {
            info = reply
            if reply.setup == false { everReady = true; pairHint = false }
        }
        if let w = waiting.removeValue(forKey: reply.cmd) {
            w.resume(returning: reply)
        } else {
            lastEvent = reply
        }
    }

    private func isPairingError(_ error: Error) -> Bool {
        if let att = error as? CBATTError {
            return att.code == .insufficientAuthentication || att.code == .insufficientEncryption
        }
        return false
    }
}
