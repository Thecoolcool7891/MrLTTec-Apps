import SwiftUI

/// The TV's own browser, driven through its debug port (9222). Only Hisense / Sharp TVs with VIDAA have this.
/// The port only does something visible after YouTube has been opened over DIAL.
@MainActor
final class TVBrowser: ObservableObject {
    @Published var working: String?
    @Published var ready = false             // a page the TV is really showing is under control
    @Published var page = ""                 // its title
    let runner = Runner()

    private let tv: TV
    private var link: DebugLink?
    private var size = CGSize(width: 1280, height: 720)
    private var pointer = CGPoint(x: 640, y: 360)
    private var openTask: Task<Void, Never>?

    // Finger movement that still has to be sent; the next batch goes once the TV has answered the last one.
    private var move = CGSize.zero
    private var scroll = CGSize.zero
    private var pumping = false

    init(tv: TV) { self.tv = tv }

    static func supported(_ tv: TV) -> Bool { tv.avt.contains("mingus") }     // VIDAA's own control address

    // MARK: Opening

    /// Picks up a website that is still on the TV from before.
    func resume() async {
        guard link == nil, working == nil, let l = await visiblePage() else { return }
        guard link == nil, working == nil else { l.close(); return }
        use(l)
        await refresh()
    }

    func open(_ typed: String) {
        guard let url = WebText.address(typed) else {
            Haptic.error()
            runner.show("That doesn't look like a website. Try something like example.com.", error: true)
            return
        }
        Haptic.tap()
        openTask?.cancel()
        working = "Opening the TV's browser…"
        openTask = Task {
            do {
                try await show(url)
                try Task.checkCancellation()
                working = nil
                Haptic.success()
            } catch {
                if Task.isCancelled || error is CancellationError { return }
                working = nil
                Haptic.error()
                runner.show(error.localizedDescription, error: true)
            }
        }
    }

    private func show(_ url: String) async throws {
        CastLog.add("Opening a website on the TV")
        if let l = await visiblePage() { use(l) } else {
            drop()
            try? await Dlna.transport(tv, "Stop")
            let apps = await Self.appsUrl(tv)
            try await launch(apps)
            var found: DebugLink?
            for second in 1...26 {
                try await Task.sleep(for: .seconds(1))
                found = await visiblePage()
                if found != nil { break }
                if second == 12 {
                    // A hidden page left over from last time can be in the way: close YouTube and open it once more.
                    CastLog.add("The TV's browser is still hidden, trying once more")
                    _ = try? await Http.call(apps + "/YouTube/run", method: "DELETE", timeout: 4)
                    try await Task.sleep(for: .seconds(2))
                    try await launch(apps)
                }
            }
            guard let found else { throw AppError("YouTube didn't come up on the TV, so its browser can't be used. Open YouTube with the TV's remote, then try again.") }
            use(found)
        }
        working = "Opening the website…"
        let wantsYouTube = url.contains("youtube.com/tv")
        for attempt in 1...3 {
            try Task.checkCancellation()
            guard let l = link else { throw AppError("Lost the connection to the TV's browser. Try again.") }
            try await l.send("Page.navigate", ["url": url])
            try await Task.sleep(for: .seconds(attempt == 1 ? 3 : 4))
            guard let now = await where_(l) else { continue }
            // YouTube can still be starting and jump back to its own page.
            if now.href.contains("youtube.com/tv") && !wantsYouTube { CastLog.add("YouTube took the screen back, trying again"); continue }
            if now.failed { throw AppError("The TV's browser couldn't open that website. It's from 2016, so a lot of newer sites won't load on it.") }
            await refresh()
            CastLog.add("The website is on the TV")
            return
        }
        throw AppError("The TV kept going back to YouTube. Wait until YouTube has finished loading, then try again.")
    }

    private func launch(_ apps: String) async throws {
        CastLog.add("Opening YouTube on the TV: \(apps)/YouTube")
        let r = try await Http.call(apps + "/YouTube", method: "POST", body: "", headers: ["Content-Type": "text/plain; charset=utf-8"], timeout: 10)
        CastLog.add("TV answered \(r.status)")
        guard (200..<300).contains(r.status) else { throw AppError("The TV wouldn't open YouTube (HTTP \(r.status)), and its browser needs that first.") }
    }

    /// The TV's address for opening apps, like http://<tv>:56789/apps
    private static func appsUrl(_ tv: TV) async -> String {
        let ask = Ssdp.search("urn:dial-multiscreen-org:service:dial:1")
        let answers = (try? await blocking { LowNet.udpSweep([tv.ip], port: 1900, payloads: [ask], waitMs: 2000, repeats: 2) }) ?? []
        for loc in Set(answers.compactMap({ Ssdp.location(String(decoding: $0.1, as: UTF8.self)) })) {
            guard let r = try? await Http.call(loc, timeout: 3), let u = r.header("Application-URL"), URL(string: u)?.host == tv.ip else { continue }
            return u.hasSuffix("/") ? String(u.dropLast()) : u
        }
        return "http://\(tv.ip):56789/apps"
    }

    /// The page that is really on the screen. After YouTube closes, the TV keeps an invisible 0 x 0 one, which is no use.
    private func visiblePage() async -> DebugLink? {
        guard let r = try? await Http.call("http://\(tv.ip):9222/json/list", timeout: 2), r.status == 200 else { return nil }
        if let l = link, l.alive, let s = await Self.window(l), s.width > 0 { return l }
        for socket in WebText.sockets(r.text, ip: tv.ip) {
            guard let l = DebugLink(socket) else { continue }
            if let s = await Self.window(l), s.width > 0, s.height > 0 { return l }
            l.close()
        }
        return nil
    }

    private static func window(_ l: DebugLink) async -> CGSize? {
        guard let s = try? await l.eval("innerWidth+','+innerHeight") as? String else { return nil }
        let p = s.split(separator: ",").compactMap { Double($0) }
        return p.count == 2 ? CGSize(width: p[0], height: p[1]) : nil
    }

    private func where_(_ l: DebugLink) async -> (href: String, title: String, failed: Bool)? {
        guard let s = try? await l.eval(WebText.whereJs) as? String,
              let d = (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] else { return nil }
        return (d["href"] as? String ?? "", d["title"] as? String ?? "", d["failed"] as? Bool ?? false)
    }

    private func use(_ l: DebugLink) {
        if link !== l { link?.close() }
        link = l
        ready = true
    }

    private func drop() {
        link?.close()
        link = nil
        ready = false
        page = ""
    }

    /// Reads the title and size again and makes sure the pointer shows.
    private func refresh() async {
        guard let l = link else { return }
        if let s = await Self.window(l), s.width > 0 {
            if s != size { size = s; pointer = CGPoint(x: s.width / 2, y: s.height / 2) }
        }
        if let w = await where_(l) { page = w.title.isEmpty ? (URL(string: w.href)?.host ?? "Website") : w.title }
        _ = try? await l.eval(WebText.pointerJs(x: Int(pointer.x), y: Int(pointer.y)))
    }

    // MARK: Trackpad

    func moved(_ d: CGSize, padWidth: CGFloat) {
        let speed = min(2.2, 1 + hypot(d.width, d.height) / 14)       // quick swipes go further
        let k = size.width / max(padWidth, 1) * 0.8 * speed
        move.width += d.width * k
        move.height += d.height * k
        pump()
    }

    func scrolled(_ d: CGSize) {
        scroll.width -= d.width * 2.5
        scroll.height -= d.height * 2.5
        pump()
    }

    private func pump() {
        guard !pumping, link != nil else { return }
        pumping = true
        Task {
            defer { pumping = false }
            while let l = link, move != .zero || abs(scroll.width) >= 1 || abs(scroll.height) >= 1 {
                do {
                    if move != .zero {
                        pointer.x = min(max(pointer.x + move.width, 0), size.width - 1)
                        pointer.y = min(max(pointer.y + move.height, 0), size.height - 1)
                        move = .zero
                        let x = Int(pointer.x), y = Int(pointer.y)
                        try await l.eval(WebText.pointerJs(x: x, y: y))
                        try await l.send("Input.dispatchMouseEvent", ["type": "mouseMoved", "x": x, "y": y])
                    }
                    if abs(scroll.width) >= 1 || abs(scroll.height) >= 1 {
                        let dx = Int(scroll.width), dy = Int(scroll.height)
                        scroll = .zero
                        try await l.eval(WebText.scrollJs(x: Int(pointer.x), y: Int(pointer.y), dx: dx, dy: dy))
                    }
                } catch { lost(l); return }
            }
        }
    }

    func click() {
        Haptic.tap()
        command { l, x, y in
            try await l.eval(WebText.sameTabJs(x: x, y: y))
            for t in ["mousePressed", "mouseReleased"] {
                try await l.send("Input.dispatchMouseEvent", ["type": t, "x": x, "y": y, "button": "left", "clickCount": 1])
            }
            try await Task.sleep(for: .seconds(2))      // a link may have opened something new
        }
    }

    // MARK: Keys

    private var keys: [[String: Any]] = []       // waiting to be sent, strictly in order
    private var sendingKeys = false

    func type(_ text: String) { queue(WebText.typed(text)) }
    func delete() { queue(WebText.press(WebText.delete) + WebText.release(WebText.delete)) }
    func release(_ k: WebText.Key) { queue(WebText.release(k)) }

    func press(_ k: WebText.Key, again: Bool = false) {
        if again && !keys.isEmpty { return }      // the TV is behind: don't pile up repeats
        queue(WebText.press(k, again: again))
    }

    private func queue(_ e: [[String: Any]]) {
        guard link != nil else { return }
        keys += e
        guard !sendingKeys else { return }
        sendingKeys = true
        Task {
            defer { sendingKeys = false; keys = [] }
            while let l = link, !keys.isEmpty {
                let k = keys.removeFirst()
                do { try await l.send("Input.dispatchKeyEvent", k) } catch { lost(l); return }
            }
        }
    }

    func back() {
        command { l, _, _ in
            try await l.eval("history.back()")
            try await Task.sleep(for: .seconds(2))
        }
    }

    private func command(_ op: @escaping (DebugLink, Int, Int) async throws -> Void) {
        guard let l = link else { return }
        let x = Int(pointer.x), y = Int(pointer.y)
        Task {
            do { try await op(l, x, y); if link === l { await refresh() } } catch { lost(l) }
        }
    }

    private func lost(_ l: DebugLink) {
        guard link === l else { return }        // closed on purpose, or already replaced
        drop()
        Haptic.error()
        runner.show("Lost the connection to the TV's browser. Open the website again.", error: true)
    }

    // MARK: Closing

    /// Takes the website off the TV.
    func closeSite() {
        openTask?.cancel()
        Haptic.tap()
        working = "Closing it on the TV…"
        let l = link
        openTask = Task {
            _ = try? await l?.send("Page.navigate", ["url": "about:blank"])
            drop()
            let apps = await Self.appsUrl(tv)
            let r = try? await Http.call(apps + "/YouTube/run", method: "DELETE", timeout: 5)
            if Task.isCancelled { return }
            working = nil
            if let r, (200..<300).contains(r.status) { CastLog.add("Closed the website on the TV") }
            else { runner.show("The TV didn't close it. Press Exit or Home on the TV's remote.", error: true) }
        }
    }

    /// Leaves the website up but lets go of the TV's browser.
    func leave() {
        openTask?.cancel()
        working = nil
        drop()
    }
}

/// One WebSocket to a page in the TV's browser. Every command waits for the TV's answer.
@MainActor
final class DebugLink {
    private let ws: URLSessionWebSocketTask
    private var nextId = 0
    private var waiting: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private(set) var alive = true

    init?(_ address: String) {
        guard let u = URL(string: address) else { return nil }
        ws = URLSession.shared.webSocketTask(with: u)
        ws.resume()
        Task { await listen() }
    }

    private func listen() async {
        while alive {
            guard let m = try? await ws.receive() else { break }
            guard case .string(let s) = m, let d = (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any],
                  let id = d["id"] as? Int, let c = waiting.removeValue(forKey: id) else { continue }
            if let e = d["error"] as? [String: Any] { c.resume(throwing: AppError("The TV's browser said no (\(e["message"] as? String ?? "error")).")) }
            else { c.resume(returning: d["result"] as? [String: Any] ?? [:]) }
        }
        close()
    }

    @discardableResult
    func send(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        guard alive else { throw AppError("Lost the connection to the TV's browser.") }
        nextId += 1
        let id = nextId
        let d = try JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params])
        return try await withCheckedThrowingContinuation { c in
            waiting[id] = c
            Task {
                do { try await ws.send(.string(String(decoding: d, as: UTF8.self))) }
                catch { waiting.removeValue(forKey: id)?.resume(throwing: error) }
            }
            Task {
                try? await Task.sleep(for: .seconds(6))
                waiting.removeValue(forKey: id)?.resume(throwing: AppError("The TV's browser didn't answer."))
            }
        }
    }

    @discardableResult
    func eval(_ js: String) async throws -> Any? {
        let r = try await send("Runtime.evaluate", ["expression": js, "returnByValue": true])
        return (r["result"] as? [String: Any])?["value"]
    }

    func close() {
        guard alive else { return }
        alive = false
        ws.cancel(with: .normalClosure, reason: nil)
        let all = waiting
        waiting = [:]
        for c in all.values { c.resume(throwing: AppError("Lost the connection to the TV's browser.")) }
    }
}
