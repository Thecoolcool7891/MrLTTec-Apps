import SwiftUI

@main
struct MrLTTecCastApp: App {
    @StateObject private var model = CastModel()
    init() { LowNet.raiseFileLimit() }
    var body: some Scene {
        WindowGroup {
            HomeView(model: model, runner: model.runner)
                .tint(Theme.gold)
                .preferredColorScheme(.dark)
        }
    }
}

/// The TV list. Tap one to see its address, then Connect or Cancel.
struct HomeView: View {
    @ObservedObject var model: CastModel
    @ObservedObject var runner: Runner
    @StateObject private var pc = PCModel()
    @State private var picked: TV?
    @State private var adding = false
    @State private var ip = ""
    @State private var showLog = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { Task { await model.scan() } } label: {
                        HStack {
                            Label(model.scanning ? "Looking for TVs…" : "Scan again", systemImage: "dot.radiowaves.left.and.right")
                            Spacer()
                            if model.scanning { ProgressView() }
                        }
                    }
                    .disabled(model.scanning)
                }

                if !model.tvs.isEmpty {
                    Section("TVs on this Wi-Fi") {
                        ForEach(model.tvs) { tv in
                            Button { Haptic.tap(); picked = tv } label: { TVRow(tv: tv, busy: model.connecting == tv.ip) }
                                .foregroundStyle(.primary)
                                .disabled(model.connecting != nil)
                        }
                    }
                } else if model.scanned && !model.scanning {
                    Section {
                        VStack(spacing: 12) {
                            Image(systemName: model.onWifi ? "tv.slash" : "wifi.slash").font(.system(size: 34)).foregroundStyle(Theme.gold)
                            Text(model.onWifi ? "No TVs found" : "Not on Wi-Fi").font(.headline)
                            Text(model.onWifi ? "Make sure the TV is on and on the same Wi-Fi. If iOS asked about Local Network, it has to be allowed in Settings, then scan again."
                                              : "Join the Wi-Fi your TV is on, then scan again.")
                                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            if model.onWifi, let u = URL(string: UIApplication.openSettingsURLString) { Link("Open Settings", destination: u) }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    }
                }

                Section {
                    NavigationLink { PCScreen(model: pc, runner: pc.runner) } label: { Label("Send through a PC", systemImage: "desktopcomputer") }
                } footer: {
                    Text("For TVs that aren't on the Wi-Fi.")
                }

                Section {
                    Button { ip = ""; adding = true } label: { Label("Add a TV by IP address", systemImage: "plus") }
                    Button { showLog = true } label: { Label("Show log", systemImage: "list.bullet.rectangle") }
                }
            }
            .navigationTitle("MrLTTec Cast")
            .refreshable { await model.scan() }
            .navigationDestination(isPresented: Binding(get: { model.connected != nil }, set: { if !$0 { model.disconnect() } })) {
                if let tv = model.connected { TVScreen(model: model, runner: runner, tv: tv) }
            }
            .alert(picked?.name ?? "", isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } }), presenting: picked) { tv in
                Button("Connect") { Task { await model.connect(tv) } }
                Button("Cancel", role: .cancel) {}
            } message: { tv in Text(tv.ip) }
            .alert("TV's IP address", isPresented: $adding) {
                TextField("192.168.1.50", text: $ip).keyboardType(.decimalPad)
                Button("Find") { let a = ip.trimmingCharacters(in: .whitespaces); Task { _ = await model.add(ip: a) } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("It's in the TV's network settings.") }
            .sheet(isPresented: $showLog) { LogView() }
            .notes(runner)
        }
        .task { if !model.scanned { await model.scan() } }
        .onChange(of: phase) { _, p in if p == .active { Task { await model.becameActive() } } }
    }
}

struct TVRow: View {
    let tv: TV
    let busy: Bool
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "tv").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.gold)
                .frame(width: 32, height: 32)
                .background(Theme.gold.opacity(0.18), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(tv.name).lineLimit(1)
                let detail = [tv.maker, tv.model].filter { !$0.isEmpty }.joined(separator: " ")
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 4)
            if busy { ProgressView() } else { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
        }
        .contentShape(Rectangle())
    }
}

struct LogView: View {
    @ObservedObject private var log = CastLog.shared
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(log.lines) { l in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(CastLog.clock.string(from: l.time)).font(.caption2.monospacedDigit()).foregroundStyle(Theme.gold)
                            Text(l.text).font(.footnote.monospaced()).textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(16)
            }
            .defaultScrollAnchor(.bottom)
            .overlay { if log.lines.isEmpty { ContentUnavailableView(log.canBringBack ? "Log cleared" : "Nothing yet", systemImage: "list.bullet.rectangle",
                                                                                        description: log.canBringBack ? Text("Cleared it by mistake? Hold Clear to bring it back.") : nil) } }
            .navigationTitle("Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    // Tap clears, holding brings it back.
                    Text("Clear").foregroundStyle(Theme.gold).padding(.horizontal, 8).contentShape(Rectangle())
                        .onTapGesture { Haptic.tap(); log.clear() }
                        .onLongPressGesture(minimumDuration: 0.5) {
                            guard log.canBringBack else { return }
                            log.bringBack()
                            Haptic.success()
                        }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { log.clear() }
                        .accessibilityAction(named: "Bring the log back") { log.bringBack() }
                }
                ToolbarItem(placement: .topBarTrailing) { ShareLink(item: log.text) }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
    }
}
