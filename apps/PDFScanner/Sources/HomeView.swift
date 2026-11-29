import SwiftUI

struct HomeView: View {
    @State private var showScanner = false
    @State private var pages: [ScanPage] = []
    @State private var goReview = false

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.brown.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 22) {
                        header
                        scanButton
                        featureCard
                        Text("Your scans never leave your phone.")
                            .font(.footnote)
                            .foregroundStyle(Theme.muted)
                            .padding(.top, 4)
                    }
                    .padding(20)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 7) {
                        Circle().fill(Theme.gold).frame(width: 8, height: 8)
                        Text("PDF Scanner").font(.headline).foregroundStyle(Theme.cream)
                    }
                }
            }
            .fullScreenCover(isPresented: $showScanner) {
                ScannerView(
                    onFinish: { images in
                        pages = images.map { ScanPage(original: $0) }
                        showScanner = false
                        if !pages.isEmpty { goReview = true }
                    },
                    onCancel: { showScanner = false }
                )
                .ignoresSafeArea()
            }
            .navigationDestination(isPresented: $goReview) {
                ReviewView(pages: pages)
            }
        }
    }

    private var header: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Theme.card)
                    .frame(width: 112, height: 112)
                Image(systemName: "doc.viewfinder")
                    .font(.system(size: 52, weight: .regular))
                    .foregroundStyle(Theme.gold)
            }
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Theme.line, lineWidth: 1))
            Text("Scan anything into a clean PDF")
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.cream)
            Text("Hold your iPhone over a page. Auto mode finds the edges and crops it for you.")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 10)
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
            .padding(.vertical, 17)
            .background(
                LinearGradient(colors: [Theme.gold2, Theme.gold],
                               startPoint: .top, endPoint: .bottom),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    private var featureCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            featureRow("bolt.badge.automatic", "Auto & Manual", "Auto-capture when steady, or tap the shutter yourself.")
            divider
            featureRow("crop", "Auto-crop", "Edges are detected and straightened for you.")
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
            Image(systemName: symbol)
                .font(.system(size: 17))
                .foregroundStyle(Theme.gold)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.cream)
                Text(detail).font(.caption).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}
