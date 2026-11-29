import SwiftUI

enum CarAction: String, CaseIterable, Identifiable {
    case lock, unlock, unlockall, trunk
    var id: String { rawValue }

    var label: String {
        switch self {
        case .lock: return "Lock"
        case .unlock: return "Unlock"
        case .unlockall: return "Unlock all doors"
        case .trunk: return "Trunk"
        }
    }

    var note: String {
        switch self {
        case .lock: return "All doors"
        case .unlock: return "Driver door"
        case .unlockall: return "All 4 doors"
        case .trunk: return "Pops the trunk"
        }
    }

    var symbol: String {
        switch self {
        case .lock: return "lock"
        case .unlock: return "lock.open"
        case .unlockall: return "lock.open"
        case .trunk: return "car.side.rear.open"
        }
    }
}

struct ActionIcon: View {
    var action: CarAction
    var size: CGFloat

    var body: some View {
        if action == .unlockall {
            HStack(spacing: 1) {
                Image(systemName: "lock.open").font(.system(size: size * 0.72, weight: .light))
                Image(systemName: "lock.open").font(.system(size: size * 0.72, weight: .light))
            }
        } else {
            Image(systemName: action.symbol).font(.system(size: size, weight: .light))
        }
    }
}

struct LeatherStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Ink.leatherDown : Ink.leather,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Ink.leatherEdge, lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct RowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Ink.rowDown : Ink.rowBg,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Ink.rowEdge, lineWidth: 1))
    }
}

struct RemoteView: View {
    @EnvironmentObject var link: CarLink
    @AppStorage("style") private var style = "tiles"
    @AppStorage("trunkAngle") private var trunkAngle = 38.0
    @AppStorage("holdToPress") private var holdToPress = true
    @State private var showFirmware = false
    @State private var car = CarState()
    @State private var status = ""
    @State private var statusColor = Ink.good
    @State private var showSettings = false
    @State private var animTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    header
                    if link.testMode {
                        testBanner
                    } else if link.state != .ready {
                        reconnecting
                    } else if Firmware.isOlder(link.info?.v) {
                        firmwareBanner
                    }
                    buttons.padding(.top, 18)
                    Text(status.isEmpty ? " " : status)
                        .font(Bodoni.regular(16))
                        .foregroundStyle(statusColor)
                        .multilineTextAlignment(.center)
                        .frame(minHeight: 22)
                        .padding(.top, 14)
                    CarDrawing(car: car, trunkAngle: trunkAngle, onTrunkTap: {
                        Haptic.tap()
                        withAnimation(.timingCurve(0.3, 0.7, 0.3, 1, duration: 0.9)) { car.lidOpen = false }
                    })
                        .animation(.easeOut(duration: 0.25), value: trunkAngle)
                        .padding(EdgeInsets(top: 8, leading: 4, bottom: 4, trailing: 4))
                        .background(Ink.stage, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .padding(.top, 6)
                    WeatherTile().padding(.top, 12)
                    Spacer(minLength: 14)   // pushes the credits to the bottom
                    credits
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 14)
                .frame(minHeight: geo.size.height)
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)   // lets the credits sit lower, near the home bar
        .background(Ink.bg.ignoresSafeArea())
        .sheet(isPresented: $showSettings) {
            SettingsSheet(resetTrunk: {
                withAnimation(.timingCurve(0.3, 0.7, 0.3, 1, duration: 0.9)) { car.lidOpen = false }
            })
        }
        .sheet(isPresented: $showFirmware) {
            UpdateSheet(bundled: true)
        }
    }

    // MARK: pieces

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text("F&L's Town Car Remote")
                    .font(Bodoni.regular(28))
                    .foregroundStyle(Ink.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text("2003 Lincoln Town Car")
                    .font(Bodoni.regular(14))
                    .foregroundStyle(Ink.muted)
                HStack(spacing: 5) {
                    Circle().fill(link.isReady ? Ink.good : Ink.chevron).frame(width: 7, height: 7)
                    Text(link.testMode ? "Test mode" : (link.state == .ready ? "Connected" : "Searching…"))
                        .font(.system(size: 12))
                        .foregroundStyle(Ink.muted)
                    if link.isReady {
                        Text("·").font(.system(size: 12)).foregroundStyle(Ink.chevron)
                        DistanceMeter(rssi: link.rssi)
                    }
                }
                .padding(.top, 2)
            }
            Spacer()
            Button { showSettings = true } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(Ink.brown)
                    .padding(6)
            }
            .accessibilityLabel("Settings")
        }
    }

    private var reconnecting: some View {
        HStack(spacing: 8) {
            ProgressView().tint(Ink.brown)
            Text(link.problem ?? "Looking for the Town Car…")
                .font(.system(size: 13))
                .foregroundStyle(Ink.muted)
            Spacer(minLength: 0)
            if link.problem != nil {
                PillButton(title: "Try again") { link.retry() }
            }
        }
        .padding(12)
        .background(Ink.cardRow, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.top, 12)
    }

    private var testBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "testtube.2").foregroundStyle(Ink.cream)
            VStack(alignment: .leading, spacing: 1) {
                Text("TEST MODE").font(.system(size: 13, weight: .bold)).tracking(1).foregroundStyle(Ink.cream)
                Text("Pretend replies. Nothing is sent to the car.")
                    .font(.system(size: 12)).foregroundStyle(Ink.cream.opacity(0.85))
            }
            Spacer(minLength: 0)
            Button { link.stopTest() } label: {
                Text("Exit")
                    .font(Bodoni.regular(15))
                    .foregroundStyle(Ink.brown)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Ink.cream, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(Ink.bad, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.top, 12)
    }

    private var firmwareBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(Ink.gold)
            VStack(alignment: .leading, spacing: 1) {
                Text("Firmware update available").font(Bodoni.regular(17)).foregroundStyle(Ink.cream)
                Text("ESP32 V\(link.info?.v ?? "?") → V\(Firmware.bundledVersion)")
                    .font(.system(size: 12)).foregroundStyle(Ink.cream.opacity(0.8))
            }
            Spacer(minLength: 0)
            Button { showFirmware = true } label: {
                Text("Update")
                    .font(Bodoni.regular(15))
                    .foregroundStyle(Ink.brown)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Ink.gold, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(Ink.leather, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Ink.gold, lineWidth: 1))
        .padding(.top, 12)
    }

    /// Lock is always a quick tap. The others need press and hold when that setting is on.
    private func needsHold(_ a: CarAction) -> Bool { holdToPress && a != .lock }

    private func holdHint(_ a: CarAction) {
        status = "Press and hold \(a.label) to use it"
        statusColor = Ink.muted
        Haptic.fail()
    }

    @ViewBuilder private var buttons: some View {
        if style == "list" {
            VStack(spacing: 10) {
                ForEach(CarAction.allCases) { a in listRow(a) }
            }
        } else {
            VStack(spacing: 12) {
                HStack(spacing: 12) { tile(.lock); tile(.unlock) }
                wideTile(.unlockall)
                wideTile(.trunk)
            }
        }
    }

    private func tile(_ a: CarAction) -> some View {
        PressSurface(kind: .leather, hold: needsHold(a), action: { go(a) }, onTooShort: { holdHint(a) }) {
            VStack(spacing: 8) {
                ActionIcon(action: a, size: 28).foregroundStyle(Ink.gold)
                Text(a.label).font(Bodoni.regular(20)).foregroundStyle(Ink.cream)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
        }
    }

    private func wideTile(_ a: CarAction) -> some View {
        PressSurface(kind: .leather, hold: needsHold(a), action: { go(a) }, onTooShort: { holdHint(a) }) {
            HStack(spacing: 12) {
                ActionIcon(action: a, size: 26).foregroundStyle(Ink.gold)
                Text(a.label).font(Bodoni.regular(20)).foregroundStyle(Ink.cream)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
        }
    }

    private func listRow(_ a: CarAction) -> some View {
        PressSurface(kind: .row, hold: needsHold(a), action: { go(a) }, onTooShort: { holdHint(a) }) {
            HStack(spacing: 14) {
                ActionIcon(action: a, size: 20)
                    .foregroundStyle(Ink.cream)
                    .frame(width: 46, height: 46)
                    .background(Ink.brown, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(a.label).font(Bodoni.regular(20)).foregroundStyle(Ink.text)
                    Text(a.note).font(.system(size: 13)).foregroundStyle(Ink.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Ink.chevron)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    private var credits: some View {
        VStack(spacing: 3) {
            Rectangle().fill(Ink.rule).frame(height: 1).padding(.bottom, 10)
            Text("F&L's Town Car Remote").font(Bodoni.regular(24)).foregroundStyle(Ink.text)
            Text("Made by LandonTec").font(Bodoni.regular(18)).foregroundStyle(Ink.muted)
            Text("Car bought by Fernando").font(Bodoni.regular(18)).foregroundStyle(Ink.muted)
            Text("P.S. Best Lincoln Town Car").font(Bodoni.italic(18)).foregroundStyle(Ink.brown).padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: actions

    private func go(_ a: CarAction) {
        Haptic.tap()
        status = "Sending…"
        statusColor = Ink.muted
        Task { @MainActor in
            do {
                let r = try await link.send(a.rawValue)
                if r.ok {
                    status = r.msg ?? "Done"
                    statusColor = Ink.good
                    Haptic.pop()
                    animate(a)   // the car only moves after the ESP32 says it worked
                } else {
                    status = r.msg ?? "That didn't work"
                    statusColor = Ink.bad
                    Haptic.fail()
                }
            } catch {
                status = error.localizedDescription
                statusColor = Ink.bad
                Haptic.fail()
            }
        }
    }

    private func animate(_ a: CarAction) {
        animTask?.cancel()
        animTask = Task { @MainActor in
            switch a {
            case .lock:
                await lockBoth()
            case .unlock:
                await unlock(both: false)
            case .unlockall:
                await unlock(both: true)
            case .trunk:
                flash(1, both: false)
                withAnimation(.timingCurve(0.3, 0.7, 0.3, 1, duration: 0.9)) { car.lidOpen = true }
            }
        }
    }

    private func wait(_ ms: UInt64) async -> Bool {
        try? await Task.sleep(nanoseconds: ms * 1_000_000)
        return !Task.isCancelled
    }

    private func setInstantly(_ change: () -> Void) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t, change)
    }

    private let popIn = Animation.spring(response: 0.35, dampingFraction: 0.6)

    /// Shackles swing back around, then drop into the lock body.
    private func lockBoth() async {
        setInstantly {
            if !car.rear.shown { car.rear.up = true; car.rear.flipped = true }
            if !car.front.shown { car.front.up = true; car.front.flipped = true }
        }
        withAnimation(popIn) { car.rear.shown = true; car.front.shown = true }
        flash(1, both: true)
        guard await wait(180) else { return }
        withAnimation(.easeInOut(duration: 0.5)) { car.rear.flipped = false; car.front.flipped = false }
        guard await wait(520) else { return }
        withAnimation(.easeIn(duration: 0.22)) { car.rear.up = false; car.front.up = false }
        await hideBadgesLater()
    }

    /// Shackle pops up, then spins around its long leg.
    private func unlock(both: Bool) async {
        setInstantly {
            car.rear = BadgeState(shown: car.rear.shown, up: false, flipped: false)
            if !car.front.shown || !(car.front.up && car.front.flipped) {
                car.front = BadgeState(shown: car.front.shown, up: false, flipped: false)
            }
        }
        withAnimation(popIn) { car.rear.shown = true; car.front.shown = true }
        flash(2, both: true)
        guard await wait(180) else { return }
        withAnimation(.easeOut(duration: 0.25)) { car.front.up = true }
        guard await wait(250) else { return }
        withAnimation(.easeInOut(duration: 0.55)) { car.front.flipped = true }
        if both {
            guard await wait(120) else { return }
            withAnimation(.easeOut(duration: 0.25)) { car.rear.up = true }
            guard await wait(250) else { return }
            withAnimation(.easeInOut(duration: 0.55)) { car.rear.flipped = true }
        }
        await hideBadgesLater()
    }

    private func hideBadgesLater() async {
        guard await wait(3600) else { return }
        withAnimation(.easeOut(duration: 0.3)) { car.rear.shown = false; car.front.shown = false }
    }

    private func flash(_ times: Int, both: Bool) {
        Task { @MainActor in
            for _ in 0..<times {
                withAnimation(.linear(duration: 0.15)) {
                    car.tail = true
                    if both { car.head = true }
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
                withAnimation(.linear(duration: 0.15)) { car.tail = false; car.head = false }
                try? await Task.sleep(nanoseconds: 160_000_000)
            }
        }
    }
}
