import SwiftUI

/// Every step of finding, connecting and casting, for the "Show log" screen.
final class CastLog: ObservableObject {
    static let shared = CastLog()

    struct Line: Identifiable {
        let id: Int
        let time: Date
        let text: String
    }

    @Published private(set) var lines: [Line] = []
    private var next = 0

    /// Safe to call from any thread; lines stay in order.
    static func add(_ text: String) {
        let now = Date()
        DispatchQueue.main.async {
            let l = shared
            l.lines.append(Line(id: l.next, time: now, text: text))
            l.next += 1
            if l.lines.count > 400 { l.lines.removeFirst(l.lines.count - 400) }
        }
    }

    private var cleared: [Line] = []
    var canBringBack: Bool { !cleared.isEmpty }

    func clear() {
        cleared = Array((cleared + lines).suffix(400))
        lines = []
    }

    /// Undoes Clear.
    func bringBack() {
        lines = cleared + lines
        cleared = []
    }

    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "h:mm:ss"
        return f
    }()

    var text: String { lines.map { "\(Self.clock.string(from: $0.time))  \($0.text)" }.joined(separator: "\n") }
}
