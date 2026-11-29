import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Photos

// A captured page plus the clean-up style the user picked.
struct ScanPage: Identifiable {
    let id = UUID()
    let original: UIImage
}

enum CleanupFilter: String, CaseIterable, Identifiable {
    case original = "Original"
    case grayscale = "Grayscale"
    case document = "B&W Document"
    case darken = "Darken · no lines"

    var id: String { rawValue }

    var note: String {
        switch self {
        case .original:  return "Crop only — keep the color"
        case .grayscale: return "Neutral gray tones"
        case .document:  return "Sharp black & white"
        case .darken:    return "Darkens text, hides notebook lines"
        }
    }

    var symbol: String {
        switch self {
        case .original:  return "photo"
        case .grayscale: return "circle.lefthalf.filled"
        case .document:  return "doc.text"
        case .darken:    return "doc.text.below.ecg"
        }
    }
}

enum Processing {
    static let context = CIContext(options: nil)

    static func apply(_ filter: CleanupFilter, to image: UIImage) -> UIImage {
        if filter == .original { return image }
        guard let cg = image.cgImage else { return image }
        let input = CIImage(cgImage: cg)
        var output: CIImage = input

        switch filter {
        case .original:
            output = input
        case .grayscale:
            let mono = CIFilter.photoEffectMono()
            mono.inputImage = input
            output = mono.outputImage ?? input
        case .document:
            let controls = CIFilter.colorControls()
            controls.inputImage = input
            controls.saturation = 0
            controls.contrast = 1.65
            controls.brightness = 0.06
            output = controls.outputImage ?? input
        case .darken:
            let controls = CIFilter.colorControls()
            controls.inputImage = input
            controls.saturation = 0
            controls.contrast = 2.15
            controls.brightness = 0.16
            output = controls.outputImage ?? input
        }

        guard let result = context.createCGImage(output, from: input.extent) else { return image }
        return UIImage(cgImage: result, scale: image.scale, orientation: image.imageOrientation)
    }

    // Multi-page PDF written to a temp file; returns its URL.
    static func makePDF(_ images: [UIImage], name: String) -> URL? {
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, .zero, nil)
        for image in images {
            let bounds = CGRect(origin: .zero, size: image.size)
            UIGraphicsBeginPDFPageWithInfo(bounds, nil)
            image.draw(in: bounds)
        }
        UIGraphicsEndPDFContext()
        return writeTemp(data as Data, name: "\(name).pdf")
    }

    // One JPEG per page; returns their temp URLs.
    static func makeJPEGs(_ images: [UIImage], name: String) -> [URL] {
        var urls: [URL] = []
        for (index, image) in images.enumerated() {
            guard let data = image.jpegData(compressionQuality: 0.85) else { continue }
            let suffix = images.count > 1 ? "-\(index + 1)" : ""
            if let url = writeTemp(data, name: "\(name)\(suffix).jpg") { urls.append(url) }
        }
        return urls
    }

    static func writeTemp(_ data: Data, name: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    // Save page images to the photo library (Photos can't hold a PDF, so it gets images).
    static func saveToPhotos(_ images: [UIImage]) async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for image in images {
                    PHAssetChangeRequest.creationRequestForAsset(from: image)
                }
            }
            return true
        } catch {
            return false
        }
    }

    static func thumbnail(_ image: UIImage, maxDim: CGFloat) -> UIImage {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        let scale = min(maxDim / size.width, maxDim / size.height, 1)
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: target)
        return renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
    }

    static func fileStamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return "Scan_\(formatter.string(from: Date()))"
    }
}
