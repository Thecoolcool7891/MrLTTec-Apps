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
                LinearGradient(colors: [Theme.brown, Color(red: 0x20/255.0, green: 0x15/255.0, blue: 0x0b/255.0)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 20) {
                        brandHeader
                        scanButton
                        importButton
                        featureCard
                        footer
                    }
                    .padding(20)
                }
                if importing { loadingOverlay }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("MrLTTec").font(.headline.weight(.heavy)).foregroundStyle(Theme.cream)
                        .tracking(0.5)
                }
            }
            .fullScreenCover(isPresented: $showScanner) {
                ScannerView(
                    onFinish: { images in
                        showScanner = false
                        present(images)
                    },
                    onCancel: { showScanner = false }
                )
                .ignoresSafeArea()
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

    private var brandHeader: some View {
        VStack(spacing: 16) {
            Image("Logo")
                .resizable()
                .scaledToFit()
                .frame(height: 150)
                .padding(18)
                .frame(maxWidth: .infinity)
                .background(Theme.cream, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
                .shadow(color: .black.opacity(0.3), radius: 10, y: 6)
            VStack(spacing: 5) {
                Text("PDF Scanner")
                    .font(.system(.largeTitle, design: .rounded).weight(.bold))
                    .foregroundStyle(Theme.cream)
                Text("Turn any page into a clean PDF — the MrLTTec way.")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 6)
    }

    private var scanButton: some View {
        Button {
            showScanner = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "camera.viewfinder").font(.title3.weight(.semibold))
                Text("Scan Document").font(.title3.weight(.semibold))
            }
            .foregroundStyle(Color(red: 0x1a/255.0, green: 0x12/255.0, blue: 0x06/255.0))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .background(
                LinearGradient(colors: [Theme.gold2, Theme.gold], startPoint: .top, endPoint: .bottom),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .shadow(color: Theme.gold.opacity(0.4), radius: 10, y: 5)
        }
        .buttonStyle(.plain)
    }

    private var importButton: some View {
        PhotosPicker(selection: $photoItems, maxSelectionCount: 10, matching: .images) {
            HStack(spacing: 10) {
                Image(systemName: "photo.on.rectangle.angled").font(.headline)
                Text("Import from Photos").font(.headline)
            }
            .foregroundStyle(Theme.cream)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line, lineWidth: 1))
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
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line, lineWidth: 1))
    }

    private var divider: some View {
        Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 12)
    }

    private func featureRow(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(Theme.gold).frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.cream)
                Text(detail).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private var footer: some View {
        VStack(spacing: 3) {
            Text("MrLTTec IT Services").font(.footnote.weight(.semibold)).foregroundStyle(Theme.gold)
            Text("Your scans never leave your phone · EST. 2025")
                .font(.caption2).foregroundStyle(Theme.muted)
        }
        .padding(.top, 6)
    }

    private var loadingOverlay: some View {
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea()
            ProgressView().tint(Theme.gold).scaleEffect(1.4)
        }
    }
}
