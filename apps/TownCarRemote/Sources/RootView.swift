import SwiftUI
import UIKit

@main
struct TownCarRemoteApp: App {
    @StateObject private var link = CarLink()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(link)
                .preferredColorScheme(.light)
                .tint(Ink.brown)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var link: CarLink

    var body: some View {
        Group {
            if link.state == .ready, let info = link.info, info.setup == true {
                SetupView()
            } else if link.everReady || (link.state == .ready && link.info?.setup == false) {
                RemoteView()   // stays up while reconnecting, with a small banner
            } else {
                SearchingView()
            }
        }
        .animation(.easeInOut(duration: 0.3), value: link.state)
    }
}

struct SearchingView: View {
    @EnvironmentObject var link: CarLink
    @State private var pulse = false

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            ZStack {
                Circle().stroke(Ink.gold.opacity(0.35), lineWidth: 2)
                    .frame(width: 170, height: 170)
                    .scaleEffect(pulse ? 1.15 : 0.85)
                    .opacity(pulse ? 0 : 1)
                Circle().fill(Ink.leather).frame(width: 120, height: 120)
                    .overlay(Circle().stroke(Ink.gold, lineWidth: 2))
                Image(systemName: "car.side")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(Ink.gold)
            }
            .onAppear {
                withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { pulse = true }
            }

            Text(title)
                .font(Bodoni.regular(26))
                .foregroundStyle(Ink.text)
                .multilineTextAlignment(.center)
            Text(detail)
                .font(.system(size: 15))
                .foregroundStyle(Ink.muted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 30)

            if link.problem != nil {
                PillButton(title: "Try again") { link.retry() }
            }
            if link.state == .unauthorized {
                PillButton(title: "Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
            Spacer()
            Text("F&L's Town Car Remote · \(Bundle.main.versionTag)")
                .font(Bodoni.regular(13))
                .foregroundStyle(Ink.chevron)
                .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity)
        .background(Ink.bg.ignoresSafeArea())
    }

    private var title: String {
        if link.problem != nil { return "Couldn't pair" }
        switch link.state {
        case .bluetoothOff: return "Bluetooth is off"
        case .unauthorized: return "Bluetooth not allowed"
        case .unsupported: return "No Bluetooth"
        case .connecting, .ready: return "Connecting to Town Car…"
        default: return "Searching for Town Car…"
        }
    }

    private var detail: String {
        if let p = link.problem { return p }
        if link.pairHint {
            return "The Town Car is restarting with your new PIN. When your iPhone asks for a Bluetooth pairing code, type your 6-digit PIN."
        }
        switch link.state {
        case .bluetoothOff: return "Turn on Bluetooth in Control Center."
        case .unauthorized: return "Allow Bluetooth for F&L Remote in Settings."
        case .unsupported: return "This device can't use Bluetooth."
        case .connecting, .ready: return "Found it. If your iPhone asks for a pairing code, type your 6-digit PIN."
        default: return "Stay near the car. The ESP32 needs to be powered."
        }
    }
}
