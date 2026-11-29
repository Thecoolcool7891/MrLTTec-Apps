import SwiftUI

/// Shared look for the pages opened from Settings.
struct PageFrame<Content: View>: View {
    var title: String
    var loading: Bool
    var error: String?
    var reload: () -> Void
    @ViewBuilder var content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(title).font(Bodoni.regular(26)).foregroundStyle(Ink.text)
                    Spacer()
                    Button(action: reload) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 17))
                            .foregroundStyle(Ink.brown)
                            .padding(6)
                    }
                    .accessibilityLabel("Refresh")
                }
                if loading {
                    HStack(spacing: 10) {
                        ProgressView().tint(Ink.brown)
                        Text("Asking the Town Car…").font(.system(size: 14)).foregroundStyle(Ink.muted)
                    }
                    .padding(.vertical, 8)
                } else if let e = error {
                    Text(e).font(.system(size: 14)).foregroundStyle(Ink.bad)
                } else {
                    content()
                }
                BigButton(title: "Done") { dismiss() }.padding(.top, 8)
            }
            .padding(20)
        }
        .background(Ink.card.ignoresSafeArea())
    }
}

// MARK: - Activity log

struct ActivityLogView: View {
    @EnvironmentObject var link: CarLink
    @State private var items: [Reply] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        PageFrame(title: "Activity log", loading: loading, error: error, reload: load) {
            if items.isEmpty {
                Text("Nothing yet. Every Lock, Unlock and Trunk press shows up here.")
                    .font(.system(size: 14)).foregroundStyle(Ink.muted)
            } else {
                VStack(spacing: 8) {
                    ForEach(items.indices, id: \.self) { i in row(items[i]) }
                }
                Text("Keeps the last 30 presses from every phone and the backup web page.")
                    .font(.system(size: 12)).foregroundStyle(Ink.chevron)
            }
        }
        .onAppear(perform: load)
    }

    private func row(_ r: Reply) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol(r.a))
                .font(.system(size: 16))
                .foregroundStyle(Ink.cream)
                .frame(width: 36, height: 36)
                .background(Ink.brown, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(words(r.a)).font(Bodoni.regular(17)).foregroundStyle(Ink.text)
                Text(r.p ?? "Unknown").font(.system(size: 13)).foregroundStyle(Ink.muted)
            }
            Spacer()
            Text(when(r.t))
                .font(.system(size: 12))
                .foregroundStyle(Ink.muted)
                .multilineTextAlignment(.trailing)
        }
        .padding(12)
        .background(Ink.cardRow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func load() {
        loading = true
        error = nil
        Task { @MainActor in
            do { items = try await link.fetchLog() } catch { self.error = error.localizedDescription }
            loading = false
        }
    }

    private func words(_ a: String?) -> String {
        switch a {
        case "lock": return "Locked"
        case "unlock": return "Unlocked driver door"
        case "unlockall": return "Unlocked all doors"
        case "trunk": return "Popped the trunk"
        default: return "Pressed"
        }
    }

    private func symbol(_ a: String?) -> String {
        switch a {
        case "lock": return "lock.fill"
        case "unlock", "unlockall": return "lock.open.fill"
        case "trunk": return "car.side.rear.open"
        default: return "circle"
        }
    }

    private func when(_ t: Double?) -> String {
        guard let t = t, t > 0 else { return "Time unknown" }
        let d = Date(timeIntervalSince1970: t)
        let cal = Calendar.current
        let time = d.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(d) { return "Today\n\(time)" }
        if cal.isDateInYesterday(d) { return "Yesterday\n\(time)" }
        return d.formatted(.dateTime.month(.abbreviated).day()) + "\n" + time
    }
}

// MARK: - ESP32 health

struct HealthView: View {
    @EnvironmentObject var link: CarLink
    @State private var h: Reply?
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        PageFrame(title: "ESP32 health", loading: loading, error: error, reload: load) {
            if let h = h {
                VStack(spacing: 8) {
                    line("Firmware", "V" + (h.v ?? "?"))
                    line("Running for", uptime(h.up))
                    line("Last restart", h.reset ?? "Unknown")
                    line("Bluetooth signal", signal(h.rssi))
                    line("Phones connected", "\(h.conns ?? 0) now · \(h.bonds ?? 0) paired")
                    line("Free memory", kb(h.heap) + " (lowest " + kb(h.minheap) + ")")
                    line("Chip speed", "\(h.mhz ?? 0) MHz")
                    line("Power saving", (h.power ?? false) ? "On" : "Off")
                    line("Wi-Fi", h.wifi ?? "Off")
                }
                Text(tip(h)).font(.system(size: 13)).foregroundStyle(Ink.muted)
            }
        }
        .onAppear(perform: load)
    }

    private func line(_ name: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(name).font(.system(size: 14)).foregroundStyle(Ink.muted)
            Spacer(minLength: 12)
            Text(value)
                .font(Bodoni.regular(16))
                .foregroundStyle(Ink.text)
                .multilineTextAlignment(.trailing)
        }
        .padding(12)
        .background(Ink.cardRow, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func load() {
        loading = true
        error = nil
        Task { @MainActor in
            do {
                let r = try await link.send("health")
                if r.ok { h = r } else { error = CarLink.olderFirmwareMessage(r.msg) }
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
        }
    }

    private func uptime(_ s: Double?) -> String {
        let t = Int(s ?? 0)
        let d = t / 86_400, hr = (t % 86_400) / 3_600, m = (t % 3_600) / 60
        if d > 0 { return "\(d) d \(hr) h" }
        if hr > 0 { return "\(hr) h \(m) min" }
        return "\(m) min"
    }

    private func kb(_ b: Int?) -> String { "\((b ?? 0) / 1024) KB" }

    private func signal(_ r: Int?) -> String {
        guard let r = r, r < 0 else { return "—" }
        let word = r >= -60 ? "Close" : r >= -72 ? "Nearby" : r >= -84 ? "Far" : "Very far"
        return "\(word) (\(r) dBm)"
    }

    private func tip(_ h: Reply) -> String {
        let reset = h.reset ?? ""
        if reset.contains("brownout") || reset.contains("dipped") {
            return "The last restart was from low power. Check the USB-C charger and cable in the lighter socket."
        }
        if reset.contains("Crashed") || reset.contains("Froze") {
            return "The ESP32 restarted on its own. If this keeps happening, tell LandonTec."
        }
        return "Everything looks normal."
    }
}

// MARK: - Phones (owner only)

struct PhonesView: View {
    @EnvironmentObject var link: CarLink
    @State private var phones: [Reply] = []
    @State private var loading = true
    @State private var error: String?
    @State private var renaming: Reply?
    @State private var newName = ""
    @State private var note = ""

    var body: some View {
        PageFrame(title: "Phones", loading: loading, error: error, reload: load) {
            Text("Every iPhone paired with the Town Car. Tap one to rename it.")
                .font(.system(size: 14)).foregroundStyle(Ink.muted)
            VStack(spacing: 8) {
                ForEach(sorted.indices, id: \.self) { i in row(sorted[i]) }
            }
            if !note.isEmpty {
                Text(note).font(.system(size: 14)).foregroundStyle(Ink.good)
            }
        }
        .onAppear(perform: load)
        .alert("Rename phone", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Save") { save() }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: {
            Text("Up to 24 characters, like \"Fernando's iPhone\".")
        }
    }

    private var sorted: [Reply] {
        phones.sorted { a, b in
            if (a.me ?? false) != (b.me ?? false) { return a.me ?? false }
            return (a.n ?? "") < (b.n ?? "")
        }
    }

    private func row(_ p: Reply) -> some View {
        Button {
            renaming = p
            newName = p.n ?? ""
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "iphone")
                    .font(.system(size: 18))
                    .foregroundStyle(Ink.cream)
                    .frame(width: 36, height: 36)
                    .background(Ink.brown, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.n ?? "iPhone").font(Bodoni.regular(17)).foregroundStyle(Ink.text)
                    HStack(spacing: 6) {
                        if p.me == true {
                            Text("This iPhone (you)")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Ink.cream)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Ink.good, in: Capsule())
                        }
                        if p.own == true {
                            Text("Owner").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.brown)
                        }
                    }
                }
                Spacer()
                HStack(spacing: 5) {
                    Circle().fill(p.c == true ? Ink.good : Ink.chevron).frame(width: 7, height: 7)
                    Text(p.c == true ? "Connected" : "Paired").font(.system(size: 12)).foregroundStyle(Ink.muted)
                }
                Image(systemName: "pencil").font(.system(size: 13)).foregroundStyle(Ink.chevron)
            }
            .padding(12)
            .background(Ink.cardRow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func load() {
        loading = true
        error = nil
        Task { @MainActor in
            do { phones = try await link.fetchPhones() } catch { self.error = error.localizedDescription }
            loading = false
        }
    }

    private func save() {
        guard let p = renaming, let id = p.id else { return }
        let name = String(newName.trimmingCharacters(in: .whitespaces).prefix(24))
        renaming = nil
        Task { @MainActor in
            do {
                let r = try await link.send("rename:\(id):\(name)")
                note = r.msg ?? ""
                if r.ok { load() } else { error = r.msg }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
