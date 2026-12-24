import SwiftUI

@MainActor
final class CastModel: ObservableObject {
    // Finding
    @Published var tvs: [TV] = []
    @Published var scanning = false
    @Published var scanned = false
    @Published var onWifi = true
    @Published var connecting: String?        // ip
    @Published var connected: TV?

    // Casting
    @Published var working: String?           // what it's doing right now, nil = nothing
    @Published var progress: Double?
    @Published var title = ""                 // the video on the TV, "" = none
    @Published var canConvert = false         // the current video hasn't been converted yet

    // Live screen mirror
    @Published var live = false               // iOS is broadcasting the screen
    @Published var mirroring = false          // and the TV is showing it
    @Published var mirrorStep: String?
    private var mirrorTask: Task<Void, Never>?
    private var sawItOff = false

    // Remote
    @Published var st = PlayState()
    @Published var volume = 0.0
    @Published var position = 0.0
    @Published var dragging = false
    @Published var lost = false
    private var scanAgain = false
    private var hold = Date.distantPast       // ignore the TV's answers for a moment after a tap

    let runner = Runner()
    private var original: URL?
    private var castTask: Task<Void, Never>?
    private var castId = 0
    private static let key = "tvs"

    init() {
        VideoPrep.clean()
        if let d = UserDefaults.standard.data(forKey: Self.key), let l = try? JSONDecoder().decode([TV].self, from: d) { remembered = l }
    }

    // MARK: Finding

    private var remembered: [TV] = [] {
        didSet { if let d = try? JSONEncoder().encode(remembered) { UserDefaults.standard.set(d, forKey: Self.key) } }
    }

    private func remember(_ list: [TV]) {
        remembered = Array((list + remembered.filter { r in !list.contains { $0.ip == r.ip } }).prefix(12))
    }

    func scan() async {
        guard !scanning else { return }
        scanning = true
        onWifi = !LowNet.localAddrs().isEmpty
        let nets = Set(LowNet.localAddrs().map { $0.split(separator: ".").prefix(3).joined(separator: ".") })
        let r = await Finder.find(remembered: remembered.filter { nets.contains($0.ip.split(separator: ".").prefix(3).joined(separator: ".")) }.map(\.location))
        remember(r)
        withAnimation { tvs = r; scanned = true; scanning = false }
        if r.isEmpty && scanAgain { scanAgain = false; await scan(); return }
        if r.isEmpty { Haptic.error() } else { Haptic.success() }
    }

    /// Coming back to the app: try again if nothing was found (the first try fails while iOS asks for permission).
    func becameActive() async {
        if connected != nil && !title.isEmpty { try? await MediaServer.shared.ensureRunning() }
        else if scanning { scanAgain = true }        // the Local Network question was just answered
        else if scanned && tvs.isEmpty { await scan() }
    }

    func add(ip: String) async -> Bool {
        await runner.run { [weak self] in
            let tv = try await Finder.at(ip)
            self?.added(tv)
            return "Found \(tv.name)"
        } != nil
    }

    private func added(_ tv: TV) {
        remember([tv])
        withAnimation { tvs.removeAll { $0.ip == tv.ip }; tvs.insert(tv, at: 0) }
    }

    func connect(_ tv: TV) async {
        connecting = tv.ip
        defer { connecting = nil }
        CastLog.add("Connecting to \(tv.name) (\(tv.ip))")
        let ok = await runner.run {
            let s = try await Dlna.transportState(tv)
            CastLog.add("Connected. The TV says: \(s.isEmpty ? "ready" : s)")
            return ""
        } != nil
        guard ok else { return }
        st = PlayState(); title = ""; original = nil; canConvert = false; lost = false
        position = 0; volume = 0
        connected = tv
    }

    func disconnect() {
        cancelCast()
        if live || mirroring { stopMirror() }
        sawItOff = false
        MediaServer.shared.stopSharing()
        title = ""
        connected = nil
        UIApplication.shared.isIdleTimerDisabled = false
        CastLog.add("Disconnected")
    }

    // MARK: Casting

    /// `load` hands over a file inside VideoPrep.folder.
    func cast(title name: String, convert: Bool = false, load: @escaping () async throws -> URL) {
        guard let tv = connected else { return }
        castTask?.cancel()
        castId += 1
        let id = castId
        progress = nil
        working = "Getting the video…"
        UIApplication.shared.isIdleTimerDisabled = true
        let mirrorOn = live
        mirrorTask?.cancel()
        withAnimation { mirroring = false; mirrorStep = nil }
        castTask = Task {
            do {
                if mirrorOn { await Mirror.stopBroadcast() }     // the video takes over from the live screen
                let src = try await load()
                try Task.checkCancellation()
                working = convert ? "Converting for older TVs…" : "Getting it ready…"
                let file = try await VideoPrep.ready(src, convert: convert) { p in
                    Task { @MainActor in if self.castId == id && self.working != nil { self.progress = p } }
                }
                try Task.checkCancellation()
                working = "Sending to \(tv.name)…"
                progress = nil
                try await send(file, to: tv, title: name)
                guard castId == id else { return }
                original = src
                canConvert = !convert
                withAnimation { title = name; working = nil }
                Haptic.success()
                VideoPrep.clean(keeping: [src, file])
                await checkItArrived(tv, id)
            } catch {
                guard castId == id else { return }
                withAnimation { working = nil; progress = nil }
                if title.isEmpty { UIApplication.shared.isIdleTimerDisabled = false }
                if error is CancellationError || Task.isCancelled { CastLog.add("Cancelled"); return }
                Haptic.error()
                runner.show(error.localizedDescription, error: true)
            }
        }
    }

    func cancelCast() {
        castTask?.cancel()
        castTask = nil
        castId += 1
        withAnimation { working = nil; progress = nil }
    }

    /// For videos the TV can't show: make it 1080p H.264 and send it again.
    func convertAndResend() {
        guard let o = original else { return }
        cast(title: title, convert: true) { o }
    }

    private func send(_ file: URL, to tv: TV, title: String) async throws {
        let link = try await MediaServer.shared.publish(file, type: VideoPrep.mime(file), tvIp: tv.ip)
        CastLog.add("Sharing the video at \(link)")
        try? await Dlna.transport(tv, "Stop")        // some TVs refuse a new video while one is loaded
        try await Dlna.setUri(tv, url: link, type: VideoPrep.mime(file), title: title)
        CastLog.add("SetAVTransportURI accepted")
        try await Dlna.start(tv)
        hold = .distantPast
    }

    /// "PLAYING" alone proves nothing: these TVs say it on a black screen too.
    private func checkItArrived(_ tv: TV, _ id: Int) async {
        try? await Task.sleep(for: .seconds(8))
        guard castId == id, !Task.isCancelled, !title.isEmpty, MediaServer.shared.requests == 0 else { return }
        runner.show("The TV took the command but never asked this iPhone for the video. Check that both are on the same Wi-Fi (not a guest network) and that Local Network is on for this app in Settings.", error: true)
    }

    // MARK: Live screen mirror

    /// Watches for iOS starting or stopping the broadcast; the app isn't told about it any other way.
    func watchMirror() async {
        while !Task.isCancelled {
            let on = await Mirror.status() != nil
            if Task.isCancelled { return }
            if on != live {
                withAnimation { live = on }
                CastLog.add(on ? "Screen broadcast started" : "Screen broadcast ended")
                if on && sawItOff { startMirror() }
                if !on {
                    mirrorTask?.cancel()
                    // Stopped from the iPhone's own red button: take the frozen last picture off the TV too.
                    if mirroring, let tv = connected { Task { await Mirror.clearTV(tv) } }
                    withAnimation { mirroring = false; mirrorStep = nil }
                }
            }
            if !on { sawItOff = true }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    func startMirror() {
        guard let tv = connected, mirrorStep == nil else { return }
        mirrorStep = "Starting…"
        mirrorTask = Task {
            do {
                if !title.isEmpty || working != nil {
                    cancelCast()
                    try? await Dlna.transport(tv, "Stop")
                    MediaServer.shared.stopSharing()
                    withAnimation { title = "" }
                }
                guard let s = await Mirror.status() else { throw AppError("The screen broadcast stopped.") }
                try await Mirror.show(on: tv, token: s.token) { self.mirrorStep = $0 }
                try Task.checkCancellation()
                withAnimation { mirroring = true; mirrorStep = nil }
                Haptic.success()
            } catch {
                if Task.isCancelled || error is CancellationError { return }
                withAnimation { mirrorStep = nil }
                Haptic.error()
                runner.show(error.localizedDescription, error: true)
            }
        }
    }

    func stopMirror() {
        mirrorTask?.cancel()
        let wasOn = mirroring || mirrorStep != nil
        withAnimation { mirroring = false; mirrorStep = nil }
        let tv = connected
        Task {
            await Mirror.stopBroadcast()
            if wasOn, let tv { await Mirror.clearTV(tv) }
        }
    }

    // MARK: Remote

    func poll() async {
        while !Task.isCancelled {
            if let tv = connected {
                let s = await Dlna.state(tv)
                if Task.isCancelled { return }
                lost = s == nil
                if let s, Date().timeIntervalSince(hold) > 2.5 {
                    st = s
                    if !dragging { position = Double(min(s.position, max(s.duration, 0))) }
                    if let v = s.volume, !dragging { volume = Double(v) }
                    // Keep the screen on while something plays; a locked iPhone stops sharing.
                    UIApplication.shared.isIdleTimerDisabled = working != nil || (!title.isEmpty && s.playing)
                }
            }
            try? await Task.sleep(for: .seconds(1.5))
        }
    }

    private func command(_ op: @escaping (TV) async throws -> Void) {
        guard let tv = connected else { return }
        hold = Date()
        runner.fire { try await op(tv) }
    }

    func playPause() {
        let play = !st.playing
        st.transport = play ? "PLAYING" : "PAUSED_PLAYBACK"
        command { try await Dlna.transport($0, play ? "Play" : "Pause") }
    }

    func stop() {
        st.transport = "STOPPED"
        position = 0
        command { try await Dlna.transport($0, "Stop") }
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// Stops the video, unloads it from the TV and clears the remote, so the TV can go back to what it was showing.
    func takeOff() {
        guard let tv = connected else { return }
        cancelCast()
        let id = castId
        working = "Taking it off the TV…"
        castTask = Task {
            do {
                do { try await Dlna.transport(tv, "Stop") }
                catch let e as TransportError where e.code == 701 { CastLog.add("The TV had already stopped") }
                try Task.checkCancellation()
                // An empty address unloads the video. Some TVs refuse it, and Stop alone is enough for those.
                do { try await Dlna.setUri(tv, url: "", type: "video/mp4", title: "") }
                catch { CastLog.add("The TV wouldn't unload the video, only stop it") }
                guard castId == id else { return }
                MediaServer.shared.stopSharing()
                hold = Date()
                st.transport = "STOPPED"; st.position = 0; st.duration = 0
                position = 0
                original = nil; canConvert = false
                UIApplication.shared.isIdleTimerDisabled = false
                CastLog.add("Took the video off the TV")
                withAnimation { title = ""; working = nil }
                Haptic.success()
            } catch {
                guard castId == id else { return }
                withAnimation { working = nil }
                Haptic.error()
                runner.show(error.localizedDescription, error: true)
            }
        }
    }

    func seek(_ sec: Int) {
        let t = max(0, min(sec, st.duration))
        position = Double(t)
        command { try await Dlna.seek($0, t) }
    }

    func setVolume(_ v: Int) {
        let t = max(0, min(100, v))
        volume = Double(t)
        st.volume = t
        command { try await Dlna.setVolume($0, t) }
    }

    func toggleMute() {
        let on = !(st.muted ?? false)
        st.muted = on
        command { try await Dlna.setMute($0, on) }
    }
}
