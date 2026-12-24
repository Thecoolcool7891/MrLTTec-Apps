import ReplayKit
import SwiftUI

/// iOS only lets its own button start a screen broadcast. This stretches that button, almost invisible, over our row.
struct BroadcastTapArea: UIViewRepresentable {
    final class Picker: RPSystemBroadcastPickerView {
        override func layoutSubviews() {
            super.layoutSubviews()
            for case let b as UIButton in subviews { b.frame = bounds }
        }
    }
    func makeUIView(context: Context) -> Picker {
        let v = Picker(frame: CGRect(x: 0, y: 0, width: 300, height: 44))
        v.preferredExtension = Mirror.extensionId
        v.showsMicrophoneButton = false
        return v
    }
    func updateUIView(_ v: Picker, context: Context) { v.setNeedsLayout() }
    func sizeThatFits(_ p: ProposedViewSize, uiView: Picker, context: Context) -> CGSize? { p.replacingUnspecifiedDimensions() }
}

/// Live screen mirror: opens YouTube on the TV to wake its browser's debug port, then sends that browser to our page.
enum Mirror {
    static let port = 8899

    /// Read from the installed app, because signing apps can rename it. nil = the signer left the mirror part out.
    static let extensionId: String? = {
        guard let dir = Bundle.main.builtInPlugInsURL,
              let list = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return nil }
        return list.first { $0.pathExtension == "appex" }.flatMap { Bundle(url: $0)?.bundleIdentifier }
    }()

    struct Status: Decodable {
        let token: String
        let served: Int
        let watching: Bool
    }

    /// nil = not broadcasting.
    static func status() async -> Status? {
        guard let r = try? await Http.call("http://127.0.0.1:\(port)/status", timeout: 1), r.status == 200 else { return nil }
        return try? JSONDecoder().decode(Status.self, from: Data(r.text.utf8))
    }

    static func stopBroadcast() async { _ = try? await Http.call("http://127.0.0.1:\(port)/stop", timeout: 2) }

    /// The TV's address for opening apps, like http://<tv>:56789/apps
    static func appsUrl(_ tv: TV) async -> String {
        let ask = Ssdp.search("urn:dial-multiscreen-org:service:dial:1")
        let answers = (try? await blocking { LowNet.udpSweep([tv.ip], port: 1900, payloads: [ask], waitMs: 2500, repeats: 2) }) ?? []
        for loc in Set(answers.compactMap({ Ssdp.location(String(decoding: $0.1, as: UTF8.self)) })) {
            guard let r = try? await Http.call(loc, timeout: 3), let u = r.header("Application-URL"), let h = URL(string: u)?.host, h == tv.ip else { continue }
            return u.hasSuffix("/") ? String(u.dropLast()) : u
        }
        return "http://\(tv.ip):56789/apps"       // where VIDAA TVs keep it
    }

    private static func debugSocket(_ tv: TV) async -> DebugPort.Found {
        guard let r = try? await Http.call("http://\(tv.ip):9222/json/list", timeout: 2), r.status == 200 else { return .closed }
        return DebugPort.pick(r.text, ip: tv.ip)
    }

    /// Puts the mirror page on the TV and waits until the TV is really asking for pictures.
    static func show(on tv: TV, token: String, step: @escaping @MainActor (String) -> Void) async throws {
        guard let me = MediaServer.myAddress(for: tv.ip) else { throw AppError("This iPhone isn't on Wi-Fi, so the TV can't reach it.") }
        var found = await debugSocket(tv)
        if case .page = found { CastLog.add("The TV's browser is already open") } else {
            await step("Opening the TV's browser…")
            let apps = await appsUrl(tv)
            CastLog.add("Opening YouTube on the TV to wake its browser: \(apps)/YouTube")
            let r = try await Http.call(apps + "/YouTube", method: "POST", body: "", headers: ["Content-Type": "text/plain; charset=utf-8"], timeout: 10)
            CastLog.add("TV answered \(r.status)")
            guard (200..<300).contains(r.status) else { throw AppError("The TV wouldn't open YouTube (HTTP \(r.status)), which the live mirror needs. Casting a video file still works.") }
            for _ in 0..<20 {
                try await Task.sleep(for: .seconds(1))
                found = await debugSocket(tv)
                if case .page = found { break }
            }
        }
        guard case .page(let socket) = found else {
            if case .busy = found { throw AppError("Something else is already controlling the TV's browser. Close YouTube on the TV and try again.") }
            throw AppError("This TV doesn't let its browser be used for live mirroring. Casting a video file still works.")
        }
        await step("Sending your screen…")
        let page = "http://\(me):\(port)/\(token)/tv"
        let before = await status()?.served ?? 0
        for attempt in 1...3 {
            // YouTube can still be loading and jump back to its own page, so check and try again.
            var where_ = socket
            if attempt > 1, case .page(let s) = await debugSocket(tv) { where_ = s }
            try await navigate(where_, to: page)
            CastLog.add("TV browser sent to the mirror page (try \(attempt))")
            for _ in 0..<6 {
                try await Task.sleep(for: .seconds(1))
                guard let s = await status() else { throw AppError("The screen broadcast stopped.") }
                if s.served > before + 1 { CastLog.add("The TV is showing your screen"); return }
            }
        }
        throw AppError("The TV opened its browser but never asked for your screen. Check that both are on the same Wi-Fi, not a guest network.")
    }

    private static func navigate(_ socket: String, to page: String) async throws {
        guard let u = URL(string: socket) else { throw AppError("The TV gave a bad browser address.") }
        let ws = URLSession.shared.webSocketTask(with: u)
        ws.resume()
        let limit = Task { try await Task.sleep(for: .seconds(8)); ws.cancel(with: .goingAway, reason: nil) }
        defer { limit.cancel(); ws.cancel(with: .normalClosure, reason: nil) }
        do {
            try await ws.send(.string(DebugPort.navigate(page)))
            while true {
                guard case .string(let s) = try await ws.receive() else { continue }
                if DebugPort.isAnswer(s) { return }
            }
        } catch {
            try Task.checkCancellation()
            throw AppError("Lost the connection to the TV's browser. Try again.")
        }
    }

    /// Closes the page on the TV.
    static func clearTV(_ tv: TV) async {
        let apps = await appsUrl(tv)
        _ = try? await Http.call(apps + "/YouTube/run", method: "DELETE", timeout: 4)
    }
}
