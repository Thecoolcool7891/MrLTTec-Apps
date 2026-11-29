import SwiftUI

enum ExportFormat: String, CaseIterable, Identifiable {
    case pdf = "PDF"
    case jpeg = "JPEG"
    var id: String { rawValue }
}

struct ReviewView: View {
    let pages: [ScanPage]

    @Environment(\.dismiss) private var dismiss
    @State private var filter: CleanupFilter = .original
    @State private var format: ExportFormat = .pdf
    @State private var preview: [UIImage] = []
    @State private var pageIndex = 0

    @State private var exportURLs: [URL] = []
    @State private var showExporter = false
    @State private var saving = false
    @State private var result: String?

    var body: some View {
        ZStack {
            Theme.brown.ignoresSafeArea()
            VStack(spacing: 0) {
                previewArea
                controls
            }
            if saving { savingOverlay }
        }
        .navigationTitle("Clean up")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.panel, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .onAppear(perform: regen)
        .onChange(of: filter) { _, _ in regen() }
        .sheet(isPresented: $showExporter) {
            FileExporterView(urls: exportURLs) {
                showExporter = false
                result = "Saved to Files."
            }
            .ignoresSafeArea()
        }
        .alert("Done", isPresented: Binding(get: { result != nil },
                                            set: { if !$0 { result = nil } })) {
            Button("Scan another") { dismiss() }
            Button("OK", role: .cancel) { }
        } message: {
            Text(result ?? "")
        }
    }

    // MARK: preview

    private var previewArea: some View {
        VStack(spacing: 8) {
            TabView(selection: $pageIndex) {
                ForEach(preview.indices, id: \.self) { i in
                    Image(uiImage: preview[i])
                        .resizable()
                        .scaledToFit()
                        .padding(14)
                        .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            if pages.count > 1 {
                Text("Page \(min(pageIndex + 1, pages.count)) of \(pages.count)")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: controls

    private var controls: some View {
        VStack(spacing: 16) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(CleanupFilter.allCases) { item in
                        filterChip(item)
                    }
                }
                .padding(.horizontal, 18)
            }

            VStack(spacing: 12) {
                HStack {
                    Text("Save as").font(.subheadline).foregroundStyle(Theme.muted)
                    Spacer()
                    Picker("Format", selection: $format) {
                        ForEach(ExportFormat.allCases) { f in Text(f.rawValue).tag(f) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 150)
                }

                HStack(spacing: 12) {
                    saveButton("Save to Photos", "photo.on.rectangle", filled: false) {
                        saveToPhotos()
                    }
                    saveButton("Save to Files", "folder", filled: true) {
                        saveToFiles()
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 14)
        }
        .padding(.top, 14)
        .background(Theme.panel.ignoresSafeArea(edges: .bottom))
    }

    private func filterChip(_ item: CleanupFilter) -> some View {
        let active = item == filter
        return Button {
            filter = item
        } label: {
            VStack(spacing: 6) {
                Image(systemName: item.symbol)
                    .font(.system(size: 20))
                    .frame(width: 58, height: 58)
                    .background(active ? Theme.gold.opacity(0.18) : Theme.card,
                               in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(active ? Theme.gold : Theme.line, lineWidth: active ? 2 : 1))
                    .foregroundStyle(active ? Theme.gold : Theme.muted)
                Text(item.rawValue)
                    .font(.caption2.weight(active ? .semibold : .regular))
                    .foregroundStyle(active ? Theme.cream : Theme.muted)
            }
            .frame(width: 84)
        }
        .buttonStyle(.plain)
    }

    private func saveButton(_ title: String, _ symbol: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(filled ? Color(red: 0x1a/255.0, green: 0x12/255.0, blue: 0x06/255.0) : Theme.cream)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(filled ? AnyShapeStyle(Theme.gold) : AnyShapeStyle(Theme.card),
                       in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(filled ? Color.clear : Theme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var savingOverlay: some View {
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea()
            ProgressView().tint(Theme.gold).scaleEffect(1.4)
        }
    }

    // MARK: actions

    private func regen() {
        preview = pages.map { Processing.apply(filter, to: $0.original) }
    }

    private func saveToFiles() {
        let name = Processing.fileStamp()
        var urls: [URL] = []
        if format == .pdf {
            if let url = Processing.makePDF(preview, name: name) { urls = [url] }
        } else {
            urls = Processing.makeJPEGs(preview, name: name)
        }
        if urls.isEmpty {
            result = "Couldn't prepare the file."
            return
        }
        exportURLs = urls
        showExporter = true
    }

    private func saveToPhotos() {
        saving = true
        let images = preview
        Task {
            let ok = await Processing.saveToPhotos(images)
            saving = false
            result = ok ? "Saved \(images.count) page\(images.count == 1 ? "" : "s") to Photos."
                        : "Couldn't save to Photos. Check photo permission in Settings."
        }
    }
}
