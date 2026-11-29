import SwiftUI
import PhotosUI

struct HomeView: View {
    @State private var showScanner = false
    @State private var pages: [ScanPage] = []
    @State private var goReview = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var importing = false

    var body: some View {
        NavigationStack {
            ZStack {
                Tan.bg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        header
                        scanButton
                        importButton
                        featureCard
                        footer
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
                if importing { loadingOverlay }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("MrLTTec").font(.headline.weight(.heavy)).foregroundStyle(Tan.text).tracking(0.5)
                }
            }
            .toolbarBackground(Tan.bg, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .fullScreenCover(isPresented: $showScanner) {
                CameraScannerView(
                    onFinish: { images in showScanner = false; present(images) },
                    onCancel: { showScanner = false }
                )
            }
            .navigationDestination(isPresented: $goReview) {
                ReviewView(initialPages: pages)
            }
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                loadPhotos(items)
            }
        }
    }

    private func present(_ images: [UIImage]) {
        pages = images.map { ScanPage(original: $0) }
        if !pages.isEmpty { goReview = true }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) {
        importing = true
        Task {
            var imgs: [UIImage] = []
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let img = UIImage(data: data) {
                    imgs.append(img)
                }
            }
            photoItems = []
            importing = false
            present(imgs)
        }
    }

    // MARK: pieces

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("PDF SCANNER").font(.system(size: 13, weight: .semibold)).tracking(1).foregroundStyle(Tan.brown)
            Text("Scan").font(.system(size: 34, weight: .bold)).foregroundStyle(Tan.text)
            Text("Point at a page — it finds the edges, crops, and cleans it into a PDF.")
                .font(.subheadline).foregroundStyle(Tan.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 6)
    }

    private var scanButton: some View {
        Button { Haptic.tap(); showScanner = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "camera.viewfinder").font(.title3.weight(.semibold))
                Text("Scan Document").font(.title3.weight(.semibold))
            }
            .foregroundStyle(Tan.card)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .background(Tan.brown, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var importButton: some View {
        PhotosPicker(selection: $photoItems, maxSelectionCount: 10, matching: .images) {
            HStack(spacing: 10) {
                Image(systemName: "photo.on.rectangle.angled").font(.headline)
                Text("Import from Photos").font(.headline)
            }
            .foregroundStyle(Tan.text)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(Tan.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Tan.line, lineWidth: 0.5))
        }
    }

    private var featureCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            featureRow("bolt.badge.automatic", "Auto & Manual", "Auto-capture when steady, or tap the shutter.")
            divider
            featureRow("crop", "Auto-crop", "Edges detected and straightened for you.")
            divider
            featureRow("slider.horizontal.3", "Clean-up filters", "Original, Grayscale, B&W, or Darken + hide lines.")
            divider
            featureRow("square.and.arrow.down", "Save your way", "To Photos, or to Files as a PDF or JPEG.")
        }
        .tanCard(padding: 16)
    }

    private var divider: some View {
        Rectangle().fill(Tan.line).frame(height: 0.5).padding(.vertical, 12)
    }

    private func featureRow(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 13) {
            IconBox(symbol: symbol, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Tan.text)
                Text(detail).font(.caption).foregroundStyle(Tan.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private var footer: some View {
        VStack(spacing: 3) {
            Text("MrLTTec IT Services").font(.footnote.weight(.semibold)).foregroundStyle(Tan.brown)
            Text("Your scans never leave your phone · EST. 2025")
                .font(.caption2).foregroundStyle(Tan.faint)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }

    private var loadingOverlay: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
            ProgressView().tint(Tan.brown).scaleEffect(1.4)
        }
    }
}

struct IconBox: View {
    let symbol: String
    var size: CGFloat = 34
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5))
            .foregroundStyle(Tan.iconFg)
            .frame(width: size, height: size)
            .background(Tan.chip, in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
    }
}
