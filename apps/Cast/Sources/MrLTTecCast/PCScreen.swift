import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Send a video to a PC, pick a TV that isn't on the Wi-Fi, then control it like any other.
struct PCScreen: View {
    @ObservedObject var model: PCModel
    @ObservedObject var runner: Runner
    @State private var pairing: PC?
    @State private var code = ""
    @State private var adding = false
    @State private var ip = ""
    @State private var photo: PhotosPickerItem?
    @State private var importing = false
    @State private var showLog = false

    private var hasVideo: Bool { !model.st.title.isEmpty }
    private var on: Bool { model.st.phase == "on" }

    var body: some View {
        Form {
            if let pc = model.pc {
                header(pc)
                video
                if hasVideo && model.working == nil { tvs }
                if on { remote; volume }
            } else { pcs }
            Section {
                Button { showLog = true } label: { Label("Show log", systemImage: "list.bullet.rectangle") }
                if model.pc != nil { Button("Forget this PC", role: .destructive) { model.forget() } }
            }
        }
        .navigationTitle(model.pc?.name ?? "Send through a PC")
        .navigationBarTitleDisplayMode(.inline)
        .notes(runner)
        .sheet(isPresented: $showLog) { LogView() }
        .task { await model.start() }
        .task { await model.poll() }
        .alert("Code from the PC", isPresented: Binding(get: { pairing != nil }, set: { if !$0 { pairing = nil } }), presenting: pairing) { p in
            TextField("123 456", text: $code).keyboardType(.numberPad)
            Button("Pair") { let c = code; Task { await model.pair(p, code: c) } }
            Button("Cancel", role: .cancel) {}
        } message: { p in Text("Open MrLTTec Cast PC on \(p.name) and type the 6 digits it shows.") }
        .alert("PC's address", isPresented: $adding) {
            TextField("192.168.1.50", text: $ip).keyboardType(.decimalPad)
            Button("Find") { let a = ip.trimmingCharacters(in: .whitespaces); Task { if let p = await model.add(ip: a) { ask(p) } } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("It's in the MrLTTec Cast PC window.") }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            model.send(title: "Video from iPhone") {
                guard let v = try await item.loadTransferable(type: PickedVideo.self) else { throw AppError("Couldn't open that video.") }
                return v.url
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.mpeg4Movie, .quickTimeMovie]) { r in
            switch r {
            case .success(let u):
                model.send(title: u.deletingPathExtension().lastPathComponent) {
                    try await blocking {
                        let ok = u.startAccessingSecurityScopedResource()
                        defer { if ok { u.stopAccessingSecurityScopedResource() } }
                        return try VideoPrep.copyIn(u)
                    }
                }
            case .failure(let e): runner.show(e.localizedDescription, error: true)
            }
        }
    }

    private func ask(_ p: PC) { code = ""; pairing = p }

    // MARK: Not paired yet

    private var pcs: some View {
        Section {
            Button { Task { await model.search() } } label: {
                HStack {
                    Label(model.searching ? "Looking for your PC…" : "Look again", systemImage: "dot.radiowaves.left.and.right")
                    Spacer()
                    if model.searching { ProgressView() }
                }
            }
            .disabled(model.searching)
            ForEach(model.found) { p in
                Button { Haptic.tap(); ask(p) } label: { row("desktopcomputer", p.name, "Tap to pair") }.foregroundStyle(.primary)
            }
            if model.found.isEmpty && model.searched && !model.searching {
                Text("No PC found. Open MrLTTec Cast PC on it, and make sure both are on the same Wi-Fi.").font(.subheadline).foregroundStyle(.secondary)
            }
            Button { ip = ""; adding = true } label: { Label("Add a PC by its address", systemImage: "plus") }
        } footer: {
            Text("For TVs that aren't on the Wi-Fi. Your iPhone sends the video to a PC, and the PC puts it on the TV with Miracast.")
        }
    }

    private func row(_ icon: String, _ name: String, _ detail: String, busy: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.gold)
                .frame(width: 32, height: 32)
                .background(Theme.gold.opacity(0.18), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if busy { ProgressView() }
        }
        .contentShape(Rectangle())
    }

    // MARK: Paired

    private func header(_ pc: PC) -> some View {
        Section {
            HStack(spacing: 14) {
                Image(systemName: "desktopcomputer").font(.system(size: 24, weight: .semibold)).foregroundStyle(Theme.gold)
                    .frame(width: 52, height: 52)
                    .background(Theme.gold.opacity(0.18), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.lost ? "The PC isn't answering" : "Connected to the PC").font(.subheadline.weight(.semibold)).foregroundStyle(model.lost ? .orange : .primary)
                    Text(pc.ip).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var video: some View {
        Section {
            if let w = model.working {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(w)
                        Spacer()
                        if let p = model.progress { Text("\(Int(p * 100))%").monospacedDigit().foregroundStyle(.secondary) } else { ProgressView() }
                    }
                    if let p = model.progress { ProgressView(value: min(max(p, 0), 1)) }
                }
                Button("Cancel", role: .destructive) { model.cancel() }
            } else {
                PhotosPicker(selection: $photo, matching: .videos, preferredItemEncoding: .compatible) { Label("Pick from Photos", systemImage: "photo.on.rectangle") }
                Button { importing = true } label: { Label("Pick from Files", systemImage: "folder") }
            }
        } header: {
            Text("Send a video to the PC")
        } footer: {
            Text("Stay in this app until it's sent. After that the PC does the work, so you can lock your iPhone.")
        }
    }

    private var tvs: some View {
        Section {
            if !on {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.st.title).font(.headline).lineLimit(2)
                    Text(model.st.phase == "connecting" ? "Connecting to \(model.st.target)…" : "Ready. Pick a TV.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if !model.st.message.isEmpty {
                Text(model.st.message).font(.subheadline).foregroundStyle(model.st.phase == "error" ? .orange : .secondary)
            }
            ForEach(model.targets) { t in
                let here = model.st.target == t.name
                Button { model.play(on: t) } label: {
                    row("tv", t.name, on && here ? "Playing here" : t.kind == "screen" ? "Already connected to the PC" : "Nearby", busy: model.st.phase == "connecting" && here)
                }
                .foregroundStyle(.primary)
                .disabled(model.st.phase == "connecting" || (on && here))
            }
            Button { Haptic.tap(); Task { await model.look(again: true) } } label: {
                HStack {
                    Label(model.looking ? "Looking for TVs…" : "Look for TVs again", systemImage: "dot.radiowaves.left.and.right")
                    Spacer()
                    if model.looking { ProgressView() }
                }
            }
            .disabled(model.looking)
            if !on {
                Button { model.openConnect() } label: { Label("Connect to the TV on the PC instead", systemImage: "desktopcomputer") }
                if model.canConvert { Button { model.convertAndResend() } label: { Label("Won't play? Convert and resend", systemImage: "wand.and.stars") } }
                Button(role: .destructive) { model.takeOff() } label: { Label("Delete it from the PC", systemImage: "trash").foregroundStyle(.red) }
            }
        } header: {
            Text("Pick a TV")
        } footer: {
            Text("Open Miracast or screen mirroring on the TV first, and press Allow if it asks.")
        }
    }

    private var remote: some View {
        Section {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.st.title).font(.headline).lineLimit(2)
                Text((model.st.ended ? "Finished" : model.st.playing ? "Playing" : "Paused") + " on \(model.st.target)").font(.caption).foregroundStyle(.secondary)
            }
            if model.st.duration > 0 {
                VStack(spacing: 2) {
                    Slider(value: $model.position, in: 0...model.st.duration, onEditingChanged: { e in model.dragging = e; if !e { model.seek(model.position) } })
                    HStack {
                        Text(Clock.short(Int(model.position)))
                        Spacer()
                        Text(Clock.short(Int(model.st.duration)))
                    }
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                RemoteKey(icon: "gobackward.10", label: "Back", size: 48) { model.seek(model.position - 10) }
                Spacer()
                RemoteKey(icon: model.st.playing ? "pause.fill" : "play.fill", label: model.st.playing ? "Pause" : "Play", size: 64,
                          tint: Theme.gold.opacity(0.25), fg: Theme.gold) { model.playPause() }
                Spacer()
                RemoteKey(icon: "stop.fill", label: "Stop", size: 48) { model.stop() }
                Spacer()
                RemoteKey(icon: "goforward.10", label: "Forward", size: 48) { model.seek(model.position + 10) }
                Spacer()
            }
            .padding(.vertical, 4)
            Button(role: .destructive) { model.takeOff() } label: { Label("Take video off the TV", systemImage: "xmark.circle.fill").foregroundStyle(.red) }
        } header: { Text("Remote") }
    }

    private var volume: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.title3).frame(width: 30)
                    .foregroundStyle(model.muted ? .red : Theme.gold)
                Slider(value: $model.volume, in: 0...100, step: 1, onEditingChanged: { e in model.dragging = e; if !e { model.setVolume(model.volume) } })
                Text("\(Int(model.volume))").font(.body.monospacedDigit().weight(.semibold)).frame(width: 36, alignment: .trailing)
            }
            HStack {
                Spacer()
                RemoteKey(icon: model.muted ? "speaker.wave.2.fill" : "speaker.slash.fill", label: model.muted ? "Unmute" : "Mute", size: 54) { model.toggleMute() }
                Spacer()
                RemoteKey(icon: "speaker.minus.fill", label: "Down", size: 54, repeats: true) { model.setVolume(model.volume - 2) }
                Spacer()
                RemoteKey(icon: "speaker.plus.fill", label: "Up", size: 54, repeats: true) { model.setVolume(model.volume + 2) }
                Spacer()
            }
            .padding(.vertical, 4)
        } header: {
            Text("Volume")
        } footer: {
            Text("This is the video's volume. If it's still quiet at 100, turn the TV up with its own remote.")
        }
    }
}
