import SwiftUI

@main
struct PDFScannerApp: App {
    var body: some Scene {
        WindowGroup {
            HomeView()
                .preferredColorScheme(.dark)
                .tint(Theme.gold)
        }
    }
}

// MrLTTec brown / gold theme
enum Theme {
    static let brown  = Color(red: 0x2b/255.0, green: 0x1d/255.0, blue: 0x12/255.0)
    static let panel  = Color(red: 0x34/255.0, green: 0x23/255.0, blue: 0x16/255.0)
    static let card   = Color(red: 0x3a/255.0, green: 0x27/255.0, blue: 0x18/255.0)
    static let line   = Color(red: 0x5a/255.0, green: 0x3f/255.0, blue: 0x28/255.0)
    static let gold   = Color(red: 0xc9/255.0, green: 0x89/255.0, blue: 0x3f/255.0)
    static let gold2  = Color(red: 0xe0/255.0, green: 0xa8/255.0, blue: 0x5c/255.0)
    static let cream  = Color(red: 0xf3/255.0, green: 0xe9/255.0, blue: 0xdf/255.0)
    static let muted  = Color(red: 0xc9/255.0, green: 0xb8/255.0, blue: 0xa8/255.0)
}
