import AVFoundation
import Combine
import SwiftUI

/// Records a voice message (m4a, the server turns it into text) and plays Toast's spoken answers.

enum VoiceSession {
    /// One audio setup for both: record from the mic, play out loud on the speaker (not the earpiece).
    static func activate() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try? s.setActive(true)
    }
}

@MainActor
final class Recorder: ObservableObject {
    @Published var recording = false
    @Published var seconds: Double = 0
    @Published var problem: String?

    static let maxSeconds: Double = 120

    private var recorder: AVAudioRecorder?
    private var ticker: Task<Void, Never>?
    private var url: URL { FileManager.default.temporaryDirectory.appendingPathComponent("toast-voice.m4a") }
    var onAutoStop: ((Data) -> Void)?

    func start() async {
        problem = nil
        let allowed = await AVAudioApplication.requestRecordPermission()
        if !allowed {
            problem = "Toast needs the microphone. Turn it on in iPhone Settings → Toast."
            return
        }
        VoiceSession.activate()
        Player.shared.stop()
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
        ]
        try? FileManager.default.removeItem(at: url)
        guard let r = try? AVAudioRecorder(url: url, settings: settings), r.record() else {
            problem = "Couldn't start recording."
            return
        }
        recorder = r
        recording = true
        seconds = 0
        Haptic.tap()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard let self = self, let r = self.recorder else { return }
                self.seconds = r.currentTime
                if self.seconds >= Recorder.maxSeconds, let d = self.stop() {
                    self.onAutoStop?(d)
                    return
                }
            }
        }
    }

    /// Stop and hand back the recording (nil if it was too short to be anything).
    func stop() -> Data? {
        ticker?.cancel()
        let length = recorder?.currentTime ?? 0
        recorder?.stop()
        recorder = nil
        recording = false
        if length < 0.6 {
            problem = "Too short. Hold the mic while you talk, then let go."
            return nil
        }
        return try? Data(contentsOf: url)
    }

    func cancel() {
        ticker?.cancel()
        recorder?.stop()
        recorder?.deleteRecording()
        recorder = nil
        recording = false
        seconds = 0
    }
}

@MainActor
final class Player: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = Player()
    @Published var playingId: String?
    @Published var progress: Double = 0
    private var player: AVAudioPlayer?
    private var ticker: Task<Void, Never>?

    func toggle(id: String, data: Data) {
        if playingId == id {
            stop()
            return
        }
        stop()
        VoiceSession.activate()
        guard let p = try? AVAudioPlayer(data: data) else { return }
        p.delegate = self
        p.play()
        player = p
        playingId = id
        progress = 0
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let self = self, let p = self.player, p.duration > 0 else { return }
                self.progress = p.currentTime / p.duration
            }
        }
    }

    func stop() {
        ticker?.cancel()
        player?.stop()
        player = nil
        playingId = nil
        progress = 0
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.stop() }
    }

    static func duration(_ data: Data) -> Double {
        (try? AVAudioPlayer(data: data))?.duration ?? 0
    }
}

func voiceClock(_ s: Double) -> String {
    let t = Int(s.rounded(.down))
    return String(format: "%d:%02d", t / 60, t % 60)
}

/// Play button + progress bar on a voice reply, like Telegram's.
struct VoicePlayButton: View {
    let id: String
    let data: Data
    let mine: Bool
    @ObservedObject private var player = Player.shared
    @State private var length: Double = 0

    var body: some View {
        let playing = player.playingId == id
        Button {
            player.toggle(id: id, data: data)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(mine ? Color.white : Tan.brown)
                VStack(alignment: .leading, spacing: 4) {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill((mine ? Color.white : Tan.brown).opacity(0.25))
                            Capsule().fill(mine ? Color.white : Tan.brown)
                                .frame(width: g.size.width * (playing ? player.progress : 0))
                        }
                    }
                    .frame(height: 4)
                    Text(voiceClock(playing ? length * player.progress : length))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(mine ? Color.white.opacity(0.8) : Tan.muted)
                }
                .frame(width: 130)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onAppear { if length == 0 { length = Player.duration(data) } }
    }
}
