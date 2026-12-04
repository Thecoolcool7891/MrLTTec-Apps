import Foundation

// The Apple Watch talks to the MrLTTec server itself (not through the phone):
//   - port 8768: the room API (status, lights, monitor, LEDs, TV, PC, scenes)
//   - port 8765: the main app (MrLTTec Music control)
// It tries the home Wi-Fi address first, then Tailscale. No UIKit / shared iOS code here.

struct RoomStatus: Decodable {
    struct Light: Decodable { var name: String?; var online: Bool?; var on: Bool?; var brightness: Int? }
    struct Plug: Decodable { var name: String?; var online: Bool?; var on: Bool?; var brightness: Int? }
    struct PC: Decodable { var on: Bool? }
    var lights: [String: Light]?
    var monitor: Plug?
    var tv: Plug?
    var pc: PC?
    var leds: Plug?
}

struct MusicState: Decodable {
    var playing: Bool?
    var title: String?
    var artist: String?
    var art: String?
    var positionMs: Double?
    var durationMs: Double?
    var volume: Double?
}

enum Net {
    static let lan = "10.0.0.187"
    static let tail = "100.67.247.123"
    static var host = lan

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.waitsForConnectivity = false
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    static func req(_ port: Int, _ path: String, method: String = "GET", json: [String: Any]? = nil,
                    timeout: TimeInterval = 6, at: String? = nil) async throws -> Data {
        guard let u = URL(string: "http://\(at ?? host):\(port)\(path)") else { throw URLError(.badURL) }
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        r.httpMethod = method
        if let json = json {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: json)
        } else if method == "POST" {
            r.httpBody = Data()
        }
        let (d, resp) = try await session.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code < 200 || code >= 300 { throw URLError(.badServerResponse) }
        return d
    }

    static func status(at h: String, timeout: TimeInterval) async throws -> RoomStatus {
        let d = try await req(8768, "/status", timeout: timeout, at: h)
        return try JSONDecoder().decode(RoomStatus.self, from: d)
    }

    /// Try the home Wi-Fi first, then Tailscale; remember whichever answered.
    static func find() async -> RoomStatus? {
        if let s = try? await status(at: lan, timeout: 2.5) { host = lan; return s }
        if let s = try? await status(at: tail, timeout: 6) { host = tail; return s }
        return nil
    }

    static func status() async throws -> RoomStatus {
        let d = try await req(8768, "/status", timeout: 6)
        return try JSONDecoder().decode(RoomStatus.self, from: d)
    }

    @discardableResult
    static func post(_ path: String, _ body: [String: Any] = [:]) async throws -> Data {
        try await req(8768, path, method: "POST", json: body, timeout: 15)
    }

    // MARK: MrLTTec Music (through the main app on 8765)

    static func musicState() async throws -> MusicState {
        let d = try await req(8765, "/tvmusic/remote?v=state", timeout: 6)
        return try JSONDecoder().decode(MusicState.self, from: d)
    }

    @discardableResult
    static func music(_ v: String, _ body: [String: Any]? = nil) async throws -> Data {
        let get = v == "state"
        return try await req(8765, "/tvmusic/remote?v=\(v)", method: get ? "GET" : "POST",
                             json: get ? nil : (body ?? [:]), timeout: 6)
    }

    static func tvKey(_ k: String) async throws { _ = try await post("/tv/key", ["key": k]) }
}
