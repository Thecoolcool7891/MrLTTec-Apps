import SwiftUI

// MARK: - Running commands with a status note

/// Runs device commands one at a time and shows what happened in a small note at the bottom of the screen.
@MainActor
final class Runner: ObservableObject {
    @Published var note: String?
    @Published var isError = false
    @Published var busy = false
    private var hideTask: Task<Void, Never>?

    func show(_ text: String, error: Bool = false) {
        note = text; isError = error
        if error { CastLog.add("Problem: \(text)") }
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: error ? 6_000_000_000 : 3_000_000_000)
            if !Task.isCancelled { self?.note = nil }
        }
    }

    /// `done`: message on success (nil = stay quiet unless the device sent text back).
    @discardableResult
    func run(_ done: String? = nil, haptic: Bool = true, _ op: @escaping () async throws -> String) async -> String? {
        if haptic { Haptic.tap() }
        busy = true
        defer { busy = false }
        do {
            let r = try await op()
            if !r.isEmpty && r != "ok" { show(r) } else if let done { show(done) }
            return r
        } catch {
            Haptic.error()
            show(error.localizedDescription, error: true)
            return nil
        }
    }

    func fire(_ done: String? = nil, _ op: @escaping () async throws -> Void) {
        Task { await run(done) { try await op(); return "" } }
    }
}

struct NoteOverlay: ViewModifier {
    @ObservedObject var runner: Runner
    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let n = runner.note {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: runner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(runner.isError ? .orange : .green)
                    Text(n).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .onTapGesture { runner.note = nil }
            }
        }
        .animation(.spring(duration: 0.3), value: runner.note)
    }
}

extension View {
    func notes(_ r: Runner) -> some View { modifier(NoteOverlay(runner: r)) }
}

// MARK: - Remote buttons

/// A round remote key. Holding it repeats (for arrows, volume, channels).
struct RemoteKey: View {
    let icon: String
    var label: String? = nil
    var size: CGFloat = 56
    var tint: Color = Color(.secondarySystemBackground)
    var fg: Color = .primary
    var repeats = false
    let action: () -> Void

    @State private var pressed = false
    @State private var timer: Timer?
    @State private var delay: DispatchWorkItem?

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().fill(tint)
                if icon.count <= 2 && !icon.contains(".") {
                    Text(icon).font(.system(size: size * 0.36, weight: .semibold, design: .rounded))
                } else {
                    Image(systemName: icon).font(.system(size: size * 0.36, weight: .semibold))
                }
            }
            .foregroundStyle(fg)
            .frame(width: size, height: size)
            .scaleEffect(pressed ? 0.9 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: pressed)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !pressed else { return }
                        pressed = true
                        action()
                        if repeats {
                            let w = DispatchWorkItem {
                                timer = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: true) { _ in action() }
                            }
                            delay = w
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: w)
                        }
                    }
                    .onEnded { _ in stop() }
            )
            .onDisappear { stop() }
            if let label { Text(label).font(.caption2).foregroundStyle(.secondary) }
        }
        .accessibilityLabel(label ?? icon)
        .accessibilityAddTraits(.isButton)
    }

    private func stop() {
        pressed = false
        delay?.cancel(); delay = nil
        timer?.invalidate(); timer = nil
    }
}

// MARK: - Theme

enum Theme {
    static let gold = Color(red: 0.91, green: 0.63, blue: 0.19)
    static let brown = Color(red: 0.29, green: 0.20, blue: 0.15)
}

enum Haptic {
    static var enabled: Bool { UserDefaults.standard.object(forKey: "haptics") as? Bool ?? true }
    static func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        guard enabled else { return }
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
    static func success() { if enabled { UINotificationFeedbackGenerator().notificationOccurred(.success) } }
    static func error() { if enabled { UINotificationFeedbackGenerator().notificationOccurred(.error) } }
}
