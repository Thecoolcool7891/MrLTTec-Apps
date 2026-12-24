import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Connected to a TV: pick a video, then control it.
struct TVScreen: View {
    @ObservedObject var model: CastModel
    @ObservedObject var runner: Runner
    let tv: TV
    @State private var photo: PhotosPickerItem?
    @State private var importing = false
    @State private var showLog = false
    @State private var showWeb = false

    private var muted: Bool { model.st.muted ?? false }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "tv").font(.system(size: 26, weight: .semibold)).foregroundStyle(Theme.gold)
                        .frame(width: 52, height: 52)
                        .background(Theme.gold.opacity(0.18), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.lost ? "Not answering" : "Connected").font(.subheadline.weight(.semibold)).foregroundStyle(model.lost ? .orange : .primary)
                        Text(tv.ip).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }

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
                    Button("Cancel", role: .destructive) { model.cancelCast() }
                } else {
                    // "compatible" makes iOS hand over H.264 instead of the newer HEVC that old TVs can struggle with.
                    PhotosPicker(selection: $photo, matching: .videos, preferredItemEncoding: .compatible) {
                        Label("Pick from Photos", systemImage: "photo.on.rectangle")
                    }
                    Button { importing = true } label: { Label("Pick from Files", systemImage: "folder") }
                    if !model.live {
                        if Mirror.extensionId != nil {
                            Label("Live screen mirror (very laggy)", systemImage: "rectangle.on.rectangle")
                                .foregroundStyle(Theme.gold)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .overlay { BroadcastTapArea().opacity(0.02) }
                        } else {
                            Button { runner.show("The app that signed MrLTTec Cast left out its screen mirror part, so this can't work until it's signed with app extensions kept.", error: true) } label: {
                                Label("Live screen mirror (very laggy)", systemImage: "rectangle.on.rectangle")
                            }
                        }
                    }
                }
            } header: {
                Text("Cast a video file")
            } footer: {
                Text("Keep this app open while it plays. The TV pulls the video from your iPhone.")
            }

            if TVBrowser.supported(tv) {
                Section {
                    Button { showWeb = true } label: { Label("Open website on TV (only on this TV)", systemImage: "globe") }
                }
            }

            if model.live { mirror }
            // Also when a video is still on from before, so there is always a way to get rid of it.
            if !model.title.isEmpty || (model.st.active && !model.live) { remote }
            if !tv.rc.isEmpty { volume }

            Section {
                Button { showLog = true } label: { Label("Show log", systemImage: "list.bullet.rectangle") }
            }
        }
        .navigationTitle(tv.name)
        .navigationBarTitleDisplayMode(.inline)
        .notes(runner)
        .sheet(isPresented: $showLog) { LogView() }
        .fullScreenCover(isPresented: $showWeb) { WebScreen(tv: tv) }
        .task { await model.poll() }
        .task { await model.watchMirror() }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            model.cast(title: "Video from iPhone") {
                guard let v = try await item.loadTransferable(type: PickedVideo.self) else { throw AppError("Couldn't open that video.") }
                return v.url
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.movie, .video] + [UTType(filenameExtension: "mkv")].compactMap { $0 }) { r in
            switch r {
            case .success(let u):
                model.cast(title: u.deletingPathExtension().lastPathComponent) {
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

    private var mirror: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.on.rectangle").font(.title3).foregroundStyle(Theme.gold).frame(width: 30)
                Text(model.mirrorStep ?? (model.mirroring ? "Your screen is on the TV" : "Your screen isn't on the TV"))
                Spacer()
                if model.mirrorStep != nil { ProgressView() }
            }
            if !model.mirroring && model.mirrorStep == nil {
                Button { Haptic.tap(); model.startMirror() } label: { Label("Show my screen on the TV", systemImage: "tv") }
            }
            Button("Stop mirroring", role: .destructive) { model.stopMirror() }
        } header: {
            Text("Live screen mirror")
        } footer: {
            Text(model.mirroring ? "You can leave this app now. There's no sound, and the TV runs a few seconds behind." : "Stay in this app until your screen shows up.")
        }
    }

    // MARK: Remote

    @ViewBuilder private var remote: some View {
        Section {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.title.isEmpty ? "Already on the TV" : model.title).font(.headline).lineLimit(2)
                Text(stateText).font(.caption).foregroundStyle(.secondary)
            }
            if model.st.duration > 0 {
                VStack(spacing: 2) {
                    Slider(value: $model.position, in: 0...Double(model.st.duration), onEditingChanged: { editing in
                        model.dragging = editing
                        if !editing { model.seek(Int(model.position)) }
                    })
                    HStack {
                        Text(Clock.short(Int(model.position)))
                        Spacer()
                        Text(Clock.short(model.st.duration))
                    }
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                RemoteKey(icon: "gobackward.10", label: "Back", size: 48) { jump(-10) }
                Spacer()
                RemoteKey(icon: model.st.playing ? "pause.fill" : "play.fill", label: model.st.playing ? "Pause" : "Play", size: 64,
                          tint: Theme.gold.opacity(0.25), fg: Theme.gold) { Haptic.tap(); model.playPause() }
                Spacer()
                RemoteKey(icon: "stop.fill", label: "Stop", size: 48) { model.stop() }
                Spacer()
                RemoteKey(icon: "goforward.10", label: "Forward", size: 48) { jump(10) }
                Spacer()
            }
            .padding(.vertical, 4)
            if model.working == nil {
                Button(role: .destructive) { Haptic.tap(); model.takeOff() } label: {
                    Label("Take video off the TV", systemImage: "xmark.circle.fill").foregroundStyle(.red)
                }
            }
            if model.canConvert && model.working == nil {
                Button { model.convertAndResend() } label: { Label("Black screen? Convert and resend", systemImage: "wand.and.stars") }
            }
        } header: {
            Text("Remote")
        }
    }

    private var volume: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.title3).frame(width: 30)
                    .foregroundStyle(muted ? .red : Theme.gold)
                Slider(value: $model.volume, in: 0...100, step: 1, onEditingChanged: { editing in
                    model.dragging = editing
                    if !editing { model.setVolume(Int(model.volume)) }
                })
                Text(model.st.volume == nil ? "–" : "\(Int(model.volume))").font(.body.monospacedDigit().weight(.semibold)).frame(width: 36, alignment: .trailing)
            }
            HStack {
                Spacer()
                RemoteKey(icon: muted ? "speaker.wave.2.fill" : "speaker.slash.fill", label: muted ? "Unmute" : "Mute", size: 54) { model.toggleMute() }
                Spacer()
                RemoteKey(icon: "speaker.minus.fill", label: "Down", size: 54, repeats: true) { step(-1) }
                Spacer()
                RemoteKey(icon: "speaker.plus.fill", label: "Up", size: 54, repeats: true) { step(1) }
                Spacer()
            }
            .padding(.vertical, 4)
        } header: {
            Text("Volume")
        }
    }

    private func step(_ d: Int) {
        guard model.st.volume != nil else { return }     // don't guess before the TV has said how loud it is
        model.setVolume(Int(model.volume) + d)
    }

    private func jump(_ d: Int) {
        guard model.st.duration > 0 else { return }
        model.seek(Int(model.position) + d)
    }

    private var stateText: String {
        switch model.st.transport {
        case "PLAYING": return "Playing"
        case "PAUSED_PLAYBACK": return "Paused"
        case "TRANSITIONING": return "Loading…"
        case "STOPPED", "NO_MEDIA_PRESENT": return "Stopped"
        default: return "Checking…"
        }
    }
}
