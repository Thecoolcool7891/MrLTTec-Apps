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
            Theme.brown.ignoresSafeArea()
            VStack(spacing: 0) {
                previewArea
                if pages.count > 1 { pageStrip }
                controls
            }
            if saving { savingOverlay }
            if showSuccess { successOverlay }
        }
        .navigationTitle("MrLTTec Scan")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.panel, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if pages.count > 1 {
                    Button(role: .destructive) { deleteCurrentPage() } label: {
                        Image(systemName: "trash")
                    }
                    .tint(Theme.gold)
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
                        .resizable()
                        .scaledToFit()
                        .padding(16)
                        .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            Text(pages.count > 1 ? "Page \(min(pageIndex + 1, pages.count)) of \(pages.count)" : "1 page")
                .font(.caption).foregroundStyle(Theme.muted)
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
                            .stroke(i == pageIndex ? Theme.gold : Theme.line, lineWidth: i == pageIndex ? 2 : 1))
                        .onTapGesture { withAnimation { pageIndex = i } }
                }
            }
            .padding(.horizontal, 18)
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
                .padding(.horizontal, 18)
            }
            VStack(spacing: 12) {
                HStack {
                    Text("Save as").font(.subheadline).foregroundStyle(Theme.muted)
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
            .padding(.horizontal, 18)
            .padding(.bottom, 14)
        }
        .padding(.top, 14)
        .background(Theme.panel.ignoresSafeArea(edges: .bottom))
    }

    private func filterChip(_ item: CleanupFilter) -> some View {
        let active = item == filter
        return Button { filter = item } label: {
            VStack(spacing: 6) {
                Group {
                    if let thumb = chipThumbs[item.rawValue] {
                        Image(uiImage: thumb).resizable().scaledToFill()
                    } else {
                        Image(systemName: item.symbol).font(.system(size: 18)).foregroundStyle(Theme.muted)
                    }
                }
                .frame(width: 58, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(active ? Theme.gold : Theme.line, lineWidth: active ? 2 : 1))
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
            .frame(maxWidth: .infinity).padding(.vertical, 14)
            .background(filled ? AnyShapeStyle(Theme.gold) : AnyShapeStyle(Theme.card),
                       in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(filled ? Color.clear : Theme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var savingOverlay: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            ProgressView().tint(Theme.gold).scaleEffect(1.4)
        }
    }

    private var successOverlay: some View {
        ZStack {
            Color.black.opacity(0.65).ignoresSafeArea()
            VStack(spacing: 18) {
                Image("Logo").resizable().scaledToFit().frame(height: 74)
                    .padding(14).background(Theme.cream, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                ZStack {
                    Circle().fill(Color(red: 0x5f/255.0, green: 0xb8/255.0, blue: 0x78/255.0)).frame(width: 60, height: 60)
                    Image(systemName: "checkmark").font(.system(size: 28, weight: .bold)).foregroundStyle(.white)
                }
                Text(successText).font(.headline).foregroundStyle(Theme.cream).multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    Button { showSuccess = false } label: {
                        Text("Done").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.cream)
                            .frame(maxWidth: .infinity).padding(.vertical, 13)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(Theme.line, lineWidth: 1))
                    }.buttonStyle(.plain)
                    Button { dismiss() } label: {
                        Text("Scan another").font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color(red: 0x1a/255.0, green: 0x12/255.0, blue: 0x06/255.0))
                            .frame(maxWidth: .infinity).padding(.vertical, 13)
                            .background(Theme.gold, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }.buttonStyle(.plain)
                }
            }
            .padding(24)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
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
        withAnimation { showSuccess = true }
    }
}
