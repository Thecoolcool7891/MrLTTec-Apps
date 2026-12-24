import SwiftUI

/// A PC running MrLTTec Cast PC, for TVs that aren't on the Wi-Fi. The PC reaches those over Miracast.
struct PC: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var ip: String
    var key = ""
}

/// Talks to one PC.
enum PCLink {
    struct NotPaired: Error {}

    static func ask(_ pc: PC, _ path: String, query: [(String, String)] = [], body: [String: Any]? = nil, timeout: Double = 8) async throws -> Data {
        guard let u = PCText.url(pc.ip, path, query) else { throw AppError("That isn't an address on your own network.") }
        var r = URLRequest(url: u, timeoutInterval: timeout)
        r.setValue(pc.key, forHTTPHeaderField: "X-Cast-Key")
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        do { let (d, resp) = try await URLSession.shared.data(for: r); return try check(d, resp) }
        catch let e as URLError where e.code != .cancelled { throw AppError("The PC isn't answering. Is it awake, with MrLTTec Cast PC open?") }
    }

    static func check(_ d: Data, _ resp: URLResponse) throws -> Data {
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw NotPaired() }
        guard code == 200 else { throw AppError((try? JSONDecoder().decode(PCText.Problem.self, from: d))?.error ?? "The PC answered with an error (\(code)).") }
        return d
    }

    /// Who is at this address? Asked without the key, so the key only ever goes to the PC it belongs to.
    static func hello(_ ip: String) async -> PC? {
        guard let d = try? await ask(PC(id: "", name: "", ip: ip), "/hello", timeout: 3), let h = PCText.hello(d) else { return nil }
        return PC(id: h.id, name: h.name, ip: ip)
    }

    static func find() async -> [PC] {
        let ips = LowNet.subnetIps()
        let open = (try? await blocking { LowNet.tcpSweep(ips.map { ($0, PCText.port) }, timeoutMs: 900).open }) ?? []
        return await withTaskGroup(of: PC?.self) { g in
            for o in open { g.addTask { await hello(String(o.prefix { $0 != ":" })) } }
            var out: [PC] = []
            for await p in g { if let p, !out.contains(where: { $0.id == p.id }) { out.append(p) } }
            return out.sorted { $0.name < $1.name }
        }
    }

    private final class Watch: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let progress: @Sendable (Double) -> Void
        init(_ p: @escaping @Sendable (Double) -> Void) { progress = p }
        func urlSession(_ s: URLSession, task: URLSessionTask, didSendBodyData n: Int64, totalBytesSent sent: Int64, totalBytesExpectedToSend all: Int64) {
            if all > 0 { progress(Double(sent) / Double(all)) }
        }
    }

    static func send(_ file: URL, title: String, to pc: PC, progress: @escaping @Sendable (Double) -> Void) async throws {
        let ext = file.pathExtension.lowercased() == "mov" ? "mov" : "mp4"
        guard let u = PCText.url(pc.ip, "/video", [("ext", ext), ("title", title)]) else { throw AppError("That isn't an address on your own network.") }
        var r = URLRequest(url: u, timeoutInterval: 60)      // 60 s without any progress, not in total
        r.httpMethod = "POST"
        r.setValue(pc.key, forHTTPHeaderField: "X-Cast-Key")
        r.setValue("video/mp4", forHTTPHeaderField: "Content-Type")
        do { let (d, resp) = try await URLSession.shared.upload(for: r, fromFile: file, delegate: Watch(progress)); _ = try check(d, resp) }
        catch let e as URLError where e.code != .cancelled { throw AppError("The video didn't make it to the PC (\(e.localizedDescription))") }
    }
}

@MainActor
final class PCModel: ObservableObject {
    @Published var pc: PC?                     // paired and answering
    @Published var found: [PC] = []
    @Published var searching = false
    @Published var searched = false
    @Published var targets: [PCText.Target] = []
    @Published var looking = false             // the PC is looking for TVs
    @Published var working: String?
    @Published var progress: Double?
    @Published var st = PCText.State()
    @Published var position = 0.0
    @Published var volume = 100.0
    @Published var muted = false
    @Published var dragging = false
    @Published var lost = false
    @Published private var original: URL?      // kept for "convert and resend"
    @Published private var converted = false
    let runner = Runner()
    private var task: Task<Void, Never>?
    private var sendId = 0
    private var hold = Date.distantPast
    private static let key = "pcs"

    private var saved: [PC] = (UserDefaults.standard.data(forKey: "pcs").flatMap { try? JSONDecoder().decode([PC].self, from: $0) }) ?? [] {
        didSet { if let d = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(d, forKey: Self.key) } }
    }

    var canConvert: Bool { original != nil && !converted && working == nil }

    // MARK: Finding and pairing

    func start() async {
        guard pc == nil, !searching else { return }
        await search()
    }

    func search() async {
        guard !searching else { return }
        searching = true
        defer { searching = false; searched = true }
        for s in saved {            // the PC from last time, at the same address
            if let h = await PCLink.hello(s.ip), h.id == s.id { use(PC(id: s.id, name: h.name, ip: h.ip, key: s.key)); return }
        }
        found = await PCLink.find()
        CastLog.add("PCs found: \(found.isEmpty ? "none" : found.map(\.name).joined(separator: ", "))")
        for f in found { if let s = saved.first(where: { $0.id == f.id }) { use(PC(id: f.id, name: f.name, ip: f.ip, key: s.key)); return } }
    }

    func add(ip: String) async -> PC? {
        guard let p = await PCLink.hello(ip) else { runner.show("No PC with MrLTTec Cast PC answered at that address.", error: true); return nil }
        if let s = saved.first(where: { $0.id == p.id }) { use(PC(id: p.id, name: p.name, ip: p.ip, key: s.key)); return nil }
        if !found.contains(where: { $0.id == p.id }) { found.append(p) }
        return p
    }

    private func use(_ p: PC) {
        saved = [p] + saved.filter { $0.id != p.id }
        lost = false; targets = []; st = .init()
        withAnimation { pc = p }
        CastLog.add("Using the PC \(p.name)")
    }

    func pair(_ p: PC, code: String) async {
        guard let c = PCText.code(code) else { runner.show("The code is 6 digits. It's in the MrLTTec Cast PC window.", error: true); return }
        await runner.run("Paired with \(p.name)") {
            let d = try await PCLink.ask(p, "/pair", body: ["code": c])
            var n = p
            n.key = try JSONDecoder().decode(PCText.Key.self, from: d).key
            self.use(n)
            return ""
        }
    }

    func forget() {
        cancel()
        if let p = pc { saved.removeAll { $0.id == p.id } }
        withAnimation { pc = nil; found = []; searched = false }
    }

    /// The PC forgot this phone: a new code is needed.
    private func handle(_ e: Error) {
        if e is PCLink.NotPaired {
            forget()
            runner.show("The PC doesn't know this iPhone any more. Pair it again.", error: true)
        } else if !(e is CancellationError), (e as? URLError)?.code != .cancelled {
            Haptic.error()
            runner.show(e.localizedDescription, error: true)
        }
    }

    // MARK: Sending

    func send(title: String, convert: Bool = false, load: @escaping () async throws -> URL) {
        guard let pc else { return }
        task?.cancel()
        sendId += 1
        let id = sendId
        working = "Getting the video…"; progress = nil
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task {
            do {
                let src = try await load()
                try Task.checkCancellation()
                let report: @Sendable (Double) -> Void = { p in Task { @MainActor in if self.sendId == id && self.working != nil { self.progress = p } } }
                working = convert ? "Converting…" : "Getting it ready…"
                let file = try await VideoPrep.ready(src, convert: convert, progress: report)
                try Task.checkCancellation()
                working = "Sending to \(pc.name)…"; progress = 0
                try await PCLink.send(file, title: title, to: pc, progress: report)
                guard sendId == id else { return }
                if file != src { try? FileManager.default.removeItem(at: file) }
                if let o = original, o != src { try? FileManager.default.removeItem(at: o) }
                original = src; converted = convert
                CastLog.add("The PC has the video")
                withAnimation { working = nil; progress = nil }
                Haptic.success()
                await refresh()
                await look(again: targets.isEmpty)
            } catch {
                guard sendId == id else { return }
                withAnimation { working = nil; progress = nil }
                handle(error)
            }
            if sendId == id { UIApplication.shared.isIdleTimerDisabled = false }
        }
    }

    func cancel() {
        task?.cancel(); task = nil
        sendId += 1
        UIApplication.shared.isIdleTimerDisabled = false
        withAnimation { working = nil; progress = nil }
    }

    func convertAndResend() {
        guard let o = original, FileManager.default.fileExists(atPath: o.path) else { original = nil; runner.show("Pick the video again first.", error: true); return }
        send(title: st.title.isEmpty ? "Video from iPhone" : st.title, convert: true) { o }
    }

    // MARK: TVs

    func look(again: Bool) async {
        guard let pc else { return }
        do {
            let t = try JSONDecoder().decode(PCText.Targets.self, from: try await PCLink.ask(pc, "/targets", query: again ? [("again", "1")] : []))
            withAnimation { targets = t.targets; looking = t.looking }
        } catch { handle(error) }
    }

    func play(on t: PCText.Target) {
        hold = Date()
        st.phase = "connecting"; st.target = t.name; st.message = ""
        command("/play", ["target": t.id])
    }

    func openConnect() { command("/connect", [:], done: "The PC is showing its list of TVs. Click yours there.") }

    // MARK: Remote

    /// Asks the PC how it's going, and for its TVs while it is still looking.
    func poll() async {
        while !Task.isCancelled {
            await refresh()
            if pc != nil && (looking || st.phase == "ready" || st.phase == "error") { await quietLook() }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func quietLook() async {
        guard let pc, let d = try? await PCLink.ask(pc, "/targets"), let t = try? JSONDecoder().decode(PCText.Targets.self, from: d) else { return }
        if targets != t.targets { withAnimation { targets = t.targets } }
        looking = t.looking
    }

    func refresh() async {
        guard let pc else { return }
        do {
            let s = try JSONDecoder().decode(PCText.State.self, from: try await PCLink.ask(pc, "/state", timeout: 5))
            guard self.pc == pc else { return }
            lost = false
            guard Date().timeIntervalSince(hold) > 1.2 else { return }
            if s.phase == "error" && st.phase != "error" { Haptic.error(); CastLog.add("PC: \(s.message)") }
            if s.phase == "on" && st.phase != "on" { Haptic.success(); CastLog.add("Playing on \(s.target)") }
            st = s
            if !dragging {
                position = min(s.position, s.duration)
                if s.volume > 0 { volume = (s.volume * 100).rounded(); muted = false } else { muted = true }
            }
        } catch is PCLink.NotPaired { handle(PCLink.NotPaired()) }
        catch { if !Task.isCancelled { lost = true } }
    }

    private func command(_ path: String, _ body: [String: Any], done: String? = nil) {
        guard let pc else { return }
        Haptic.tap()
        Task {
            do { _ = try await PCLink.ask(pc, path, body: body); if let done { runner.show(done) } }
            catch { hold = .distantPast; handle(error) }
        }
    }

    private func control(_ action: String, _ value: Double = 0) { hold = Date(); command("/control", ["action": action, "value": value]) }

    func playPause() { let play = !st.playing; st.playing = play; st.ended = false; control(play ? "play" : "pause") }
    func seek(_ s: Double) { position = max(0, min(s, st.duration)); st.ended = false; control("seek", position) }
    func setVolume(_ v: Double) { volume = max(0, min(100, v)); muted = volume == 0; control("volume", volume / 100) }
    func toggleMute() { muted.toggle(); if !muted && volume == 0 { volume = 20 }; control("volume", muted ? 0 : volume / 100) }
    func stop() {
        guard let pc else { return }
        hold = Date(); st.playing = false; position = 0
        Task {
            do { for a in ["pause", "seek"] { _ = try await PCLink.ask(pc, "/control", body: ["action": a, "value": 0]) } } catch { handle(error) }
        }
    }
    func takeOff() {
        st = .init(); position = 0
        if let o = original { try? FileManager.default.removeItem(at: o); original = nil }
        control("off")
    }
}
