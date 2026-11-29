import SwiftUI
import UIKit

// The MrLTTec tan look — same palette as MrLTTec Control.
enum Tan {
    static let bg       = Color(hex: 0xEFE2D0)
    static let card     = Color(hex: 0xFBF5EC)
    static let line     = Color(hex: 0xDCC7AD)
    static let chip     = Color(hex: 0xE6D3BA)
    static let chipText = Color(hex: 0x5A3A24)
    static let iconFg   = Color(hex: 0x6B4429)
    static let text     = Color(hex: 0x3B2717)
    static let muted    = Color(hex: 0x8A6A50)
    static let faint    = Color(hex: 0xA08670)
    static let brown    = Color(hex: 0x8B5A35)
    static let dark     = Color(hex: 0x3B2717)
    static let row      = Color(hex: 0xE2D0B9)
    static let gold     = Color(hex: 0xC98A00)
    static let greenFg  = Color(hex: 0x1E5A2A)
    static let green    = Color(hex: 0x34C759)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

enum Haptic {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func pop() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

extension View {
    func tanCard(padding: CGFloat = 14) -> some View {
        self
            .padding(padding)
            .background(Tan.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Tan.line, lineWidth: 0.5))
    }
}
