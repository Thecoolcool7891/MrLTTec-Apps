import SwiftUI

@MainActor
final class WatchModel: ObservableObject {
    /// nil = still trying, false = can't reach the room, true = connected
    @Published var connected: Bool? = nil
    @Published var status: RoomStatus?
    @Published var ms: MusicState?
    private var busy = false

    func light(_ k: String) -> RoomStatus.Light? { status?.lights?[k] }

    // MARK: polling

    func run() async {
        while !Task.isCancelled {
            if connected == true {
                await refresh()
            } else if let s = await Net.find() {
                status = s
                connected = true
                await refresh()
            } else {
                connected = false
            }
            let secs: UInt64 = connected == true ? 5 : 3
            try? await Task.sleep(nanoseconds: secs * 1_000_000_000)
        }
    }

    func refresh() async {
        if busy { return }
        busy = true
        defer { busy = false }
        if let s = try? await Net.status() {
            status = s
            connected = true
        } else if let s = await Net.find() {
            status = s
            connected = true
        } else {
            connected = false
            return
        }
        ms = try? await Net.musicState()
    }

    // MARK: actions (optimistic, then re-check)

    func toggleLight(_ k: String) {
        let on = !(light(k)?.on ?? false)
        status?.lights?[k]?.on = on
        act { _ = try await Net.post("/lights/\(k)", ["on": on]) }
    }

    func togglePlug(_ which: String) {
        let on: Bool
        if which == "monitor" {
            on = !(status?.monitor?.on ?? false)
            status?.monitor?.on = on
        } else {
            on = !(status?.leds?.on ?? false)
            status?.leds?.on = on
        }
        act { _ = try await Net.post("/\(which)", ["on": on]) }
    }

    func togglePC() {
        let on = !(status?.pc?.on ?? false)
        status?.pc?.on = on
        act { _ = try await Net.post("/pc", ["on": on]) }
    }

    func toggleTV() {
        let on = !(status?.tv?.on ?? false)
        status?.tv?.on = on
        act { _ = try await Net.post("/tv/power", ["on": on]) }
    }

    // MARK: music

    var playing: Bool { ms?.playing ?? false }

    func playPause() {
        if ms != nil { ms?.playing = !(ms?.playing ?? false) }
        act {
            if (try? await Net.music("toggle")) == nil { try await Net.tvKey("playpause") }
        }
    }

    func next() {
        act { if (try? await Net.music("next")) == nil { try await Net.tvKey("ffwd") } }
    }

    func previous() {
        act { if (try? await Net.music("previous")) == nil { try await Net.tvKey("rewind") } }
    }

    func setVolume(_ v: Double) {
        ms?.volume = v
        act { _ = try await Net.music("volume", ["value": Int(v)]) }
    }

    private func act(_ work: @escaping () async throws -> Void) {
        Task {
            try? await work()
            try? await Task.sleep(nanoseconds: 500_000_000)
            await refresh()
        }
    }
}

@main
struct HomeControlWatchApp: App {
    @StateObject private var model = WatchModel()
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .task { await model.run() }
        }
    }
}
