import CoreImage
import ReplayKit
import VideoToolbox

/// Runs while iOS is broadcasting the screen, even with the app closed. Turns the screen into a live
/// H.264 / MPEG-TS stream that the TV plays over DLNA like a TV channel. Video only.
@objc(SampleHandler)
final class SampleHandler: RPBroadcastSampleHandler {
    private static let w = 1280, h = 720, fps = 30

    private let q = DispatchQueue(label: "mrl.mirror.encode", qos: .userInteractive)
    private let ci = CIContext(options: [.cacheIntermediates: false])
    private var pool: CVPixelBufferPool?
    private var server: MirrorServer?

    // Only touched on q.
    private var newest: CVPixelBuffer?
    private var encoder: VTCompressionSession?
    private var timer: DispatchSourceTimer?
    private var muxer = TSMuxer()
    private var started: UInt64 = 0
    private var lastTick: Int64 = -1

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        let s = MirrorServer()
        s.onStop = { [weak self] in
            self?.finishBroadcastWithError(NSError(domain: "com.mrlttec.cast", code: 1, userInfo: [NSLocalizedFailureReasonErrorKey: "You stopped the screen mirror."]))
        }
        s.start()
        server = s
        let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                    kCVPixelBufferWidthKey as String: Self.w, kCVPixelBufferHeightKey as String: Self.h,
                                    kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]
        CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
        q.async {
            self.makeEncoder()
            self.started = DispatchTime.now().uptimeNanoseconds
            // A still screen gives no new frames, but a TV needs a steady stream, so the newest one is sent on a clock.
            let t = DispatchSource.makeTimerSource(flags: .strict, queue: self.q)
            t.schedule(deadline: .now(), repeating: 1.0 / Double(Self.fps), leeway: .milliseconds(2))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            self.timer = t
        }
    }

    override func broadcastFinished() {
        server?.stop()
        q.sync {
            timer?.cancel(); timer = nil
            if let e = encoder { VTCompressionSessionInvalidate(e) }
            encoder = nil; newest = nil
        }
    }

    override func processSampleBuffer(_ sample: CMSampleBuffer, with type: RPSampleBufferType) {
        guard type == .video, let src = CMSampleBufferGetImageBuffer(sample) else { return }
        // Drawn even before the TV connects: a still screen might not give another frame afterwards.
        // The buffer is always upright-portrait; this says how the phone is actually being held.
        let o = (CMGetAttachment(sample, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber)?.uint32Value ?? 1
        guard let frame = draw(src, CGImagePropertyOrientation(rawValue: o) ?? .up) else { return }
        q.async { self.newest = frame }
    }

    /// The screen in the middle of a black 1280x720 picture: old TVs can refuse a tall one, and turning the phone never changes the size.
    private func draw(_ src: CVPixelBuffer, _ turn: CGImagePropertyOrientation) -> CVPixelBuffer? {
        guard let pool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let out else { return nil }
        let full = CGRect(x: 0, y: 0, width: Self.w, height: Self.h)
        var img = CIImage(cvPixelBuffer: src).oriented(turn)
        let e = img.extent
        guard e.width > 0, e.height > 0 else { return nil }
        let f = min(full.width / e.width, full.height / e.height)
        img = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: f, y: f))
            .transformed(by: CGAffineTransform(translationX: (full.width - e.width * f) / 2, y: (full.height - e.height * f) / 2))
        ci.render(img.composited(over: CIImage(color: .black).cropped(to: full)), to: out, bounds: full, colorSpace: CGColorSpace(name: CGColorSpace.itur_709))
        return out
    }

    // MARK: Encoding (on q)

    private func makeEncoder() {
        var s: VTCompressionSession?
        VTCompressionSessionCreate(allocator: nil, width: Int32(Self.w), height: Int32(Self.h), codecType: kCMVideoCodecType_H264,
                                   encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil,
                                   outputCallback: nil, refcon: nil, compressionSessionOut: &s)
        guard let s else { return }
        for (k, v) in [(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue as CFTypeRef),
                       (kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_Main_4_0),
                       (kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse as CFTypeRef),
                       (kVTCompressionPropertyKey_MaxKeyFrameInterval, Self.fps as CFNumber),
                       (kVTCompressionPropertyKey_AverageBitRate, 3_500_000 as CFNumber),
                       (kVTCompressionPropertyKey_ExpectedFrameRate, Self.fps as CFNumber)] {
            VTSessionSetProperty(s, key: k, value: v)
        }
        VTCompressionSessionPrepareToEncodeFrames(s)
        encoder = s
    }

    private func tick() {
        guard let server, server.hasViewer, let encoder, let newest else { return }
        // Frame number from the real clock, so the stream runs at exactly the speed the TV plays it.
        let n = Int64((DispatchTime.now().uptimeNanoseconds - started) * UInt64(Self.fps) / 1_000_000_000)
        guard n > lastTick else { return }
        lastTick = n
        let props = server.takeKeyframeRequest() ? [kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue] as CFDictionary : nil
        VTCompressionSessionEncodeFrame(encoder, imageBuffer: newest, presentationTimeStamp: CMTime(value: n, timescale: CMTimeScale(Self.fps)),
                                        duration: CMTime(value: 1, timescale: CMTimeScale(Self.fps)), frameProperties: props, infoFlagsOut: nil) { [weak self] status, _, sample in
            guard status == noErr, let sample, let self else { return }
            self.q.async { self.emit(sample) }
        }
    }

    /// H.264 from the encoder -> Annex-B -> MPEG-TS.
    private func emit(_ sample: CMSampleBuffer) {
        guard let block = CMSampleBufferGetDataBuffer(sample), let fmt = CMSampleBufferGetFormatDescription(sample) else { return }
        var key = true
        if let att = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[String: Any]],
           let notSync = att.first?[kCMSampleAttachmentKey_NotSync as String] as? Bool { key = !notSync }
        let start: [UInt8] = [0, 0, 0, 1]
        var au: [UInt8] = start + [0x09, 0xF0]
        if key {
            for i in 0..<2 {
                var p: UnsafePointer<UInt8>?
                var size = 0
                if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: i, parameterSetPointerOut: &p, parameterSetSizeOut: &size,
                                                                     parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr, let p {
                    au += start + Array(UnsafeBufferPointer(start: p, count: size))
                }
            }
        }
        let total = CMBlockBufferGetDataLength(block)
        var bytes = [UInt8](repeating: 0, count: total)
        guard total > 0, CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: total, destination: &bytes) == noErr else { return }
        var off = 0
        while off + 4 <= total {
            let len = Int(bytes[off]) << 24 | Int(bytes[off + 1]) << 16 | Int(bytes[off + 2]) << 8 | Int(bytes[off + 3])
            off += 4
            guard len > 0, off + len <= total else { break }
            au += start + bytes[off..<(off + len)]
            off += len
        }
        let pts = UInt64(max(0, CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))) * 90000) + 90000
        server?.send(Data(muxer.frame(au, pts: pts, key: key)), key: key)
    }
}
