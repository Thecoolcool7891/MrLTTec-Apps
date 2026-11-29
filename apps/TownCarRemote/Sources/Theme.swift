import SwiftUI
import UIKit

// Leather and gold, same colors as the ESP32 web page.
enum Ink {
    static let bg          = Color(hex: 0xF0E4C0)
    static let text        = Color(hex: 0x2E1F0A)
    static let muted       = Color(hex: 0x8A6A2C)
    static let leather     = Color(hex: 0x4A2F10)
    static let leatherDown = Color(hex: 0x5D3C16)
    static let leatherEdge = Color(hex: 0x7A5A2A)
    static let cream       = Color(hex: 0xF3E3BD)
    static let gold        = Color(hex: 0xC9A24E)
    static let brown       = Color(hex: 0x5C3A10)
    static let rowBg       = Color(hex: 0xFAF3DE)
    static let rowDown     = Color(hex: 0xF1E5C3)
    static let rowEdge     = Color(hex: 0xE3D3A4)
    static let card        = Color(hex: 0xFAF3DE)
    static let cardRow     = Color(hex: 0xF7EED3)
    static let stage       = Color(hex: 0xE6D6A8)
    static let seg         = Color(hex: 0xE9DAB0)
    static let good        = Color(hex: 0x4E6A3A)
    static let bad         = Color(hex: 0x9C3B1D)
    static let rule        = Color(hex: 0xD8C48E)
    static let chevron     = Color(hex: 0xB39A62)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

// Bodoni 72 ships with iOS.
enum Bodoni {
    static func regular(_ size: CGFloat) -> Font { .custom("BodoniSvtyTwoITCTT-Book", size: size) }
    static func italic(_ size: CGFloat) -> Font { .custom("BodoniSvtyTwoITCTT-BookIta", size: size) }
}

enum Haptic {
    static func tap() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func pop() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func fail() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}

extension Bundle {
    /// "V3.0" from a version like "3.0.12".
    var versionTag: String {
        let v = infoDictionary?["CFBundleShortVersionString"] as? String ?? "3.0"
        let parts = v.split(separator: ".")
        if parts.count >= 2 { return "V\(parts[0]).\(parts[1])" }
        return "V" + v
    }
}

/// A row in the Settings sheet: title, small note, and a control on the right.
struct SettingRow<Trailing: View>: View {
    var title: String
    var note: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Bodoni.regular(18)).foregroundStyle(Ink.text)
                Text(note).font(.system(size: 13)).foregroundStyle(Ink.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            trailing()
        }
        .padding(14)
        .background(Ink.cardRow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Small brown pill button, like "Reset trunk".
struct PillButton: View {
    var title: String
    var destructive = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Bodoni.regular(15))
                .foregroundStyle(Color(hex: 0xF3E6C4))
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(destructive ? Ink.bad : Ink.brown, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Big full-width brown button.
struct BigButton: View {
    var title: String
    var enabled = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Bodoni.regular(18))
                .foregroundStyle(Color(hex: 0xF3E6C4))
                .frame(maxWidth: .infinity)
                .padding(14)
                .background(enabled ? Ink.brown : Ink.brown.opacity(0.4),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// Text field styled for the cream cards.
struct FieldBox<Content: View>: View {
    var label: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(size: 13)).foregroundStyle(Ink.muted)
            content()
                .font(.system(size: 17))
                .padding(12)
                .background(Color.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Ink.rowEdge))
        }
    }
}

enum PasswordMaker {
    static func make(_ count: Int = 16) -> String {
        let chars = Array("abcdefghjkmnpqrstuvwxyzABCDEFGHJKMNPQRSTUVWXYZ23456789")
        var out = ""
        for _ in 0..<count { out.append(chars.randomElement() ?? "x") }
        return out
    }
}

func onlyDigits(_ s: String, max: Int = 6) -> String {
    String(s.filter { $0.isNumber }.prefix(max))
}
