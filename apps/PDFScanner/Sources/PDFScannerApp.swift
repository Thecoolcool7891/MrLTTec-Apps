import SwiftUI

@main
struct PDFScannerApp: App {
    var body: some Scene {
        WindowGroup {
            HomeView()
                .preferredColorScheme(.light)
                .tint(Tan.brown)
        }
    }
}
