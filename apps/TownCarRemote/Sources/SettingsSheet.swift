import SwiftUI
import UIKit

struct SettingsSheet: View {
    @EnvironmentObject var link: CarLink
    @Environment(\.dismiss) private var dismiss
    @AppStorage("style") private var style = "tiles"
    @AppStorage("trunkAngle") private var trunkAngle = 38.0
    @AppStorage("holdToPress") private var holdToPress = true
    @State private var showLog = false
    @State private var showHealth = false
    @State private var showPhones = false
    var resetTrunk: () -> Void

    @State private var powerOn = false
    @State private var backupOn = false
    @State private var note = ""
    @State private var noteBad = false
    @State private var showWifi = false
    @State private var showUpdate = false
    @State private var askForget = false
    @State private var forgetPin = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                HStack {
                    Text("Settings").font(Bodoni.regular(26)).foregroundStyle(Ink.text)
                    Spacer()
                    Text(Bundle.main.versionTag)
                        .font(Bodoni.regular(13))
                        .tracking(0.5)
                        .foregroundStyle(Color(hex: 0xF7EED3))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Ink.muted, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .padding(.bottom, 6)

                SettingRow(title: "Button style",
                           note: "Tiles is the leather and gold look. List adds a short note under each button.") {
                    HStack(spacing: 0) {
                        segButton("Tiles", "tiles")
                        segButton("List", "list")
                    }
                    .padding(3)
                    .background(Ink.seg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                SettingRow(title: "Press and hold",
                           note: "Unlock, Unlock all doors and Trunk need a half-second hold so a bump can't set them off. Lock is always a quick tap.") {
                    Toggle("", isOn: $holdToPress)
                        .labelsHidden().tint(Ink.brown)
                }

                SettingRow(title: "Activity log",
                           note: "Every Lock, Unlock and Trunk press, with the time and which phone did it.") {
                    PillButton(title: "Open") { showLog = true }
                }

                SettingRow(title: "ESP32 health",
                           note: "Firmware, how long it's been running, last restart reason, signal and memory.") {
                    PillButton(title: "Open") { showHealth = true }
                }

                if link.info?.owner == true {
                    SettingRow(title: "Phones",
                               note: "See every paired iPhone and rename them. Only shown on the owner's phone.") {
                        PillButton(title: "Open") { showPhones = true }
                    }
                }

                SettingRow(title: "Trunk picture",
                           note: "The trunk stays open in the drawing after you pop it. Tap to show it closed again.") {
                    PillButton(title: "Reset trunk") { resetTrunk(); Haptic.tap() }
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Trunk opening").font(Bodoni.regular(18)).foregroundStyle(Ink.text)
                        Spacer()
                        Text("\(Int(trunkAngle))°").font(Bodoni.regular(18)).foregroundStyle(Ink.brown)
                    }
                    Text("How far the trunk lid swings open in the car drawing.")
                        .font(.system(size: 13)).foregroundStyle(Ink.muted)
                    HStack(spacing: 10) {
                        Text("A little").font(.system(size: 12)).foregroundStyle(Ink.muted)
                        Slider(value: $trunkAngle, in: 10...75, step: 1, onEditingChanged: { _ in })
                            .tint(Ink.brown)
                        Text("All the way").font(.system(size: 12)).foregroundStyle(Ink.muted)
                    }
                }
                .padding(14)
                .background(Ink.cardRow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                SettingRow(title: "Power saving",
                           note: "Slower Bluetooth check-ins and a slower chip so the car battery lasts longer. The app may take a second longer to find the car.") {
                    Toggle("", isOn: Binding(get: { powerOn }, set: { v in setPower(v) }))
                        .labelsHidden().tint(Ink.brown)
                }

                SettingRow(title: "Backup web page",
                           note: "Turns on the TownCar-Remote Wi-Fi with the web page, in case the app ever stops working. Uses more power. Off by default.") {
                    Toggle("", isOn: Binding(get: { backupOn }, set: { v in setBackup(v) }))
                        .labelsHidden().tint(Ink.brown)
                }

                SettingRow(title: "Wi-Fi password",
                           note: "Change the password for the backup web page. Needs your PIN.") {
                    PillButton(title: "Change") { showWifi = true }
                }

                SettingRow(title: "Wireless update",
                           note: "Install new ESP32 firmware (.bin) from the Files app. Needs your PIN.") {
                    PillButton(title: "Update") { showUpdate = true }
                }

                SettingRow(title: "Forget all phones",
                           note: "Every iPhone has to pair again with the PIN. Needs your PIN.") {
                    PillButton(title: "Forget", destructive: true) { forgetPin = ""; askForget = true }
                }

                if !note.isEmpty {
                    Text(note)
                        .font(.system(size: 14))
                        .foregroundStyle(noteBad ? Ink.bad : Ink.good)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }

                Text("ESP32 firmware \(firmware)")
                    .font(.system(size: 12))
                    .foregroundStyle(Ink.chevron)
                    .padding(.top, 4)

                BigButton(title: "Done") { dismiss() }
                    .padding(.top, 6)
            }
            .padding(20)
        }
        .background(Ink.card.ignoresSafeArea())
        .onAppear {
            powerOn = link.info?.power ?? false
            backupOn = link.info?.backup ?? false
        }
        .onChange(of: link.info?.power) { _, v in if let v = v { powerOn = v } }
        .onChange(of: link.info?.backup) { _, v in if let v = v { backupOn = v } }
        .sheet(isPresented: $showWifi) { WifiPasswordSheet() }
        .sheet(isPresented: $showUpdate) { UpdateSheet() }
        .sheet(isPresented: $showLog) { ActivityLogView() }
        .sheet(isPresented: $showHealth) { HealthView() }
        .sheet(isPresented: $showPhones) { PhonesView() }
        .alert("Forget all phones?", isPresented: $askForget) {
            SecureField("6-digit PIN", text: $forgetPin)
                .keyboardType(.numberPad)
            Button("Forget", role: .destructive) { forget() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The Town Car restarts. Then on each iPhone open Settings → Bluetooth → Town Car → Forget This Device, and pair again with the PIN.")
        }
    }

    private var firmware: String {
        if let v = link.info?.v { return "V" + v }
        return "unknown (not connected)"
    }

    private func segButton(_ title: String, _ value: String) -> some View {
        Button { style = value; Haptic.tap() } label: {
            Text(title)
                .font(Bodoni.regular(15))
                .foregroundStyle(style == value ? Color(hex: 0xF3E6C4) : Ink.brown)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(style == value ? Ink.brown : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func show(_ text: String, bad: Bool) {
        note = text
        noteBad = bad
    }

    private func setPower(_ on: Bool) {
        powerOn = on
        Task { @MainActor in
            do {
                let r = try await link.send(on ? "power:1" : "power:0")
                show(r.msg ?? "", bad: !r.ok)
                if !r.ok { powerOn = !on }
                link.refreshInfo()
            } catch {
                powerOn = !on
                show(error.localizedDescription, bad: true)
            }
        }
    }

    private func setBackup(_ on: Bool) {
        backupOn = on
        Task { @MainActor in
            do {
                let r = try await link.send(on ? "backup:1" : "backup:0")
                show(r.msg ?? "", bad: !r.ok)
                if !r.ok { backupOn = !on }
                link.refreshInfo()
            } catch {
                backupOn = !on
                show(error.localizedDescription, bad: true)
            }
        }
    }

    private func forget() {
        let p = onlyDigits(forgetPin)
        Task { @MainActor in
            do {
                let r = try await link.send("forget:\(p)")
                show(r.msg ?? "", bad: !r.ok)
            } catch {
                show(error.localizedDescription, bad: true)
            }
        }
    }
}

struct WifiPasswordSheet: View {
    @EnvironmentObject var link: CarLink
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""
    @State private var pass = PasswordMaker.make()
    @State private var message = ""
    @State private var bad = false
    @State private var sending = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Wi-Fi password").font(Bodoni.regular(26)).foregroundStyle(Ink.text)
                Text("This is the password for the TownCar-Remote backup web page.")
                    .font(.system(size: 14)).foregroundStyle(Ink.muted)
                FieldBox(label: "Your 6-digit PIN") {
                    SecureField("PIN", text: $pin)
                        .keyboardType(.numberPad)
                        .onChange(of: pin) { _, v in pin = onlyDigits(v) }
                }
                FieldBox(label: "New password (8 to 63 characters)") {
                    TextField("Password", text: $pass)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 17, design: .monospaced))
                }
                HStack {
                    PillButton(title: "Make one for me") { pass = PasswordMaker.make() }
                    PillButton(title: "Copy") { UIPasteboard.general.string = pass; Haptic.pop() }
                }
                if !message.isEmpty {
                    Text(message).font(.system(size: 14)).foregroundStyle(bad ? Ink.bad : Ink.good)
                }
                BigButton(title: sending ? "Saving…" : "Save",
                          enabled: pin.count == 6 && pass.count >= 8 && pass.count <= 63 && !sending) { save() }
                Button("Cancel") { dismiss() }
                    .font(Bodoni.regular(17))
                    .foregroundStyle(Ink.brown)
                    .frame(maxWidth: .infinity)
            }
            .padding(20)
        }
        .background(Ink.card.ignoresSafeArea())
    }

    private func save() {
        sending = true
        Task { @MainActor in
            do {
                let r = try await link.send("wifi:\(pin):\(pass)")
                message = r.ok ? "Saved. The new password is copied." : (r.msg ?? "Didn't work")
                bad = !r.ok
                if r.ok { UIPasteboard.general.string = pass; Haptic.pop() }
            } catch {
                message = error.localizedDescription
                bad = true
            }
            sending = false
        }
    }
}
