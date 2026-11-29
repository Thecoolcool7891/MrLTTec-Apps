import SwiftUI

enum ExportFormat: String, CaseIterable, Identifiable {
    case pdf = "PDF"
    case jpeg = "JPEG"
    var id: String { rawValue }
}

struct ReviewView: View {
    @State private var pages: [ScanPage]

    init(initialPages: [ScanPage]) {
        _pages = State(initialValue: initialPages)
    }

    @Environment(\.dismiss) private var dismiss
    @State private var filter: CleanupFilter = .original
    @State private var format: ExportFormat = .pdf
    @State private var preview: [UIImage] = []
    @State private var chipThumbs: [String: UIImage] = [:]
    @State private var pageIndex = 0

    @State private var exportURLs: [URL] = []
    @State private var showExporter = false
    @State private var saving = false
    @State private var showSuccess = false
    @State private var successText = ""

    var body: some View {
        ZStack {
            Tan.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                previewArea
                if pages.count > 1 { pageStrip }
                controls
            }
            if saving { savingOverlay }
            if showSuccess { successOverlay }
        }
        .navigationTitle("Clean up")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Tan.bg, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if pages.count > 1 {
                    Button(role: .destructive) { deleteCurrentPage() } label: {
                        Image(systemName: "trash")
                    }
                    .tint(Tan.brown)
                }
            }
        }
        .onAppear { regen(); regenChips() }
        .onChange(of: filter) { _, _ in regen() }
        .onChange(of: pageIndex) { _, _ in regenChips() }
        .sheet(isPresented: $showExporter) {
            FileExporterView(urls: exportURLs) {
                showExporter = false
                succeed("Saved to Files as \(format.rawValue).")
            }
            .ignoresSafeArea()
        }
    }

    // MARK: preview

    private var previewArea: some View {
        VStack(spacing: 8) {
            TabView(selection: $pageIndex) {
                ForEach(preview.indices, id: \.self) { i in
                    Image(uiImage: preview[i])
                        .resizable().scaledToFit()
                        .padding(14)
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                        .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            Text(pages.count > 1 ? "Page \(min(pageIndex + 1, pages.count)) of \(pages.count)" : "1 page")
                .font(.caption).foregroundStyle(Tan.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var pageStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(pages.indices, id: \.self) { i in
                    Image(uiImage: pages[i].original)
                        .resizable().scaledToFill()
                        .frame(width: 46, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(i == pageIndex ? Tan.brown : Tan.line, lineWidth: i == pageIndex ? 2 : 1))
                        .onTapGesture { Haptic.tap(); withAnimation { pageIndex = i } }
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 8)
    }

    // MARK: controls

    private var controls: some View {
        VStack(spacing: 15) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(CleanupFilter.allCases) { item in filterChip(item) }
                }
                .padding(.horizontal, 16)
            }
            VStack(spacing: 12) {
                HStack {
                    Text("Save as").font(.subheadline).foregroundStyle(Tan.muted)
                    Spacer()
                    Picker("Format", selection: $format) {
                        ForEach(ExportFormat.allCases) { f in Text(f.rawValue).tag(f) }
                    }
                    .pickerStyle(.segmented).frame(width: 150)
                }
                HStack(spacing: 12) {
                    saveButton("Save to Photos", "photo.on.rectangle", filled: false) { saveToPhotos() }
                    saveButton("Save to Files", "folder", filled: true) { saveToFiles() }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
        }
        .padding(.top, 14)
        .background(Tan.card.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(Tan.line).frame(height: 0.5) }
    }

    private func filterChip(_ item: CleanupFilter) -> some View {
        let active = item == filter
        return Button { Haptic.tap(); filter = item } label: {
            VStack(spacing: 6) {
                Group {
                    if let thumb = chipThumbs[item.rawValue] {
                        Image(uiImage: thumb).resizable().scaledToFill()
                    } else {
                        Image(systemName: item.symbol).font(.system(size: 18)).foregroundStyle(Tan.muted)
                    }
                }
                .frame(width: 58, height: 72)
                .background(Tan.bg)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(active ? Tan.brown : Tan.line, lineWidth: active ? 2 : 0.5))
                Text(item.rawValue)
                    .font(.caption2.weight(active ? .semibold : .regular))
                    .foregroundStyle(active ? Tan.text : Tan.muted)
            }
            .frame(width: 84)
        }
        .buttonStyle(.plain)
    }

    private func saveButton(_ title: String, _ symbol: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptic.tap(); action() } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(filled ? Tan.card : Tan.text)
            .frame(maxWidth: .infinity).padding(.vertical, 14)
            .background(filled ? AnyShapeStyle(Tan.brown) : AnyShapeStyle(Tan.bg),
                       in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(filled ? Color.clear : Tan.line, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    private var savingOverlay: some View {
        ZStack {
            Color.black.opacity(0.3).ignoresSafeArea()
            ProgressView().tint(Tan.brown).scaleEffect(1.4)
        }
    }

    private var successOverlay: some View {
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea()
            VStack(spacing: 18) {
                ZStack {
                    Circle().fill(Tan.green).frame(width: 64, height: 64)
                    Image(systemName: "checkmark").font(.system(size: 30, weight: .bold)).foregroundStyle(.white)
                }
                Text(successText).font(.headline).foregroundStyle(Tan.text).multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    Button { showSuccess = false } label: {
                        Text("Done").font(.subheadline.weight(.semibold)).foregroundStyle(Tan.text)
                            .frame(maxWidth: .infinity).padding(.vertical, 13)
                            .background(Tan.bg, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(Tan.line, lineWidth: 0.5))
                    }.buttonStyle(.plain)
                    Button { dismiss() } label: {
                        Text("Scan another").font(.subheadline.weight(.semibold)).foregroundStyle(Tan.card)
                            .frame(maxWidth: .infinity).padding(.vertical, 13)
                            .background(Tan.brown, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }.buttonStyle(.plain)
                }
            }
            .padding(24)
            .frame(maxWidth: 320)
            .background(Tan.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(32)
        }
    }

    // MARK: actions

    private func regen() {
        preview = pages.map { Processing.apply(filter, to: $0.original) }
    }

    private func regenChips() {
        guard pageIndex < pages.count else { return }
        let base = Processing.thumbnail(pages[pageIndex].original, maxDim: 220)
        var dict: [String: UIImage] = [:]
        for f in CleanupFilter.allCases { dict[f.rawValue] = Processing.apply(f, to: base) }
        chipThumbs = dict
    }

    private func deleteCurrentPage() {
        guard pages.count > 1, pageIndex < pages.count else { return }
        pages.remove(at: pageIndex)
        if pageIndex >= pages.count { pageIndex = pages.count - 1 }
        regen(); regenChips()
    }

    private func saveToFiles() {
        let name = Processing.fileStamp()
        var urls: [URL] = []
        if format == .pdf {
            if let url = Processing.makePDF(preview, name: name) { urls = [url] }
        } else {
            urls = Processing.makeJPEGs(preview, name: name)
        }
        if urls.isEmpty { succeed("Couldn't prepare the file."); return }
        exportURLs = urls
        showExporter = true
    }

    private func saveToPhotos() {
        saving = true
        let images = preview
        Task {
            let ok = await Processing.saveToPhotos(images)
            saving = false
            if ok {
                succeed("Saved \(images.count) page\(images.count == 1 ? "" : "s") to Photos.")
            } else {
                succeed("Couldn't save to Photos. Check photo permission in Settings.")
            }
        }
    }

    private func succeed(_ text: String) {
        successText = text
        Haptic.pop()
        withAnimation { showSuccess = true }
    }
}
