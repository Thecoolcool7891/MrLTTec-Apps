import SwiftUI

// The brown / tan MrLTTec theme, trimmed for the watch.
extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

enum Tan {
    static let bg = Color(hex: 0xEFE2D0)
    static let card = Color(hex: 0xFBF5EC)
    static let line = Color(hex: 0xDCC7AD)
    static let text = Color(hex: 0x3B2717)
    static let muted = Color(hex: 0x8A6A50)
    static let faint = Color(hex: 0xA08670)
    static let brown = Color(hex: 0x8B5A35)
    static let gold = Color(hex: 0xC98A00)
}

struct RootView: View {
    var body: some View {
        TabView {
            HomeGrid()
            NowPlayingView()
        }
    }
}

// MARK: - Home grid

struct HomeGrid: View {
    @EnvironmentObject var m: WatchModel
    private let cols = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

    var body: some View {
        ZStack {
            Tan.bg.ignoresSafeArea()
            ScrollView {
                if m.connected == false {
                    ConnectHint()
                        .frame(maxWidth: .infinity, minHeight: 150)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Home")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(Tan.text)
                            .padding(.leading, 4)
                        LazyVGrid(columns: cols, spacing: 6) {
                            LightTile(key: "light1", fallback: "Light 1")
                            LightTile(key: "light2", fallback: "Light 2")
                            ToggleTile(symbol: m.status?.monitor?.on == true ? "powerplug.fill" : "powerplug",
                                       name: "Monitor",
                                       on: m.status?.monitor?.on == true,
                                       sub: m.status?.monitor?.on == true ? "On" : "Off") { m.togglePlug("monitor") }
                            ToggleTile(symbol: "sparkles",
                                       name: "LEDs",
                                       on: m.status?.leds?.on == true,
                                       sub: m.status?.leds?.on == true ? "On" : "Off") { m.togglePlug("leds") }
                            ToggleTile(symbol: "desktopcomputer",
                                       name: "Gaming PC",
                                       on: m.status?.pc?.on == true,
                                       sub: m.status?.pc?.on == true ? "On" : "Asleep") { m.togglePC() }
                            ToggleTile(symbol: "tv",
                                       name: "TV",
                                       on: m.status?.tv?.on == true,
                                       sub: m.status?.tv?.on == true ? "On" : "Off") { m.toggleTV() }
                        }
                    }
                    .padding(.horizontal, 4)
                }
            }
        }
    }
}

/// A square control tile: icon, name, state — gold when on, faint when off.
struct ToggleTile: View {
    let symbol: String
    let name: String
    let on: Bool
    let sub: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Image(systemName: symbol)
                    .font(.system(size: 18))
                    .foregroundStyle(on ? Tan.gold : Tan.faint)
                    .frame(height: 22)
                Text(name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Tan.text)
                    .lineLimit(1)
                Text(sub)
                    .font(.system(size: 11))
                    .foregroundStyle(Tan.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .padding(8)
            .background(Tan.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Tan.line, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }
}

struct LightTile: View {
    @EnvironmentObject var m: WatchModel
    let key: String
    let fallback: String

    var body: some View {
        let l = m.light(key)
        let on = l?.on == true
        var sub = "Off"
        if on { sub = "On · \(l?.brightness ?? 100)%" }
        return ToggleTile(symbol: on ? "lightbulb.fill" : "lightbulb",
                          name: l?.name ?? fallback,
                          on: on,
                          sub: sub) { m.toggleLight(key) }
    }
}

struct ConnectHint: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 26))
                .foregroundStyle(Tan.gold)
            Text("Can't reach the room")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Tan.text)
            Text("Join the home Wi-Fi")
                .font(.system(size: 12))
                .foregroundStyle(Tan.muted)
        }
        .padding()
    }
}

// MARK: - Now playing

struct NowPlayingView: View {
    @EnvironmentObject var m: WatchModel

    var body: some View {
        ZStack {
            Tan.bg.ignoresSafeArea()
            VStack(spacing: 10) {
                VStack(spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Tan.text)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(Tan.muted)
                        .lineLimit(1)
                }

                HStack(spacing: 16) {
                    Button { m.previous() } label: {
                        Image(systemName: "backward.fill").font(.system(size: 18)).foregroundStyle(Tan.brown)
                    }
                    .buttonStyle(.plain)

                    Button { m.playPause() } label: {
                        Image(systemName: m.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(.white)
                            .frame(width: 52, height: 52)
                            .background(Tan.brown, in: Circle())
                    }
                    .buttonStyle(.plain)

                    Button { m.next() } label: {
                        Image(systemName: "forward.fill").font(.system(size: 18)).foregroundStyle(Tan.brown)
                    }
                    .buttonStyle(.plain)
                }

                if let v = m.ms?.volume {
                    HStack(spacing: 8) {
                        Image(systemName: "speaker.fill").font(.system(size: 12)).foregroundStyle(Tan.muted)
                        Slider(value: Binding(get: { v }, set: { m.setVolume($0) }), in: 0...100)
                            .tint(Tan.brown)
                        Image(systemName: "speaker.wave.3.fill").font(.system(size: 12)).foregroundStyle(Tan.muted)
                    }
                    .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 6)
        }
    }

    private var title: String {
        if let t = m.ms?.title, !t.isEmpty { return t }
        return "Now playing"
    }

    private var subtitle: String {
        if let a = m.ms?.artist, !a.isEmpty { return a }
        return "MrLTTec Music"
    }
}
