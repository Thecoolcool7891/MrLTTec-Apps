import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// A video picked from Photos, copied somewhere this app can serve it from.
struct PickedVideo: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { got in
            PickedVideo(url: try VideoPrep.copyIn(got.file))
        }
    }
}

/// Gets a video ready for a TV: index at the front ("faststart"), MP4 container, and H.264 when asked.
enum VideoPrep {
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cast", isDirectory: true)

    /// Throws away videos from earlier casts.
    static func clean(keeping keep: [URL] = []) {
        let names = Set(keep.map(\.lastPathComponent))
        for f in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where !names.contains(f.lastPathComponent) {
            try? FileManager.default.removeItem(at: f)
        }
    }

    static func newFile(_ ext: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("\(UUID().uuidString).\(ext)")
    }

    static func copyIn(_ src: URL) throws -> URL {
        let dst = try newFile(src.pathExtension.isEmpty ? "mp4" : src.pathExtension.lowercased())
        try FileManager.default.copyItem(at: src, to: dst)
        return dst
    }

    static func mime(_ url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "mp4", "m4v": return "video/mp4"
        case "mkv": return "video/x-matroska"
        default: return UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "video/mp4"
        }
    }

    /// Returns the file to serve. `convert` re-makes the video as 1080p H.264, which old TVs handle best.
    static func ready(_ src: URL, convert: Bool, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let ext = src.pathExtension.lowercased()
        let first = Mp4.indexIsFirst(src)
        if !convert && first == true && (ext == "mp4" || ext == "m4v") {
            CastLog.add("Video index is already at the front")
            return src
        }
        if !convert && first == nil {
            CastLog.add("Not an MP4 (.\(ext)), sending it as it is")
            return src
        }
        let asset = AVURLAsset(url: src)
        if !convert {
            CastLog.add(first == true ? "Repacking .\(ext) as MP4" : "Video index is at the end, moving it to the front")
            do { return try await export(asset, AVAssetExportPresetPassthrough, progress) }
            catch is CancellationError { throw CancellationError() }
            catch { try Task.checkCancellation(); CastLog.add("Quick repack didn't work (\(error.localizedDescription)), converting instead") }
        }
        CastLog.add("Converting to 1080p H.264")
        return try await export(asset, AVAssetExportPreset1920x1080, progress)
    }

    private static func export(_ asset: AVURLAsset, _ preset: String, _ progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard let s = AVAssetExportSession(asset: asset, presetName: preset) else { throw AppError("This iPhone can't convert that video.") }
        s.shouldOptimizeForNetworkUse = true          // the iPhone version of ffmpeg's "-movflags +faststart"
        let out = try newFile("mp4")
        let watch = Task {
            for await st in s.states(updateInterval: 0.3) {
                if case .exporting(let p) = st { progress(p.fractionCompleted) }
            }
        }
        defer { watch.cancel() }
        do { try await s.export(to: out, as: .mp4) } catch {
            try? FileManager.default.removeItem(at: out)
            throw error
        }
        CastLog.add(Mp4.indexIsFirst(out) == true ? "Ready: index is at the front" : "Warning: the index still isn't at the front")
        return out
    }
}
