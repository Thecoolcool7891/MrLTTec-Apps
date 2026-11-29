import SwiftUI
import AVFoundation
import Vision
import CoreImage

// MARK: - Camera engine

final class CameraModel: NSObject, ObservableObject {
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "mrlttec.camera.session")
    private let frameQueue = DispatchQueue(label: "mrlttec.camera.frames")
    private let videoOutput = AVCaptureVideoDataOutput()
    private let photoOutput = AVCapturePhotoOutput()
    private var device: AVCaptureDevice?
    private let ciContext = CIContext(options: nil)

    @Published var documentFound = false
    @Published var torchOn = false
    @Published var autoMode = true
    @Published var captured: [UIImage] = []
    @Published var isCapturing = false
    @Published var autoProgress: Double = 0
    @Published var denied = false

    private var stableCount = 0
    private let neededStable = 11
    private var lastCapture = Date.distantPast

    // MARK: setup

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
                DispatchQueue.main.async {
                    if ok { self?.configure() } else { self?.denied = true }
                }
            }
        default:
            denied = true
        }
    }

    private func configure() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = .photo

            if let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
               let input = try? AVCaptureDeviceInput(device: dev),
               self.session.canAddInput(input) {
                self.session.addInput(input)
                self.device = dev
            }

            self.videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            self.videoOutput.alwaysDiscardsLateVideoFrames = true
            self.videoOutput.setSampleBufferDelegate(self, queue: self.frameQueue)
            if self.session.canAddOutput(self.videoOutput) { self.session.addOutput(self.videoOutput) }
            if self.session.canAddOutput(self.photoOutput) { self.session.addOutput(self.photoOutput) }

            self.session.commitConfiguration()
            self.session.startRunning()
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    func toggleTorch() {
        guard let device, device.hasTorch else { return }
        do {
            try device.lockForConfiguration()
            torchOn.toggle()
            device.torchMode = torchOn ? .on : .off
            device.unlockForConfiguration()
        } catch { }
    }

    func setMode(auto: Bool) {
        autoMode = auto
        stableCount = 0
        autoProgress = 0
    }

    func shutter() { capture() }

    func finish(_ done: ([UIImage]) -> Void) { done(captured) }

    private func capture() {
        guard !isCapturing, Date().timeIntervalSince(lastCapture) > 1.0 else { return }
        isCapturing = true
        lastCapture = Date()
        let settings = AVCapturePhotoSettings()
        sessionQueue.async { [weak self] in
            self?.photoOutput.capturePhoto(with: settings, delegate: self!)
        }
    }

    private func rectRequest() -> VNDetectRectanglesRequest {
        let r = VNDetectRectanglesRequest()
        r.minimumConfidence = 0.6
        r.minimumAspectRatio = 0.3
        r.maximumObservations = 1
        r.minimumSize = 0.2
        r.quadratureTolerance = 25
        return r
    }
}

// MARK: - live frames (detection + auto trigger)

extension CameraModel: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixel = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let request = rectRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixel, orientation: .right, options: [:])
        try? handler.perform([request])
        let found = ((request.results as? [VNRectangleObservation])?.first) != nil
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.documentFound = found
            if self.autoMode && !self.isCapturing {
                if found {
                    self.stableCount += 1
                    self.autoProgress = min(1, Double(self.stableCount) / Double(self.neededStable))
                    if self.stableCount >= self.neededStable {
                        self.stableCount = 0
                        self.autoProgress = 0
                        self.capture()
                    }
                } else {
                    self.stableCount = 0
                    self.autoProgress = 0
                }
            }
        }
    }
}

// MARK: - photo capture + perspective crop

extension CameraModel: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        var result: UIImage?
        if let data = photo.fileDataRepresentation(), let image = UIImage(data: data) {
            result = cropToDocument(upright(image))
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isCapturing = false
            if let r = result { self.captured.append(r) }
        }
    }

    private func upright(_ image: UIImage) -> UIImage {
        if image.imageOrientation == .up { return image }
        let renderer = UIGraphicsImageRenderer(size: image.size)
        return renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: image.size)) }
    }

    private func cropToDocument(_ image: UIImage) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let ci = CIImage(cgImage: cg)
        let request = rectRequest()
        let handler = VNImageRequestHandler(ciImage: ci, options: [:])
        try? handler.perform([request])
        guard let o = (request.results as? [VNRectangleObservation])?.first else { return image }

        let w = ci.extent.width, h = ci.extent.height
        func v(_ p: CGPoint) -> CIVector { CIVector(x: p.x * w, y: p.y * h) }
        let corrected = ci.applyingFilter("CIPerspectiveCorrection", parameters: [
            "inputTopLeft": v(o.topLeft),
            "inputTopRight": v(o.topRight),
            "inputBottomRight": v(o.bottomRight),
            "inputBottomLeft": v(o.bottomLeft)
        ])
        guard let out = ciContext.createCGImage(corrected, from: corrected.extent) else { return image }
        return UIImage(cgImage: out)
    }
}

// MARK: - preview layer

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.videoPreviewLayer.session = session
        view.videoPreviewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var videoPreviewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

// MARK: - the scanner screen (custom MrLTTec chrome)

struct CameraScannerView: View {
    @StateObject private var cam = CameraModel()
    var onFinish: ([UIImage]) -> Void
    var onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if cam.denied {
                deniedView
            } else {
                CameraPreview(session: cam.session).ignoresSafeArea()
                frame
                chrome
            }
        }
        .onAppear { cam.start() }
        .onDisappear { cam.stop() }
    }

    // framing brackets that light up when a document is detected
    private var frame: some View {
        GeometryReader { geo in
            let inset: CGFloat = 36
            let rect = CGRect(x: inset, y: geo.size.height * 0.16,
                              width: geo.size.width - inset * 2,
                              height: geo.size.height * 0.60)
            ScanBrackets(found: cam.documentFound)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .animation(.easeInOut(duration: 0.25), value: cam.documentFound)
        }
        .ignoresSafeArea()
    }

    private var chrome: some View {
        VStack(spacing: 0) {
            topBar
            Spacer()
            hint
            bottomBar
        }
    }

    private var topBar: some View {
        HStack {
            circleButton("xmark") { cam.stop(); onCancel() }
            Spacer()
            Text("MrLTTec Scanner").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            Spacer()
            circleButton(cam.torchOn ? "bolt.fill" : "bolt.slash", active: cam.torchOn) { cam.toggleTorch() }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var hint: some View {
        HStack(spacing: 7) {
            Circle().fill(cam.documentFound ? Tan.green : Tan.gold).frame(width: 7, height: 7)
            Text(cam.autoMode
                 ? (cam.documentFound ? "Hold steady — capturing…" : "Auto · point at a page")
                 : "Manual · tap the shutter")
                .font(.caption).foregroundStyle(.white)
        }
        .padding(.horizontal, 13).padding(.vertical, 7)
        .background(.black.opacity(0.45), in: Capsule())
        .padding(.bottom, 14)
    }

    private var bottomBar: some View {
        VStack(spacing: 16) {
            modeToggle
            HStack {
                thumbnail
                Spacer()
                shutter
                Spacer()
                doneButton
            }
            .padding(.horizontal, 28)
        }
        .padding(.top, 14)
        .padding(.bottom, 24)
        .background(
            LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        )
    }

    private var modeToggle: some View {
        HStack(spacing: 4) {
            modeButton("AUTO", on: cam.autoMode) { cam.setMode(auto: true) }
            modeButton("MANUAL", on: !cam.autoMode) { cam.setMode(auto: false) }
        }
        .padding(4)
        .background(.black.opacity(0.4), in: Capsule())
    }

    private func modeButton(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptic.tap(); action() } label: {
            Text(title)
                .font(.caption.weight(.semibold)).tracking(0.5)
                .foregroundStyle(on ? Tan.dark : .white)
                .padding(.horizontal, 20).padding(.vertical, 8)
                .background(on ? AnyShapeStyle(Tan.gold) : AnyShapeStyle(Color.clear), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var shutter: some View {
        Button { Haptic.tap(); cam.shutter() } label: {
            ZStack {
                Circle().stroke(.white, lineWidth: 4).frame(width: 74, height: 74)
                Circle().fill(cam.autoMode ? Tan.gold : .white).frame(width: 58, height: 58)
                if cam.autoMode {
                    Circle().trim(from: 0, to: cam.autoProgress)
                        .stroke(Tan.gold, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .frame(width: 78, height: 78)
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.1), value: cam.autoProgress)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(cam.isCapturing)
    }

    private var thumbnail: some View {
        ZStack {
            if let last = cam.captured.last {
                Image(uiImage: last).resizable().scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.1))
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.white.opacity(0.4), lineWidth: 1))
        .overlay(alignment: .bottomTrailing) {
            if !cam.captured.isEmpty {
                Text("\(cam.captured.count)")
                    .font(.caption2.weight(.bold)).foregroundStyle(Tan.dark)
                    .frame(width: 20, height: 20)
                    .background(Tan.gold, in: Circle())
                    .offset(x: 6, y: 6)
            }
        }
    }

    private var doneButton: some View {
        Button {
            cam.stop()
            cam.finish(onFinish)
        } label: {
            Text("Done")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(cam.captured.isEmpty ? .white.opacity(0.4) : Tan.dark)
                .frame(width: 70, height: 44)
                .background(cam.captured.isEmpty ? AnyShapeStyle(Color.white.opacity(0.12))
                                                 : AnyShapeStyle(Tan.gold), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(cam.captured.isEmpty)
    }

    private func circleButton(_ symbol: String, active: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button { Haptic.tap(); action() } label: {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(active ? Tan.dark : .white)
                .frame(width: 38, height: 38)
                .background(active ? AnyShapeStyle(Tan.gold) : AnyShapeStyle(Color.white.opacity(0.14)), in: Circle())
        }
        .buttonStyle(.plain)
    }

    private var deniedView: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.fill").font(.largeTitle).foregroundStyle(.white)
            Text("Camera access is off").font(.headline).foregroundStyle(.white)
            Text("Turn on Camera for MrLTTec PDF in Settings to scan.")
                .font(.subheadline).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
            Button("Close") { onCancel() }
                .font(.headline).foregroundStyle(Tan.dark)
                .padding(.horizontal, 24).padding(.vertical, 12)
                .background(Tan.gold, in: Capsule())
        }
        .padding(32)
    }
}

// gold corner brackets
struct ScanBrackets: View {
    var found: Bool
    var body: some View {
        GeometryReader { geo in
            let L = min(geo.size.width, geo.size.height) * 0.16
            let color = found ? Tan.green : Tan.gold
            ZStack {
                corner(L).position(x: 0 + L/2, y: 0 + L/2)
                corner(L).rotationEffect(.degrees(90)).position(x: geo.size.width - L/2, y: L/2)
                corner(L).rotationEffect(.degrees(180)).position(x: geo.size.width - L/2, y: geo.size.height - L/2)
                corner(L).rotationEffect(.degrees(270)).position(x: L/2, y: geo.size.height - L/2)
            }
            .foregroundStyle(color)
            .shadow(color: color.opacity(found ? 0.7 : 0), radius: 6)
        }
    }
    private func corner(_ L: CGFloat) -> some View {
        Path { p in
            p.move(to: CGPoint(x: 0, y: L))
            p.addLine(to: CGPoint(x: 0, y: 0))
            p.addLine(to: CGPoint(x: L, y: 0))
        }
        .stroke(style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
        .frame(width: L, height: L)
    }
}
