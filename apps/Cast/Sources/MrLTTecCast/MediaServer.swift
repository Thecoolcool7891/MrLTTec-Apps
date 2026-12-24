import Foundation
import Network

/// The tiny web server on the phone that the TV pulls the video from. Serves only the file being cast.
final class MediaServer {
    static let shared = MediaServer()

    private let q = DispatchQueue(label: "mrl.cast.server", qos: .userInitiated)
    private var listener: NWListener?
    private var port: UInt16 = 0
    private var file: (name: String, url: URL, type: String)?
    private var asked = 0
    private var lastLogged = ""

    /// Starts sharing `url` and returns the link the TV at `tvIp` should open.
    func publish(_ url: URL, type: String, tvIp: String) async throws -> String {
        guard let me = Self.myAddress(for: tvIp) else { throw AppError("This iPhone isn't on Wi-Fi, so the TV can't reach it.") }
        try await ensureRunning()
        let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension.lowercased()
        let name = "clip-\(UUID().uuidString.prefix(8).lowercased()).\(ext)"
        let p: UInt16 = q.sync {
            file = (name, url, type)
            asked = 0
            lastLogged = ""
            return port
        }
        return "http://\(me):\(p)/\(name)"
    }

    func stopSharing() { q.sync { file = nil } }

    /// How many times the TV has asked for the current file.
    var requests: Int { q.sync { asked } }

    static func myAddress(for ip: String) -> String? {
        let net = ip.split(separator: ".").prefix(3).joined(separator: ".") + "."
        let mine = LowNet.localAddrs()
        return mine.first { $0.hasPrefix(net) } ?? mine.first
    }

    /// iOS closes the server when the app is in the background for long; this brings it back on the same port.
    func ensureRunning() async throws {
        let p = q.sync { listener == nil ? 0 : port }
        if p != 0, (try? await Http.call("http://127.0.0.1:\(p)/", method: "HEAD", timeout: 2)) != nil { return }
        q.sync { listener?.cancel(); listener = nil }
        var tries: [UInt16] = [8896, 8897, 8898, 18896]
        if p != 0 { tries.removeAll { $0 == p }; tries.insert(p, at: 0) }
        for t in tries where await open(t) {
            CastLog.add("Sharing from this iPhone on port \(t)")
            return
        }
        throw AppError("Couldn't start sharing from this iPhone. Close the app and try again.")
    }

    private func open(_ p: UInt16) async -> Bool {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        guard let np = NWEndpoint.Port(rawValue: p), let l = try? NWListener(using: params, on: np) else { return false }
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            var answered = false          // only touched on q
            l.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
            l.stateUpdateHandler = { [weak self] s in
                switch s {
                case .ready:
                    self?.listener = l
                    self?.port = p
                    if !answered { answered = true; c.resume(returning: true) }
                case .failed, .cancelled:
                    if self?.listener === l { self?.listener = nil }
                    if !answered { answered = true; c.resume(returning: false) }
                default: break
                }
            }
            l.start(queue: q)
            q.asyncAfter(deadline: .now() + 3) { if !answered { l.cancel() } }
        }
    }

    // MARK: One request

    private func accept(_ c: NWConnection) {
        c.stateUpdateHandler = { s in if case .failed = s { c.cancel() } }
        c.start(queue: q)
        readHead(c, Data())
    }

    private func readHead(_ c: NWConnection, _ buf: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, done, err in
            guard let self else { c.cancel(); return }
            var b = buf
            if let data { b.append(data) }
            if let r = b.range(of: Data("\r\n\r\n".utf8)) {
                self.answer(c, String(decoding: b[..<r.lowerBound], as: UTF8.self))
            } else if done || err != nil || b.count > 32768 {
                c.cancel()
            } else {
                self.readHead(c, b)
            }
        }
    }

    private func answer(_ c: NWConnection, _ head: String) {
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ")
        let path = parts.count >= 2 ? String(parts[1]) : ""
        guard let f = file, path == "/" + f.name || path.hasSuffix("/" + f.name), let h = try? FileHandle(forReadingFrom: f.url), let end = try? h.seekToEnd() else {
            c.send(content: Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), completion: .contentProcessed { _ in c.cancel() })
            return
        }
        let range = lines.first { $0.lowercased().hasPrefix("range:") }.map { String($0.dropFirst(6)) }
        let method = String(parts[0])
        let r = FileAnswer.reply(method: method, rangeHeader: range, size: Int64(end), type: f.type)
        asked += 1
        let note = "TV asked for the video: \(method)\(range.map { " " + $0.trimmingCharacters(in: .whitespaces) } ?? "")"
        if note != lastLogged && asked <= 30 { CastLog.add(note); lastLogged = note }
        c.send(content: Data(r.head.utf8), completion: .contentProcessed { [weak self] e in
            guard e == nil, r.length > 0, (try? h.seek(toOffset: UInt64(r.start))) != nil, let self else { try? h.close(); Self.finish(c); return }
            self.pump(c, h, left: r.length)
        })
    }

    private func pump(_ c: NWConnection, _ h: FileHandle, left: Int64) {
        guard left > 0, let chunk = try? h.read(upToCount: Int(min(left, 512 * 1024))), !chunk.isEmpty else {
            try? h.close()
            Self.finish(c)
            return
        }
        c.send(content: chunk, completion: .contentProcessed { [weak self] e in
            guard e == nil, let self else { try? h.close(); c.cancel(); return }
            self.pump(c, h, left: left - Int64(chunk.count))
        })
    }

    private static func finish(_ c: NWConnection) {
        c.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
    }
}
