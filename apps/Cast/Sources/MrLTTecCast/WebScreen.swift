import SwiftUI

/// "Open website on TV": the address on top, a trackpad below.
struct WebScreen: View {
    @StateObject private var tvb: TVBrowser
    @Environment(\.dismiss) private var dismiss
    @AppStorage("lastSite") private var address = ""
    @FocusState private var editing: Bool        // the address
    @State private var keyboard = false          // iPhone keyboard typing on the TV
    @State private var keyPad = false            // WASD / arrows

    init(tv: TV) { _tvb = StateObject(wrappedValue: TVBrowser(tv: tv)) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    TextField("example.com", text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .submitLabel(.go).focused($editing)
                        .onSubmit(open)
                        .padding(12)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    Button("Open", action: open).buttonStyle(.borderedProminent).tint(Theme.gold).foregroundStyle(.black)
                        .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || tvb.working != nil)
                }
                if let w = tvb.working {
                    HStack { ProgressView(); Text(w).font(.subheadline); Spacer() }
                } else if tvb.ready {
                    HStack { Image(systemName: "tv").foregroundStyle(Theme.gold); Text(tvb.page).font(.subheadline).lineLimit(1); Spacer() }
                }
                pad
                if tvb.ready && !editing {
                    if keyPad && !keyboard { KeyPad(tvb: tvb) }
                    HStack {
                        RemoteKey(icon: "chevron.backward", label: "Back", size: 48) { Haptic.tap(); tvb.back() }
                        Spacer()
                        RemoteKey(icon: keyboard ? "keyboard.chevron.compact.down" : "keyboard", label: "Keyboard", size: 48,
                                  tint: tint(keyboard), fg: keyboard ? Theme.gold : .primary) { Haptic.tap(); keyboard.toggle() }
                        Spacer()
                        VStack(spacing: 4) {
                            Button { Haptic.tap(); keyboard = false; withAnimation(.snappy) { keyPad.toggle() } } label: {
                                KeysIcon().foregroundStyle(keyPad ? Theme.gold : .primary)
                                    .frame(width: 48, height: 48).background(tint(keyPad), in: Circle())
                            }
                            .buttonStyle(.plain).accessibilityLabel("Game keys")
                            Text("Keys").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        RemoteKey(icon: "xmark", label: "Close site", size: 48, fg: .red) { tvb.closeSite() }
                    }
                    .padding(.horizontal, 10)
                }
                TVKeyboard(on: $keyboard, type: { tvb.type($0) }, delete: { tvb.delete() }).frame(width: 1, height: 1).opacity(0.02)
            }
            .padding(16)
            .navigationTitle("Website on TV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .notes(tvb.runner)
        }
        .tint(Theme.gold)
        .task { await tvb.resume() }
        .onDisappear { tvb.leave() }
        .onChange(of: editing) { _, on in if on { keyboard = false } }
        .onChange(of: tvb.ready) { _, on in if !on { keyboard = false; keyPad = false } }
    }

    private var pad: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color(.secondarySystemBackground))
            VStack(spacing: 8) {
                Image(systemName: tvb.ready ? "hand.point.up.left" : "globe").font(.system(size: 34)).foregroundStyle(Theme.gold)
                Text(tvb.ready ? "Slide to move, tap to click\nTwo fingers to scroll" : "Type a website and tap Open.\nYouTube opens on the TV first, that's normal.")
                    .font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
            }
            .allowsHitTesting(false)
            if tvb.ready {
                Trackpad(move: { d, w in tvb.moved(d, padWidth: w) }, scroll: { tvb.scrolled($0) }, tap: { editing = false; tvb.click() })
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .accessibilityLabel("Trackpad for the TV")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func open() { editing = false; keyboard = false; tvb.open(address) }

    private func tint(_ on: Bool) -> Color { on ? Theme.gold.opacity(0.25) : Color(.secondarySystemBackground) }
}

/// The four keys drawn as a little T-shaped block.
private struct KeysIcon: View {
    var body: some View {
        VStack(spacing: 2) {
            block
            HStack(spacing: 2) { block; block; block }
        }
    }
    private var block: some View { RoundedRectangle(cornerRadius: 2, style: .continuous).frame(width: 8, height: 8) }
}

/// WASD or arrows that can be held down, for games.
private struct KeyPad: View {
    let tvb: TVBrowser
    @AppStorage("arrowKeys") private var arrows = false

    var body: some View {
        VStack(spacing: 10) {
            Picker("Keys", selection: $arrows) { Text("WASD").tag(false); Text("Arrows").tag(true) }.pickerStyle(.segmented)
            HStack(alignment: .bottom, spacing: 8) {
                key(WebText.space, wide: true)
                VStack(spacing: 8) {
                    key(arrows ? WebText.up : WebText.w)
                    HStack(spacing: 8) {
                        key(arrows ? WebText.left : WebText.a)
                        key(arrows ? WebText.down : WebText.s)
                        key(arrows ? WebText.right : WebText.d)
                    }
                }
                key(WebText.enter, wide: true)
            }
        }
    }

    private func key(_ k: WebText.Key, wide: Bool = false) -> some View { HoldKey(key: k, wide: wide, tvb: tvb).id(k) }
}

/// Goes down when touched and up when let go, repeating in between like a real key.
private struct HoldKey: View {
    let key: WebText.Key
    let wide: Bool
    let tvb: TVBrowser
    @GestureState private var touching = false
    @State private var repeating: Task<Void, Never>?

    var body: some View {
        Group {
            if key.label.hasPrefix("arrow.") { Image(systemName: key.label) } else { Text(key.label) }
        }
        .font(wide ? .subheadline.weight(.semibold) : .title3.weight(.semibold))
        .foregroundStyle(touching ? Theme.gold : .primary)
        .frame(maxWidth: wide ? .infinity : 54).frame(width: wide ? nil : 54, height: 54)
        .background(touching ? Theme.gold.opacity(0.25) : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        // GestureState also resets when iOS interrupts the touch, so a key can't get stuck down.
        .gesture(DragGesture(minimumDistance: 0).updating($touching) { _, s, _ in s = true })
        .onChange(of: touching) { _, on in if on { down() } else { up() } }
        .onDisappear { if repeating != nil { up() } }
        .accessibilityLabel(key.code)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { down(); up() }
    }

    private func down() {
        Haptic.tap()
        tvb.press(key)
        repeating?.cancel()
        repeating = Task {
            try? await Task.sleep(for: .milliseconds(400))
            while !Task.isCancelled {
                tvb.press(key, again: true)
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    private func up() {
        repeating?.cancel()
        repeating = nil
        tvb.release(key)
    }
}

/// Brings up the iPhone keyboard without a text box: every key goes straight to the TV.
private struct TVKeyboard: UIViewRepresentable {
    @Binding var on: Bool
    let type: (String) -> Void
    let delete: () -> Void

    final class Catcher: UIView, UIKeyInput {
        var type: (String) -> Void = { _ in }
        var delete: () -> Void = {}
        var closed: () -> Void = {}
        var autocorrectionType: UITextAutocorrectionType = .no
        var autocapitalizationType: UITextAutocapitalizationType = .none
        var spellCheckingType: UITextSpellCheckingType = .no
        var smartQuotesType: UITextSmartQuotesType = .no
        var smartDashesType: UITextSmartDashesType = .no
        override var canBecomeFirstResponder: Bool { true }
        var hasText: Bool { true }               // keeps the delete key working
        func insertText(_ t: String) { type(t) }
        func deleteBackward() { delete() }
        override func resignFirstResponder() -> Bool {
            let ok = super.resignFirstResponder()
            if ok { DispatchQueue.main.async { self.closed() } }
            return ok
        }
    }

    func makeUIView(context: Context) -> Catcher { Catcher() }

    func updateUIView(_ v: Catcher, context: Context) {
        v.type = type
        v.delete = delete
        v.closed = { if on { on = false } }
        let want = on
        DispatchQueue.main.async {
            if want && !v.isFirstResponder { _ = v.becomeFirstResponder() }
            if !want && v.isFirstResponder { _ = v.resignFirstResponder() }
        }
    }
}

/// One finger moves, a tap clicks, two fingers scroll.
struct Trackpad: UIViewRepresentable {
    let move: (CGSize, CGFloat) -> Void
    let scroll: (CGSize) -> Void
    let tap: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.isMultipleTouchEnabled = true
        let one = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.one(_:)))
        one.maximumNumberOfTouches = 1
        let two = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.two(_:)))
        two.minimumNumberOfTouches = 2
        two.maximumNumberOfTouches = 2
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap))
        for g in [one, two, tap] { g.delegate = context.coordinator; v.addGestureRecognizer(g) }
        return v
    }

    func updateUIView(_ v: UIView, context: Context) { context.coordinator.pad = self }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var pad: Trackpad
        init(_ p: Trackpad) { pad = p }

        private func delta(_ g: UIPanGestureRecognizer) -> CGSize {
            let t = g.translation(in: g.view)
            g.setTranslation(.zero, in: g.view)
            return CGSize(width: t.x, height: t.y)
        }
        @objc func one(_ g: UIPanGestureRecognizer) { if g.state == .changed { pad.move(delta(g), g.view?.bounds.width ?? 1) } }
        @objc func two(_ g: UIPanGestureRecognizer) { if g.state == .changed { pad.scroll(delta(g)) } }
        @objc func tap() { pad.tap() }

        /// The second finger often lands a moment later, so scrolling must be able to take over from moving.
        func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool {
            a is UIPanGestureRecognizer && b is UIPanGestureRecognizer
        }
    }
}
