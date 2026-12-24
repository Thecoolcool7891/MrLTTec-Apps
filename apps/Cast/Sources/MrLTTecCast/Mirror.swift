import ReplayKit
import SwiftUI

/// iOS only lets its own button start a screen broadcast. This stretches that button, almost invisible, over our row.
struct BroadcastTapArea: UIViewRepresentable {
    final class Picker: RPSystemBroadcastPickerView {
        override func layoutSubviews() {
            super.layoutSubviews()
            for case let b as UIButton in subviews { b.frame = bounds }
        }
    }
    func makeUIView(context: Context) -> Picker {
        let v = Picker(frame: CGRect(x: 0, y: 0, width: 300, height: 44))
        v.preferredExtension = Mirror.extensionId
        v.showsMicrophoneButton = false
        return v
    }
    func updateUIView(_ v: Picker, context: Context) { v.setNeedsLayout() }
    func sizeThatFits(_ p: ProposedViewSize, uiView: Picker, context: Context) -> CGSize? { p.replacingUnspecifiedDimensions() }
}

/// Live screen mirror over DLNA: the TV plays the stream made by the ScreenBroadcast extension, like a TV channel.
enum Mirror {
    static let port = 8899

    /// Read from the installed app, because signing apps can rename it. nil = the signer left the mirror part out.
    static let extensionId: String? = {
        guard let dir = Bundle.main.builtInPlugInsURL,
              let list = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return nil }
        return list.first { $0.pathExtension == "appex" }.flatMap { Bundle(url: $0)?.bundleIdentifier }
    }()

    struct Status: Decodable {
        let token: String
        let asked: Int       // times the TV asked for the video
        let taken: Int       // bytes it has taken
        let viewers: Int
    }

    /// nil = not broadcasting.
    static func status() async -> Status? {
        guard let r = try? await Http.call("http://127.0.0.1:\(port)/status", timeout: 1), r.status == 200 else { return nil }
        return try? JSONDecoder().decode(Status.self, from: Data(r.text.utf8))
    }

    static func stopBroadcast() async { _ = try? await Http.call("http://127.0.0.1:\(port)/stop", timeout: 2) }

    /// Tells the TV to play the live stream and waits until it is really taking it.
    static func show(on tv: TV, token: String, step: @escaping @MainActor (String) -> Void) async throws {
        guard let me = MediaServer.myAddress(for: tv.ip) else { throw AppError("This iPhone isn't on Wi-Fi, so the TV can't reach it.") }
        let link = "http://\(me):\(port)/\(token)/screen.ts"
        await step("Sending your screen…")
        var last: Error?
        var everAsked = false
        // TVs disagree on what a live stream is called. video/mpeg is what Hisense and Sharp list themselves.
        for type in ["video/mpeg", "video/mp2t"] {
            guard let before = await status() else { throw AppError("The screen broadcast stopped.") }
            do {
                CastLog.add("Sending the live screen as \(type)")
                try? await Dlna.transport(tv, "Stop")
                try await Dlna.setUri(tv, url: link, type: type, title: "iPhone screen", features: DlnaText.liveFeatures)
                CastLog.add("SetAVTransportURI accepted")
                try await Dlna.start(tv)
            } catch {
                try Task.checkCancellation()
                CastLog.add(error.localizedDescription)
                last = error
                continue
            }
            await step("Waiting for the TV…")
            for _ in 0..<12 {
                try await Task.sleep(for: .seconds(1))
                guard let s = await status() else { throw AppError("The screen broadcast stopped.") }
                if s.asked > before.asked { everAsked = true }
                // About 3 seconds of video: it's really playing, not only peeking at the start.
                if s.viewers > 0 && s.taken - before.taken > 1_500_000 {
                    CastLog.add("The TV is taking the live screen")
                    return
                }
            }
            let s = await status()
            CastLog.add("Not playing: the TV asked \((s?.asked ?? 0) - before.asked) times and took \(((s?.taken ?? 0) - before.taken) / 1000) KB")
            last = nil
        }
        if let last { throw last }
        throw AppError(everAsked ? "The TV opened the live screen but wouldn't keep playing it. Show log has the details."
                                 : "The TV took the command but never asked this iPhone for the screen. Check that both are on the same Wi-Fi, not a guest network.")
    }

    /// Ends the live video on the TV.
    static func clearTV(_ tv: TV) async {
        try? await Dlna.transport(tv, "Stop")
        try? await Dlna.setUri(tv, url: "", type: "video/mpeg", title: "")
    }
}
