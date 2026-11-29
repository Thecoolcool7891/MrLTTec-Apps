import SwiftUI
import UIKit
import NetworkExtension
import UniformTypeIdentifiers

/// Wireless update: pick a .bin, the ESP32 opens a temporary Wi-Fi network,
/// the iPhone joins it and uploads the file.
struct UpdateSheet: View {
    @EnvironmentObject var link: CarLink
    @Environment(\.dismiss) private var dismiss

    enum Step: Equatable {
        case pick, starting, joining, manual, uploading, done, failed
    }

    @State private var step: Step = .pick
    @State private var fileName = ""
    @State private var fileData: Data?
    @State private var pin = ""
    @State private var picking = false
    @State private var ssid = ""
    @State private var pass = ""
    @State private var uploadURL = ""
    @State private var field = "firmware"
    @State private var progress = 0.0
    @State private var message = ""

    /// True when installing the firmware that ships inside the app ("Firmware update available").
    private let bundled: Bool

    init(bundled: Bool = false) {
        self.bundled = bundled
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(bundled ? "Firmware update" : "Wireless update")
                    .font(Bodoni.regular(26)).foregroundStyle(Ink.text)
                content
            }
            .padding(20)
        }
        .background(Ink.card.ignoresSafeArea())
        .onAppear { if bundled && fileData == nil { loadBundled() } }
        .interactiveDismissDisabled(step == .uploading || step == .starting || step == .joining)
        .fileImporter(isPresented: $picking, allowedContentTypes: binTypes) { result in
            load(result)
        }
    }

    private var binTypes: [UTType] {
        var t: [UTType] = []
        if let bin = UTType(filenameExtension: "bin") { t.append(bin) }
        t.append(.data)
        return t
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .pick:
            if bundled {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle.fill").font(.system(size: 26)).foregroundStyle(Ink.gold)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("V\(link.info?.v ?? "?") → V\(Firmware.bundledVersion)")
                            .font(Bodoni.regular(20)).foregroundStyle(Ink.text)
                        Text("Built into this app. No file needed.")
                            .font(.system(size: 13)).foregroundStyle(Ink.muted)
                    }
                }
                Text("During the update the Town Car goes offline for a bit, then reconnects automatically. Keep the app open and stay near the car. It takes about a minute.")
                    .font(.system(size: 14)).foregroundStyle(Ink.text)
                    .padding(12)
                    .background(Ink.cardRow, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text("Your iPhone will ask to join the \"TownCar-Update\" Wi-Fi. Tap Join.")
                    .font(.system(size: 13)).foregroundStyle(Ink.muted)
            } else {
                Text("Pick the firmware file (.bin) from the Files app. The ESP32 keeps working the whole time and restarts on the new version when it's done.")
                    .font(.system(size: 14)).foregroundStyle(Ink.muted)
                HStack {
                    PillButton(title: fileData == nil ? "Choose .bin file" : "Choose a different file") { picking = true }
                    Spacer()
                }
            }
            if fileData != nil {
                Text("\(fileName) · \(sizeText)")
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundStyle(Ink.text)
            }
            FieldBox(label: "Your 6-digit PIN") {
                SecureField("PIN", text: $pin)
                    .keyboardType(.numberPad)
                    .onChange(of: pin) { _, v in pin = onlyDigits(v) }
            }
            if !message.isEmpty {
                Text(message).font(.system(size: 14)).foregroundStyle(Ink.bad)
            }
            BigButton(title: "Start update", enabled: fileData != nil && pin.count == 6) { start() }
            cancelButton

        case .starting:
            busy("Asking the Town Car to open its update Wi-Fi…")

        case .joining:
            busy("Joining \(ssid)… Tap Join if your iPhone asks.")

        case .manual:
            Text("Your iPhone didn't join by itself. Join it by hand:")
                .font(.system(size: 14)).foregroundStyle(Ink.muted)
            VStack(alignment: .leading, spacing: 8) {
                Text("1. Open Settings → Wi-Fi").font(.system(size: 15))
                HStack {
                    Text("2. Join  \(ssid)").font(.system(size: 15, design: .monospaced))
                }
                HStack {
                    Text("3. Password  \(pass)").font(.system(size: 15, design: .monospaced))
                    Spacer()
                    PillButton(title: "Copy") { UIPasteboard.general.string = pass; Haptic.pop() }
                }
                Text("4. Come back here and tap Upload.").font(.system(size: 15))
            }
            .foregroundStyle(Ink.text)
            .padding(14)
            .background(Ink.cardRow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            BigButton(title: "Upload") { Task { @MainActor in await upload() } }
            cancelButton

        case .uploading:
            Text("Sending \(fileName)…").font(.system(size: 15)).foregroundStyle(Ink.text)
            ProgressView(value: progress).tint(Ink.brown)
            Text("\(Int(progress * 100))%").font(.system(size: 13)).foregroundStyle(Ink.muted)
            Text("Keep the app open.").font(.system(size: 13)).foregroundStyle(Ink.muted)

        case .done:
            Label("Update installed", systemImage: "checkmark.circle.fill")
                .font(Bodoni.regular(22))
                .foregroundStyle(Ink.good)
            Text(message.isEmpty ? "The Town Car is restarting on the new firmware. The app reconnects by itself in a few seconds." : message)
                .font(.system(size: 14)).foregroundStyle(Ink.muted)
            BigButton(title: "Done") { dismiss() }

        case .failed:
            Label("Update didn't finish", systemImage: "xmark.octagon.fill")
                .font(Bodoni.regular(22))
                .foregroundStyle(Ink.bad)
            Text(message).font(.system(size: 14)).foregroundStyle(Ink.muted)
            Text("The ESP32 keeps its old firmware when an update fails, so the car still works.")
                .font(.system(size: 13)).foregroundStyle(Ink.muted)
            BigButton(title: "Try again") { message = ""; step = .pick }
            cancelButton
        }
    }

    private var cancelButton: some View {
        Button("Cancel") { cancel() }
            .font(Bodoni.regular(17))
            .foregroundStyle(Ink.brown)
            .frame(maxWidth: .infinity)
    }

    private func busy(_ text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView().tint(Ink.brown)
            Text(text).font(.system(size: 15)).foregroundStyle(Ink.text)
        }
        .padding(.vertical, 10)
    }

    private var sizeText: String {
        let n = fileData?.count ?? 0
        return String(format: "%.2f MB", Double(n) / 1_048_576)
    }

    // MARK: - Steps

    private func loadBundled() {
        guard let url = Firmware.bundledURL, let data = try? Data(contentsOf: url) else {
            message = "The firmware file is missing from this app."
            return
        }
        fileData = data
        fileName = url.lastPathComponent
    }

    private func load(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                if data.count < 100_000 || data.first != 0xE9 {
                    message = "That doesn't look like ESP32 firmware. Pick the app .bin (not the bootloader or merged file)."
                    fileData = nil
                } else {
                    fileData = data
                    fileName = url.lastPathComponent
                    message = ""
                }
            } catch {
                message = "Couldn't read that file: \(error.localizedDescription)"
            }
        case .failure(let error):
            message = error.localizedDescription
        }
    }

    private func start() {
        message = ""
        step = .starting
        Task { @MainActor in
            do {
                let r = try await link.send("ota:\(pin)", timeout: 10)
                guard r.ok, let s = r.ssid, let p = r.pass else {
                    fail(r.msg ?? "The Town Car said no.")
                    return
                }
                ssid = s
                pass = p
                uploadURL = r.url ?? "http://192.168.4.1/update"
                field = r.field ?? "firmware"
                await join()
            } catch {
                fail(error.localizedDescription)
            }
        }
    }

    @MainActor private func join() async {
        step = .joining
        let config = NEHotspotConfiguration(ssid: ssid, passphrase: pass, isWEP: false)
        config.joinOnce = true
        do {
            try await NEHotspotConfigurationManager.shared.apply(config)
        } catch {
            let ns = error as NSError
            let already = ns.domain == NEHotspotConfigurationErrorDomain
                && ns.code == NEHotspotConfigurationError.alreadyAssociated.rawValue
            let userDenied = ns.domain == NEHotspotConfigurationErrorDomain
                && ns.code == NEHotspotConfigurationError.userDenied.rawValue
            if userDenied {
                fail("You tapped Cancel on the Join popup.")
                return
            }
            if !already {
                step = .manual   // no permission for the popup, or it failed: join by hand
                return
            }
        }
        await upload()
    }

    @MainActor private func upload() async {
        guard let data = fileData else { fail("No file picked."); return }
        guard let url = URL(string: uploadURL) else { fail("Bad upload address."); return }
        step = .uploading
        progress = 0

        let boundary = "TownCar-\(UUID().uuidString)"
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"\(field)\"; filename=\"\(fileName)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        let tracker = UploadTracker { p in
            DispatchQueue.main.async { self.progress = p }
        }
        let session = URLSession(configuration: .ephemeral)

        // Joining Wi-Fi takes a few seconds, so retry the first connection.
        var lastError = "Couldn't reach the Town Car's update Wi-Fi."
        for attempt in 0..<8 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: 2_000_000_000) }
            do {
                let (respData, resp) = try await session.upload(for: req, from: body, delegate: tracker)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                let text = String(data: respData, encoding: .utf8) ?? ""
                if code == 200 {
                    message = text
                    step = .done
                    Haptic.pop()
                    NEHotspotConfigurationManager.shared.removeConfiguration(forSSID: ssid)
                } else {
                    fail(text.isEmpty ? "The Town Car answered \(code)." : text)
                }
                return
            } catch {
                lastError = error.localizedDescription
                progress = 0
            }
        }
        fail(lastError + " Make sure your iPhone is on \(ssid).")
    }

    private func fail(_ text: String) {
        message = text
        step = .failed
        Haptic.fail()
    }

    private func cancel() {
        if !ssid.isEmpty {
            NEHotspotConfigurationManager.shared.removeConfiguration(forSSID: ssid)
            Task { @MainActor in _ = try? await link.send("otacancel") }
        }
        dismiss()
    }
}

/// Reports upload progress (0...1).
final class UploadTracker: NSObject, URLSessionTaskDelegate {
    private let onProgress: (Double) -> Void

    init(_ onProgress: @escaping (Double) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        onProgress(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }
}
