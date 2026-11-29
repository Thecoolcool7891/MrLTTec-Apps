import SwiftUI
import UIKit

/// First run: the ESP32 has no PIN yet. Make the PIN and the Wi-Fi password.
struct SetupView: View {
    @EnvironmentObject var link: CarLink
    @State private var pin = ""
    @State private var pin2 = ""
    @State private var wifi = PasswordMaker.make()
    @State private var message = ""
    @State private var messageBad = false
    @State private var sending = false

    private var pinOK: Bool { pin.count == 6 && pin == pin2 }
    private var wifiOK: Bool { wifi.count >= 8 && wifi.count <= 63 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Set up your Town Car")
                    .font(Bodoni.regular(30))
                    .foregroundStyle(Ink.text)
                Text("This only happens once. Your PIN is what an iPhone needs to pair with the car, change the Wi-Fi password, or install an update.")
                    .font(.system(size: 15))
                    .foregroundStyle(Ink.muted)

                VStack(alignment: .leading, spacing: 12) {
                    Text("6-digit PIN").font(Bodoni.regular(20)).foregroundStyle(Ink.text)
                    FieldBox(label: "PIN") {
                        SecureField("6 digits", text: $pin)
                            .keyboardType(.numberPad)
                            .onChange(of: pin) { _, v in pin = onlyDigits(v) }
                    }
                    FieldBox(label: "Type it again") {
                        SecureField("6 digits", text: $pin2)
                            .keyboardType(.numberPad)
                            .onChange(of: pin2) { _, v in pin2 = onlyDigits(v) }
                    }
                    if pin2.count == 6 && pin != pin2 {
                        Text("The PINs don't match.").font(.system(size: 13)).foregroundStyle(Ink.bad)
                    }
                }
                .padding(14)
                .background(Ink.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                VStack(alignment: .leading, spacing: 12) {
                    Text("Wi-Fi password").font(Bodoni.regular(20)).foregroundStyle(Ink.text)
                    Text("Only used for the backup web page. Make it long. Save it somewhere safe.")
                        .font(.system(size: 13)).foregroundStyle(Ink.muted)
                    FieldBox(label: "Password (8 to 63 characters)") {
                        TextField("Password", text: $wifi)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(size: 17, design: .monospaced))
                    }
                    HStack {
                        PillButton(title: "Make one for me") { wifi = PasswordMaker.make() }
                        PillButton(title: "Copy") { UIPasteboard.general.string = wifi; Haptic.pop() }
                    }
                }
                .padding(14)
                .background(Ink.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                if !message.isEmpty {
                    Text(message)
                        .font(.system(size: 14))
                        .foregroundStyle(messageBad ? Ink.bad : Ink.good)
                }

                BigButton(title: sending ? "Saving…" : "Finish setup", enabled: pinOK && wifiOK && !sending) {
                    finish()
                }
            }
            .padding(20)
        }
        .background(Ink.bg.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
    }

    private func finish() {
        sending = true
        message = ""
        Task { @MainActor in
            do {
                let r = try await link.send("setup:\(pin):\(wifi)")
                if r.ok {
                    UIPasteboard.general.string = wifi
                    message = "Saved. The Wi-Fi password is copied. The Town Car is restarting."
                    messageBad = false
                    link.pairHint = true
                    Haptic.pop()
                } else {
                    message = r.msg ?? "Setup didn't work."
                    messageBad = true
                    sending = false
                }
            } catch {
                message = error.localizedDescription
                messageBad = true
                sending = false
            }
        }
    }
}
