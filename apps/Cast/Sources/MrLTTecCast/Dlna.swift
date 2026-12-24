import Foundation

struct TransportError: LocalizedError {
    let code: Int
    let message: String
    var errorDescription: String? { message }
}

struct PlayState: Equatable {
    var transport = ""      // PLAYING, PAUSED_PLAYBACK, STOPPED, TRANSITIONING, NO_MEDIA_PRESENT
    var position = 0
    var duration = 0
    var volume: Int?
    var muted: Bool?
    var playing: Bool { transport == "PLAYING" || transport == "TRANSITIONING" }
    var active: Bool { playing || transport == "PAUSED_PLAYBACK" }
}

/// Talks to the TV: AVTransport for playback, RenderingControl for volume.
enum Dlna {
    @discardableResult
    static func soap(_ url: String, _ service: String, _ action: String, _ args: [(String, String)] = []) async throws -> String {
        guard !url.isEmpty else { throw AppError("This TV doesn't offer that control.") }
        let r = try await Http.call(url, method: "POST", body: DlnaText.envelope(service, action, args),
                                    headers: ["Content-Type": "text/xml; charset=\"utf-8\"", "SOAPACTION": "\"\(service)#\(action)\""], timeout: 8)
        guard (200..<300).contains(r.status) else {
            let code = Int(xmlTag(r.text, "errorCode") ?? "") ?? 0
            let why = xmlTag(r.text, "errorDescription") ?? "HTTP \(r.status)"
            throw TransportError(code: code, message: "The TV said no to \(action) (\(why)\(code > 0 ? ", error \(code)" : "")).")
        }
        return r.text
    }

    static func setUri(_ tv: TV, url: String, type: String, title: String, features: String = DlnaText.features) async throws {
        try await soap(tv.avt, DlnaText.avt, "SetAVTransportURI",
                       [("CurrentURI", url), ("CurrentURIMetaData", DlnaText.didl(url: url, type: type, title: title, features: features))])
    }

    static func transport(_ tv: TV, _ action: String) async throws {
        if action == "Play" { try await soap(tv.avt, DlnaText.avt, "Play", [("Speed", "1")]) }
        else { try await soap(tv.avt, DlnaText.avt, action) }
    }

    /// Play, trying again while the TV is still loading.
    static func start(_ tv: TV) async throws {
        for attempt in 1...4 {
            try Task.checkCancellation()
            do {
                try await transport(tv, "Play")
                CastLog.add("Play accepted")
                return
            } catch let e as TransportError where e.code == 701 && attempt < 4 {
                CastLog.add("TV isn't ready to play yet, trying again")     // 701 = still loading
                try await Task.sleep(for: .seconds(1))
            }
        }
    }

    static func seek(_ tv: TV, _ sec: Int) async throws {
        try await soap(tv.avt, DlnaText.avt, "Seek", [("Unit", "REL_TIME"), ("Target", Clock.hms(sec))])
    }

    static func setVolume(_ tv: TV, _ v: Int) async throws {
        try await soap(tv.rc, DlnaText.rc, "SetVolume", [("Channel", "Master"), ("DesiredVolume", "\(max(0, min(100, v)))")])
    }

    static func setMute(_ tv: TV, _ on: Bool) async throws {
        try await soap(tv.rc, DlnaText.rc, "SetMute", [("Channel", "Master"), ("DesiredMute", on ? "1" : "0")])
    }

    static func transportState(_ tv: TV) async throws -> String {
        let x = try await soap(tv.avt, DlnaText.avt, "GetTransportInfo")
        return xmlTag(x, "CurrentTransportState") ?? ""
    }

    /// nil when the TV can't be reached at all.
    static func state(_ tv: TV) async -> PlayState? {
        guard let t = try? await transportState(tv) else { return nil }
        var s = PlayState()
        s.transport = t
        if let x = try? await soap(tv.avt, DlnaText.avt, "GetPositionInfo") {
            s.position = Clock.seconds(xmlTag(x, "RelTime") ?? "")
            s.duration = Clock.seconds(xmlTag(x, "TrackDuration") ?? "")
        }
        if !tv.rc.isEmpty {
            if let x = try? await soap(tv.rc, DlnaText.rc, "GetVolume", [("Channel", "Master")]) { s.volume = Int(xmlTag(x, "CurrentVolume") ?? "") }
            if let x = try? await soap(tv.rc, DlnaText.rc, "GetMute", [("Channel", "Master")]), let m = xmlTag(x, "CurrentMute") {
                s.muted = m == "1" || m.lowercased() == "true"
            }
        }
        return s
    }
}

/// Finds TVs. iOS blocks multicast for apps without Apple's special permission, so besides the normal
/// search this asks every address on the Wi-Fi directly and checks the ports older TVs are known to use.
enum Finder {
    /// Where some TVs keep their description, for when they ignore the search.
    static let knownPlaces: [(port: UInt16, path: String)] = [
        (38400, "/MediaServer/rendererdevicedesc.xml"),   // Hisense / Sharp (VIDAA)
        (9197, "/dmr"),                                   // Samsung
        (52323, "/dmr.xml"),                              // Sony
    ]

    static func find(remembered: [String]) async -> [TV] {
        let ips = LowNet.subnetIps()
        guard !ips.isEmpty else { CastLog.add("Not on Wi-Fi, so there's nothing to search."); return [] }
        CastLog.add("M-SEARCH sent to 239.255.255.250 and \(ips.count) addresses")

        async let answers = (try? await blocking {
            LowNet.udpSweep(["239.255.255.250"] + ips, port: 1900, payloads: Ssdp.targets.map(Ssdp.search), waitMs: 4000, repeats: 3)
        }) ?? []
        async let sweep = (try? await blocking {
            LowNet.tcpSweep(ips.flatMap { ip in knownPlaces.map { (ip, $0.port) } }, timeoutMs: 2500)
        }) ?? LowNet.SweepResult()

        var places = Set(remembered)
        for (from, d) in await answers {
            guard let loc = Ssdp.location(String(decoding: d, as: UTF8.self)), places.insert(loc).inserted else { continue }
            CastLog.add("Reply from \(from): \(loc)")
        }
        let open = await sweep.open
        for ip in ips {
            for k in knownPlaces where open.contains("\(ip):\(k.port)") { places.insert("http://\(ip):\(k.port)\(k.path)") }
        }
        let found = await describe(places)
        CastLog.add(found.isEmpty ? "No TVs found" : "Found \(found.count) TV\(found.count == 1 ? "" : "s")")
        return found
    }

    /// For "Add by IP address".
    static func at(_ ip: String) async throws -> TV {
        guard isPrivateIp(ip) else { throw AppError("That isn't an address on a home network. It should look like 192.168.1.50.") }
        CastLog.add("Asking \(ip) directly")
        let answers = (try? await blocking { LowNet.udpSweep([ip], port: 1900, payloads: Ssdp.targets.map(Ssdp.search), waitMs: 3000, repeats: 2) }) ?? []
        var places = Set(answers.compactMap { Ssdp.location(String(decoding: $0.1, as: UTF8.self)) })
        for k in knownPlaces { places.insert("http://\(ip):\(k.port)\(k.path)") }
        guard let tv = await describe(places).first(where: { $0.ip == ip }) else {
            throw AppError("No TV that can play videos answered at \(ip). Check that it's on and on this Wi-Fi.")
        }
        return tv
    }

    private static func describe(_ places: Set<String>) async -> [TV] {
        var byIp: [String: TV] = [:]
        await withTaskGroup(of: TV?.self) { g in
            for loc in places {
                g.addTask {
                    guard let r = try? await Http.call(loc, timeout: 3), r.status == 200 else { return nil }
                    return Ssdp.parse(r.text, location: loc)
                }
            }
            for await t in g {
                guard let t, byIp[t.ip] == nil else { continue }
                byIp[t.ip] = t
                CastLog.add("\(t.name) at \(t.ip): play control \(t.avt), volume \(t.rc.isEmpty ? "none" : t.rc)")
            }
        }
        return byIp.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
