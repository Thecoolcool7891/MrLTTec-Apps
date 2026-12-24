import Foundation

// The parts that need no iPhone frameworks, so they can be tested on Linux (see Tests-linux/).

struct AppError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

/// A TV found on the Wi-Fi, with the control addresses read from its description.
struct TV: Codable, Identifiable, Hashable {
    var ip: String
    var name: String
    var maker = ""
    var model = ""
    var location: String
    var avt: String          // AVTransport control URL (play, pause, stop, seek)
    var rc = ""              // RenderingControl control URL (volume, mute)
    var id: String { ip }
}

func isPrivateIp(_ s: String) -> Bool {
    let p = s.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) ?? -1 }
    guard p.count == 4, p.allSatisfy({ (0...255).contains($0) }) else { return false }
    return p[0] == 10 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && (16...31).contains(p[1]))
}

// MARK: - XML

func xmlTag(_ xml: String, _ tag: String) -> String? {
    let esc = NSRegularExpression.escapedPattern(for: tag)
    guard let rx = try? NSRegularExpression(pattern: "<\(esc)(?:\\s[^>]*)?>([^<]*)</\(esc)>"),
          let m = rx.firstMatch(in: xml, range: NSRange(xml.startIndex..., in: xml)),
          let r = Range(m.range(at: 1), in: xml) else { return nil }
    let v = xmlUnescape(String(xml[r])).trimmingCharacters(in: .whitespacesAndNewlines)
    return v.isEmpty ? nil : v
}

func xmlUnescape(_ s: String) -> String {
    s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
        .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
        .replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&amp;", with: "&")
}

func xmlEscape(_ s: String) -> String {
    s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        .replacingOccurrences(of: "'", with: "&apos;")
}

// MARK: - Finding TVs

enum Ssdp {
    static let targets = ["urn:schemas-upnp-org:service:AVTransport:1", "urn:schemas-upnp-org:device:MediaRenderer:1"]

    static func search(_ st: String) -> Data {
        Data("M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 2\r\nST: \(st)\r\n\r\n".utf8)
    }

    /// The LOCATION header of a reply, only when it points at a private address.
    static func location(_ reply: String) -> String? {
        for line in reply.components(separatedBy: .newlines) {
            guard let c = line.firstIndex(of: ":"), line[..<c].trimmingCharacters(in: .whitespaces).lowercased() == "location" else { continue }
            let v = line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)
            guard let host = URL(string: v)?.host, isPrivateIp(host) else { return nil }
            return v
        }
        return nil
    }

    /// Reads a device description. nil when the device can't play media (no AVTransport).
    static func parse(_ xml: String, location: String) -> TV? {
        guard let loc = URL(string: location), let ip = loc.host else { return nil }
        var base = loc
        if let b = xmlTag(xml, "URLBase"), let u = URL(string: b), u.host != nil { base = u }
        var tv = TV(ip: ip, name: xmlTag(xml, "friendlyName") ?? "TV", maker: xmlTag(xml, "manufacturer") ?? "",
                    model: xmlTag(xml, "modelName") ?? "", location: location, avt: "")
        guard let rx = try? NSRegularExpression(pattern: "<service>(.*?)</service>", options: [.dotMatchesLineSeparators]) else { return nil }
        for m in rx.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)) {
            guard let r = Range(m.range(at: 1), in: xml) else { continue }
            let svc = String(xml[r])
            let type = xmlTag(svc, "serviceType") ?? ""
            guard let ctl = xmlTag(svc, "controlURL"), let u = URL(string: ctl, relativeTo: base)?.absoluteURL,
                  let host = u.host, isPrivateIp(host) else { continue }
            if type.contains(":AVTransport:") && tv.avt.isEmpty { tv.avt = u.absoluteString }
            if type.contains(":RenderingControl:") && tv.rc.isEmpty { tv.rc = u.absoluteString }
        }
        return tv.avt.isEmpty ? nil : tv
    }
}

// MARK: - DLNA text

enum DlnaText {
    static let avt = "urn:schemas-upnp-org:service:AVTransport:1"
    static let rc = "urn:schemas-upnp-org:service:RenderingControl:1"
    /// Old Hisense TVs show a black screen (while saying PLAYING) unless the file answers carry exactly this.
    static let features = "DLNA.ORG_OP=01;DLNA.ORG_CI=0;DLNA.ORG_FLAGS=01700000000000000000000000000000"

    static func didl(url: String, type: String, title: String) -> String {
        "<DIDL-Lite xmlns=\"urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:upnp=\"urn:schemas-upnp-org:metadata-1-0/upnp/\"><item id=\"1\" parentID=\"0\" restricted=\"1\"><dc:title>\(xmlEscape(title))</dc:title><upnp:class>object.item.videoItem.movie</upnp:class><res protocolInfo=\"http-get:*:\(type):\(features)\">\(xmlEscape(url))</res></item></DIDL-Lite>"
    }

    static func envelope(_ service: String, _ action: String, _ args: [(String, String)]) -> String {
        var inner = "<InstanceID>0</InstanceID>"
        for (k, v) in args { inner += "<\(k)>\(xmlEscape(v))</\(k)>" }
        return "<?xml version=\"1.0\" encoding=\"utf-8\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><u:\(action) xmlns:u=\"\(service)\">\(inner)</u:\(action)></s:Body></s:Envelope>"
    }
}

// MARK: - File server answers

enum FileAnswer {
    struct Reply: Equatable {
        var head: String
        var start: Int64 = 0
        var length: Int64 = 0      // bytes of body to send (0 for HEAD and errors)
    }

    /// Works out the bytes a "Range:" header asks for. nil = no usable range, send it all.
    static func range(_ header: String?, size: Int64) -> (start: Int64, end: Int64, ok: Bool)? {
        guard let h = header?.trimmingCharacters(in: .whitespaces).lowercased(), h.hasPrefix("bytes="), !h.contains(",") else { return nil }
        let p = h.dropFirst(6).split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard p.count == 2 else { return nil }
        if p[0].isEmpty {
            guard let n = Int64(p[1]) else { return nil }
            return n > 0 && size > 0 ? (max(0, size - n), size - 1, true) : (0, 0, false)
        }
        guard let a = Int64(p[0]) else { return nil }
        var b = size - 1
        if !p[1].isEmpty {
            guard let e = Int64(p[1]), e >= a else { return nil }
            b = min(e, size - 1)
        }
        return a < size ? (a, b, true) : (0, 0, false)
    }

    /// Headers (and which bytes follow) for one request. Every good answer, HEAD included, carries the DLNA headers.
    static func reply(method: String, rangeHeader: String?, size: Int64, type: String) -> Reply {
        guard method == "GET" || method == "HEAD" else {
            return Reply(head: "HTTP/1.1 405 Method Not Allowed\r\nAllow: GET, HEAD\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        }
        let r = range(rangeHeader, size: size)
        if let r, !r.ok {
            return Reply(head: "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(size)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        }
        let start = r?.start ?? 0
        let len = r.map { $0.end - $0.start + 1 } ?? size
        var h = r == nil ? "HTTP/1.1 200 OK\r\n" : "HTTP/1.1 206 Partial Content\r\n"
        h += "Content-Type: \(type)\r\nContent-Length: \(len)\r\nAccept-Ranges: bytes\r\n"
        h += "transferMode.dlna.org: Streaming\r\ncontentFeatures.dlna.org: \(DlnaText.features)\r\n"
        if let r { h += "Content-Range: bytes \(r.start)-\(r.end)/\(size)\r\n" }
        h += "Connection: close\r\n\r\n"
        return Reply(head: h, start: start, length: method == "HEAD" ? 0 : len)
    }
}

// MARK: - MP4 layout

enum Mp4 {
    /// true = the index (moov) comes before the video data, so a TV can start right away.
    /// false = it's at the end. nil = not an MP4/MOV file.
    static func indexIsFirst(_ url: URL) -> Bool? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard let size = try? h.seekToEnd() else { return nil }
        var pos: UInt64 = 0
        var sawFtyp = false
        for _ in 0..<200 {
            guard pos + 8 <= size, (try? h.seek(toOffset: pos)) != nil, let d = try? h.read(upToCount: 16), d.count >= 8 else { break }
            let b = [UInt8](d)
            var len = b[0..<4].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            let kind = String(decoding: b[4..<8], as: UTF8.self)
            if kind == "ftyp" { sawFtyp = true }
            if kind == "moov" { return true }
            if kind == "mdat" { return false }
            if len == 1 {
                guard b.count >= 16 else { break }
                len = b[8..<16].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            }
            guard len >= 8, len <= size - pos else { break }   // 0 = "to the end of the file"
            pos += len
        }
        return sawFtyp ? false : nil
    }
}

// MARK: - The TV's browser (Chrome debug port 9222)

enum DebugPort {
    enum Found: Equatable {
        case closed
        case busy              // a page is there, but something else is already controlling it
        case page(String)      // its WebSocket address
    }

    /// Picks the YouTube page (or our own mirror page, or whatever page is open) from /json/list.
    static func pick(_ json: String, ip: String) -> Found {
        guard let list = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [[String: Any]] else { return .closed }
        let pages = list.filter { ($0["type"] as? String ?? "page") == "page" }
        func has(_ s: String) -> [String: Any]? { pages.first { ($0["url"] as? String ?? "").contains(s) } }
        guard let p = has("youtube.com/tv") ?? has(":8899/") ?? pages.first else { return .closed }
        guard let ws = p["webSocketDebuggerUrl"] as? String, let c = URLComponents(string: ws), !c.path.isEmpty else { return .busy }
        return .page("ws://\(ip):9222\(c.path)")     // some TVs say "localhost" here
    }

    static func navigate(_ url: String) -> String {
        "{\"id\":1,\"method\":\"Page.navigate\",\"params\":{\"url\":\"\(url)\"}}"
    }

    static func isAnswer(_ s: String) -> Bool {
        ((try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any])?["id"] as? Int == 1
    }
}

// MARK: - Time

enum Clock {
    static func seconds(_ t: String) -> Int {
        let p = (t.split(separator: ".").first ?? "").split(separator: ":").compactMap { Int($0) }
        return p.count == 3 ? p[0] * 3600 + p[1] * 60 + p[2] : 0
    }
    static func hms(_ s: Int) -> String { String(format: "%02d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) }
    static func short(_ s: Int) -> String {
        s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}
