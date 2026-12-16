import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// The first screen of the Compress tool: choose videos, and what was compressed before.
struct CompressStartView: View {
    let close: () -> Void
    @EnvironmentObject private var model: CompressModel
    @ObservedObject private var history = CompressHistory.shared
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showFiles = false
    @State private var showFormats = false
    @State private var showSamples = false
    @State private var dropTargeted = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MT.Space.l) {
                MTHeader(title: "Compress", subtitle: "Make videos small enough to send. It all happens on your device.")
                actions
                if !model.items.isEmpty { chosen }
                if history.totalSavedBytes > 0 { savedCard }
                if history.entries.isEmpty { howItWorks } else { recent }
                formats
            }
            .padding(.horizontal, MT.Space.m)
            .padding(.vertical, MT.Space.m)
            .readableWidth()
        }
        .toolScreen()
        .toolbar { ToolCloseItem(close: close) }
        .onDrop(of: [UTType.item], isTargeted: $dropTargeted) { providers in handleDrop(providers) }
        .overlay { if dropTargeted { dropHint } }
        .overlay {
            if model.isLoading {
                ProgressView("Opening video…")
                    .tint(MT.Palette.iris)
                    .padding(MT.Space.l)
                    .mtGlass(radius: MT.Radius.tile)
            }
        }
        .sheet(isPresented: $showFormats) { NavigationStack { FormatsGuideView(isSheet: true) }.preferredColorScheme(.dark) }
        .sheet(isPresented: $showSamples) {
            CompressSamplesSheet { url in
                Task { await model.add(urls: [url]) }
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: CompressFormats.pickerTypes, allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task {
                let copies = urls.compactMap { try? ToolImport.copy($0) }
                await model.add(urls: copies)
                if copies.isEmpty { model.loadMessage = "The chosen files couldn't be read. Try again from the Files app." }
            }
        }
        .onChangeCompat(of: pickerItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            let items = newItems
            pickerItems = []
            Task { await load(items) }
        }
        .alert("Some videos weren't added", isPresented: Binding(get: { model.loadMessage != nil }, set: { if !$0 { model.loadMessage = nil } })) {
            Button("OK", role: .cancel) { model.loadMessage = nil }
        } message: {
            Text(model.loadMessage ?? "")
        }
    }

    private var actions: some View {
        VStack(spacing: MT.Space.s) {
            PhotosPicker(selection: $pickerItems, maxSelectionCount: CompressModel.maxItems, matching: .videos, preferredItemEncoding: .current) {
                Label("Choose videos", systemImage: "photo.on.rectangle.angled")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.mtPrimaryWide)
            .accessibilityIdentifier("chooseVideos")

            Button { showFiles = true } label: { Label("Import from Files", systemImage: "folder") }
                .buttonStyle(.mtSecondaryWide)
                .accessibilityIdentifier("importFiles")

            if !CompressSamplesSheet.samples().isEmpty {
                Button("Try a sample video") { showSamples = true }
                    .buttonStyle(.mtQuiet)
                    .accessibilityIdentifier("trySample")
            }
        }
    }

    /// Videos already chosen (after going back from the settings screen).
    private var chosen: some View {
        Button { model.path = [.setup] } label: {
            MTRow(title: model.items.count == 1 ? "Continue with 1 video" : "Continue with \(model.items.count) videos", symbol: "slider.horizontal.3")
                .padding(.horizontal, MT.Space.m)
                .mtCard(radius: MT.Radius.tile)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("continueCompress")
    }

    private var savedCard: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Space saved so far").font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
            Text(ToolFormat.bytes(history.totalSavedBytes)).mtDisplay(30)
        }
        .toolCard()
        .accessibilityElement(children: .combine)
    }

    private var howItWorks: some View {
        VStack(alignment: .leading, spacing: MT.Space.s) {
            MTSectionTitle(text: "How it works")
            Text("Choose up to \(CompressModel.maxItems) videos, then pick where they are going or set your own size. Each result is a new MP4; your originals stay as they are.")
                .font(MT.Font.callout)
                .foregroundStyle(MT.Palette.mist)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var recent: some View {
        let shown = Array(history.entries.prefix(5))
        return VStack(alignment: .leading, spacing: MT.Space.s) {
            MTSectionTitle(text: "Recent")
            VStack(spacing: 0) {
                MTHairline()
                ForEach(shown) { entry in
                    HStack(spacing: MT.Space.m) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.name).font(MT.Font.label).foregroundStyle(MT.Palette.pearl).lineLimit(1).truncationMode(.middle)
                            Text("\(ToolFormat.bytes(entry.originalBytes)) to \(ToolFormat.bytes(entry.outputBytes))")
                                .font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
                        }
                        Spacer(minLength: 8)
                        Text("\(SizeEstimator.savedPercent(original: entry.originalBytes, now: entry.outputBytes)) % smaller")
                            .font(MT.Font.readout).foregroundStyle(MT.Palette.success)
                    }
                    .padding(.vertical, MT.Space.s)
                    .accessibilityElement(children: .combine)
                    MTHairline()
                }
            }
        }
    }

    private var formats: some View {
        Button { showFormats = true } label: {
            MTRow(title: "Formats guide", symbol: "list.bullet.rectangle")
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("formatsRow")
    }

    private var dropHint: some View {
        RoundedRectangle(cornerRadius: MT.Radius.panel, style: .continuous)
            .strokeBorder(MT.Palette.iris, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            .background(MT.Palette.ink.opacity(0.85), in: RoundedRectangle(cornerRadius: MT.Radius.panel, style: .continuous))
            .overlay(Text("Drop videos to compress").mtTitle(22))
            .padding(MT.Space.m)
            .allowsHitTesting(false)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        ToolImport.handleDrop(Array(providers.prefix(CompressModel.maxItems))) { url in
            guard let url else {
                model.loadMessage = "The dropped item couldn't be opened as a video."
                return
            }
            Task { await model.add(urls: [url]) }
        }
    }

    private func load(_ items: [PhotosPickerItem]) async {
        model.isLoading = true
        var urls: [URL] = []
        for item in items {
            if let movie = try? await item.loadTransferable(type: ToolMovie.self) { urls.append(movie.url) }
        }
        model.isLoading = false
        let message = ToolImport.photosFailureMessage(failed: items.count - urls.count, of: items.count)
        await model.add(urls: urls)
        if let message { model.loadMessage = message }
    }
}

/// The sample videos built into Montara, so the compressor can be tried without a video of your own.
struct CompressSamplesSheet: View {
    var onPick: (URL) -> Void
    @Environment(\.dismiss) private var dismiss

    static func samples() -> [(title: String, url: URL)] {
        SampleProject.manifest().videos.compactMap { item in
            SampleProject.url(for: item.file).map { (item.title, $0) }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: MT.Space.m) {
                    VStack(spacing: 0) {
                        MTHairline()
                        ForEach(Self.samples(), id: \.url) { sample in
                            CompressSampleRow(title: sample.title, url: sample.url) {
                                if let copy = try? ToolImport.copy(sample.url) { onPick(copy) }
                                dismiss()
                            }
                            MTHairline()
                        }
                    }
                    Text("Sample footage from Pexels, used under the Pexels License.")
                        .font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(MT.Space.m)
                .readableWidth()
            }
            .toolScreen()
            .navigationTitle("Sample videos")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(MT.Palette.iris)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct CompressSampleRow: View {
    let title: String
    let url: URL
    let action: () -> Void
    @State private var thumbnail: UIImage?
    @State private var facts = ""

    var body: some View {
        Button(action: action) {
            HStack(spacing: MT.Space.m) {
                ToolThumbnail(image: thumbnail, width: 88, height: 60)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(MT.Font.headline).foregroundStyle(MT.Palette.pearl)
                    if !facts.isEmpty { Text(facts).font(MT.Font.caption).foregroundStyle(MT.Palette.mist) }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, MT.Space.s)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("sample-\(url.lastPathComponent)")
        .task {
            guard let info = try? await CompressProbe.load(url: url) else { return }
            facts = "\(info.shortLabel), \(ToolFormat.duration(info.duration)), \(ToolFormat.bytes(info.fileSize))"
            thumbnail = await CompressThumbnailer.image(for: info, at: min(1, info.duration / 2), maxDimension: 320)
        }
    }
}
