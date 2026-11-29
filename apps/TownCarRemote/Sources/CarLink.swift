import Foundation
import CoreBluetooth
import SwiftUI

/// One JSON reply from the ESP32. Every field except cmd/ok is optional.
struct Reply: Decodable {
    var cmd: String
    var ok: Bool
    var msg: String?
    // info
    var v: String?
    var setup: Bool?
    var power: Bool?
    var backup: Bool?
    var ota: Bool?
    var owner: Bool?
    // wireless update
    var ready: Bool?
    var ssid: String?
    var pass: String?
    var url: String?
    var field: String?
    // activity log item
    var t: Double?
    var a: String?
    var p: String?
    // phone item
    var id: String?
    var n: String?
    var c: Bool?
    var me: Bool?
    var own: Bool?
    // lists
    var count: Int?
    // health
    var up: Double?
    var reset: String?
    var heap: Int?
    var minheap: Int?
    var mhz: Int?
    var rssi: Int?
    var bonds: Int?
    var conns: Int?
    var wifi: String?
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
    /// Test mode: the full remote with pretend replies. Nothing is sent to the car.
    @Published private(set) var testMode = false
    /// Bluetooth signal strength (dBm) for the distance meter.
    @Published private(set) var rssi: Int?

    /// Connected, or in test mode.
    var isReady: Bool { testMode || state == .ready }

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var commandChr: CBCharacteristic?
    private var replyChr: CBCharacteristic?
    private var waiting: [String: CheckedContinuation<Reply, Error>] = [:]
    private var lastKey: String?
    private var paused = false
    private var rssiTimer: Timer?
    private var logItems: [Reply] = []
    private var phoneItems: [Reply] = []

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)   // callbacks on the main thread
    }

    // MARK: - Sending

    @MainActor
    func send(_ command: String, timeout: Double = 8) async throws -> Reply {
        if testMode { return await fakeReply(command) }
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

    /// Activity log, newest first. Needs firmware 3.1+.
    @MainActor
    func fetchLog() async throws -> [Reply] {
        logItems = []
        let r = try await send("log", timeout: 12)
        guard r.ok else { throw LinkError.failed(Self.olderFirmwareMessage(r.msg)) }
        return logItems
    }

    /// Paired phones (owner only). Needs firmware 3.1+.
    @MainActor
    func fetchPhones() async throws -> [Reply] {
        phoneItems = []
        let r = try await send("phones", timeout: 12)
        guard r.ok else { throw LinkError.failed(Self.olderFirmwareMessage(r.msg)) }
        return phoneItems
    }

    static func olderFirmwareMessage(_ msg: String?) -> String {
        if msg == "Unknown command" { return "Update the ESP32 firmware to use this." }
        return msg ?? "That didn't work."
    }

    func retry() {
        problem = nil
        paused = false
        startSearching()
    }

    func refreshInfo() {
        Task { @MainActor in _ = try? await self.send("info") }
    }

    // MARK: - Test mode

    func startTest() {
        testMode = true
        rssi = -58
        var i = Reply(cmd: "info", ok: true)
        i.v = Firmware.bundledVersion
        i.setup = false
        i.power = false
        i.backup = false
        i.owner = true
        info = i
    }

    func stopTest() {
        testMode = false
        info = nil
        rssi = nil
        if state == .ready { refreshInfo() }
    }

    @MainActor
    private func fakeReply(_ command: String) async -> Reply {
        try? await Task.sleep(nanoseconds: 350_000_000)
        let parts = command.split(separator: ":", maxSplits: 2).map(String.init)
        let name = parts.first ?? ""
        var r = Reply(cmd: name, ok: true)
        switch name {
        case "lock": r.msg = "Locked (test)"
        case "unlock": r.msg = "Driver door unlocked (test)"
        case "unlockall": r.msg = "All doors unlocked (test)"
        case "trunk": r.msg = "Trunk pressed (test)"
        case "info": r = info ?? r
        case "power": r.msg = parts.count > 1 && parts[1] == "1" ? "Power saving on (test)" : "Power saving off (test)"
        case "backup": r.msg = parts.count > 1 && parts[1] == "1" ? "Backup web page on (test)" : "Backup web page off (test)"
        case "log":
            let now = Date().timeIntervalSince1970
            logItems = [("unlock", 120.0, "This iPhone"), ("lock", 3_600.0, "This iPhone"),
                        ("trunk", 86_400.0, "iPhone 2"), ("unlockall", 90_000.0, "This iPhone")].map { item in
                var x = Reply(cmd: "logitem", ok: true)
                x.a = item.0
                x.t = now - item.1
                x.p = item.2
                return x
            }
            r.count = logItems.count
        case "phones":
            var me = Reply(cmd: "phone", ok: true)
            me.id = "aaaaaaaaaaaa"; me.n = "My iPhone"; me.c = true; me.me = true; me.own = true
            var other = Reply(cmd: "phone", ok: true)
            other.id = "bbbbbbbbbbbb"; other.n = "iPhone 2"; other.c = false; other.me = false; other.own = false
            phoneItems = [me, other]
            r.count = 2
        case "rename":
            r.msg = "Renamed (test)"
        case "health":
            r.v = Firmware.bundledVersion; r.up = 3_725; r.reset = "Powered on"; r.heap = 158_000
            r.minheap = 141_000; r.mhz = 160; r.power = false; r.rssi = -58; r.bonds = 2; r.conns = 1; r.wifi = "Off"
        default:
            r.ok = false
            r.msg = "Not available in test mode"
        }
        return r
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
        rssiTimer?.invalidate()
        rssiTimer = nil
        if !testMode {
            info = nil   // ask again after reconnecting (setup may have finished)
            rssi = nil
        }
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
        startRSSI()
        let now = Int(Date().timeIntervalSince1970)
        Task { @MainActor in
            _ = try? await self.send("time:\(now)")   // sets the ESP32 clock for the activity log
            _ = try? await self.send("info")
        }
    }

    private func startRSSI() {
        rssiTimer?.invalidate()
        peripheral?.readRSSI()
        rssiTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self = self, self.state == .ready else { return }
            self.peripheral?.readRSSI()
        }
    }

    func peripheral(_ p: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard error == nil, !testMode else { return }
        let v = RSSI.intValue
        if v < 0 && v > -127 { rssi = v }
    }

    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        guard let error = error, let key = lastKey, let w = waiting.removeValue(forKey: key) else { return }
        w.resume(throwing: isPairingError(error) ? LinkError.pairing : LinkError.failed(error.localizedDescription))
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard c.uuid == Self.replyID, let data = c.value,
              let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return }
        if reply.cmd == "logitem" { logItems.append(reply); return }
        if reply.cmd == "phone" { phoneItems.append(reply); return }
        if reply.cmd == "info" && !testMode {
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

/// The ESP32 firmware that ships inside the app, for "Firmware update available".
enum Firmware {
    static let bundledVersion = "3.1"

    static var bundledURL: URL? {
        Bundle.main.url(forResource: "TownCar-\(bundledVersion)", withExtension: "bin")
    }

    /// True if `version` (like "3.0") is older than the bundled one.
    static func isOlder(_ version: String?) -> Bool {
        guard let version = version, bundledURL != nil else { return false }
        let a = version.split(separator: ".").map { Int($0) ?? 0 }
        let b = bundledVersion.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x < y }
        }
        return false
    }
}
