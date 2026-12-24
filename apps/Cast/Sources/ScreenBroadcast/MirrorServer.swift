import Foundation
import Network

/// Serves the live screen:
///   /<token>/screen.ts  the endless video the TV plays
///   /status, /stop      for the app on this phone only
/// The token is random for every broadcast, so others on the Wi-Fi can't open the screen by guessing the address.
final class MirrorServer {
    static let port: UInt16 = 8899
    var onStop: (() -> Void)?

    private final class Viewer {
        let conn: NWConnection
        var started = false      // has had a keyframe to begin with
        var waiting = 0          // bytes the TV hasn't taken yet
        init(_ c: NWConnection) { conn = c }
    }

    private let q = DispatchQueue(label: "mrl.mirror", qos: .userInteractive)
    private let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()

    // Everything below is only touched on q.
    private var listener: NWListener?
    private var viewers: [ObjectIdentifier: Viewer] = [:]
    private var wantKey = false
    private var asked = 0            // times the TV asked for the video
    private var taken = 0            // bytes the TV has taken

    var hasViewer: Bool { q.sync { !viewers.isEmpty } }
    func takeKeyframeRequest() -> Bool { q.sync { defer { wantKey = false }; return wantKey } }

    func start() { q.async { self.listen(triesLeft: 10) } }

    /// A broadcast started right after another can find the port still closing, so it tries for a few seconds.
    private func listen(triesLeft: Int) {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.allowLocalEndpointReuse = true
        guard let l = try? NWListener(using: params, on: NWEndpoint.Port(rawValue: Self.port)!) else { return }
        listener = l
        l.newConnectionHandler = { [weak self] c in
            guard let self else { c.cancel(); return }
            c.start(queue: self.q)
            self.read(c, Data())
        }
        l.stateUpdateHandler = { [weak self] s in
            guard case .failed = s, let self, triesLeft > 0 else { return }
            l.cancel()
            self.q.asyncAfter(deadline: .now() + 0.5) { if self.listener === l { self.listen(triesLeft: triesLeft - 1) } }
        }
        l.start(queue: q)
    }

    func stop() {
        q.sync {
            listener?.cancel()
            listener = nil
            for v in viewers.values { v.conn.cancel() }
            viewers = [:]
        }
    }

    func send(_ d: Data, key: Bool) {
        q.async {
            for v in self.viewers.values {
                // Too far behind: skip ahead to the next keyframe instead of adding lag.
                if v.waiting > 1_500_000 { v.started = false }
                if !v.started {
                    if !key || v.waiting > 300_000 { self.wantKey = self.wantKey || v.waiting <= 300_000; continue }
                    v.started = true
                }
                v.waiting += d.count
                v.conn.send(content: d, completion: .contentProcessed { [weak self, weak v] e in
                    v?.waiting -= d.count
                    if e == nil { self?.taken += d.count } else { v?.conn.cancel() }
                })
            }
        }
    }

    // MARK: HTTP

    private func read(_ c: NWConnection, _ buf: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, done, err in
            guard let self else { c.cancel(); return }
            var b = buf
            if let data { b.append(data) }
            if let r = b.range(of: Data("\r\n\r\n".utf8)) {
                self.route(c, String(decoding: b[..<r.lowerBound], as: UTF8.self))
            } else if done || err != nil || b.count > 32768 {
                c.cancel()
            } else {
                self.read(c, b)
            }
        }
    }

    private func route(_ c: NWConnection, _ head: String) {
        let parts = head.prefix(2048).split(separator: " ", maxSplits: 2)
        let path = parts.count > 1 ? String(parts[1].split(separator: "?").first ?? "") : ""
        switch path {
        case "/status" where Self.isThisPhone(c):
            reply(c, "200 OK", "application/json", "{\"token\":\"\(token)\",\"asked\":\(asked),\"taken\":\(taken),\"viewers\":\(viewers.count)}")
        case "/stop" where Self.isThisPhone(c):
            reply(c, "200 OK", "text/plain", "ok")
            q.asyncAfter(deadline: .now() + 0.2) { self.onStop?() }
        case "/\(token)/screen.ts":
            stream(c, headOnly: parts[0] == "HEAD")
        default:
            reply(c, "404 Not Found", "text/plain", "")
        }
    }

    private func stream(_ c: NWConnection, headOnly: Bool) {
        asked += 1
        let h = "HTTP/1.1 200 OK\r\nContent-Type: video/mpeg\r\nAccept-Ranges: none\r\nCache-Control: no-cache\r\nConnection: close\r\n" +
            "transferMode.dlna.org: Streaming\r\ncontentFeatures.dlna.org: DLNA.ORG_OP=00;DLNA.ORG_CI=1;DLNA.ORG_FLAGS=8D100000000000000000000000000000\r\n\r\n"
        guard !headOnly else {
            c.send(content: Data(h.utf8), completion: .contentProcessed { _ in c.cancel() })
            return
        }
        let v = Viewer(c)
        let id = ObjectIdentifier(v)
        c.stateUpdateHandler = { [weak self] s in
            switch s {
            case .failed: c.cancel(); self?.viewers[id] = nil
            case .cancelled: self?.viewers[id] = nil
            default: break
            }
        }
        c.send(content: Data(h.utf8), completion: .contentProcessed { _ in })
        viewers[id] = v
        wantKey = true
        watchForClose(c)
    }

    /// Notices when the TV hangs up, even while nothing is being sent.
    private func watchForClose(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] _, _, done, err in
            if done || err != nil { c.cancel() } else { self?.watchForClose(c) }
        }
    }

    private func reply(_ c: NWConnection, _ status: String, _ type: String, _ body: String) {
        let h = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.utf8.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        c.send(content: Data((h + body).utf8), completion: .contentProcessed { _ in c.cancel() })
    }

    private static func isThisPhone(_ c: NWConnection) -> Bool {
        guard case .hostPort(let host, _) = c.endpoint else { return false }
        switch host {
        case .ipv4(let a): return a.isLoopback
        case .ipv6(let a): return a.isLoopback || a.asIPv4?.isLoopback == true
        default: return false
        }
    }
}
