import CoreImage
import ImageIO
import ReplayKit
import VideoToolbox

/// Runs while iOS is broadcasting the screen, even with the app closed. Keeps only the newest frame and
/// turns it into a picture when the TV asks for one, so the TV can never fall further and further behind.
@objc(SampleHandler)
final class SampleHandler: RPBroadcastSampleHandler {
    private var scaler: VTPixelTransferSession?
    private var pool: CVPixelBufferPool?
    private var srcSize = (0, 0)
    private var lastTime = CMTime.invalid
    private var server: MirrorServer?

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        let s = MirrorServer()
        s.onStop = { [weak self] in
            self?.finishBroadcastWithError(NSError(domain: "com.mrlttec.cast", code: 1, userInfo: [NSLocalizedFailureReasonErrorKey: "You stopped the screen mirror."]))
        }
        s.start()
        server = s
    }

    override func broadcastFinished() { server?.stop(); server = nil }

    override func processSampleBuffer(_ sample: CMSampleBuffer, with type: RPSampleBufferType) {
        guard type == .video, let src = CMSampleBufferGetImageBuffer(sample) else { return }
        let t = CMSampleBufferGetPresentationTimeStamp(sample)
        if lastTime.isValid, CMTimeGetSeconds(CMTimeSubtract(t, lastTime)) < 1.0 / 31 { return }
        lastTime = t
        guard let small = shrink(src) else { return }
        // The buffer is always upright-portrait; this says how the phone is actually being held.
        let o = (CMGetAttachment(sample, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber)?.uint32Value ?? 1
        server?.newFrame(small, CGImagePropertyOrientation(rawValue: o) ?? .up)
    }

    /// A 1280-pixel copy. ReplayKit's own buffers must be given back quickly, so they are never kept.
    private func shrink(_ src: CVPixelBuffer) -> CVPixelBuffer? {
        let w = CVPixelBufferGetWidth(src), h = CVPixelBufferGetHeight(src)
        if pool == nil || srcSize != (w, h) {
            srcSize = (w, h)
            let f = min(1, 1280 / Double(max(w, h, 1)))
            let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                                        kCVPixelBufferWidthKey as String: Int(Double(w) * f) & ~1,
                                        kCVPixelBufferHeightKey as String: Int(Double(h) * f) & ~1,
                                        kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]
            pool = nil
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
            if scaler == nil { VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &scaler) }
        }
        guard let pool, let scaler else { return nil }
        var dst: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &dst)
        guard let dst, VTPixelTransferSessionTransferImage(scaler, from: src, to: dst) == noErr else { return nil }
        return dst
    }
}
