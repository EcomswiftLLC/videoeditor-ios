import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// The three sample files built into Montara, in three different formats, so the converter can be tried without a file.
/// Made by tools/make_convert_samples.py from FFmpeg's built-in generators (no third-party footage or sound).
struct ConvertSample: Identifiable {
    let id: String
    let title: String
    let fileName: String
    let ext: String
    let caption: String

    static let all: [ConvertSample] = [
        ConvertSample(id: "sweep", title: "Color sweep", fileName: "Colour-sweep", ext: "mp4", caption: "MP4, H.264"),
        ConvertSample(id: "fractal", title: "Fractal zoom", fileName: "Fractal-zoom", ext: "mkv", caption: "MKV, H.264"),
        ConvertSample(id: "rings", title: "Soft rings", fileName: "Soft-rings", ext: "avi", caption: "AVI, MPEG-4")
    ]

    var bundleURL: URL? { Bundle.main.url(forResource: fileName, withExtension: ext) }

    /// A copy in the temporary folder, named like a file the person might have.
    func importCopy() -> URL? {
        guard let bundleURL else { return nil }
        return try? ToolImport.copy(bundleURL, name: "\(title).\(ext)")
    }
}

/// The first screen of the Convert tool: choose files, or start from a common conversion.
struct ConvertStartView: View {
    @Binding var path: [ConvertScreen]
    let close: () -> Void

    @EnvironmentObject private var queue: ConversionQueue
    @State private var filesShown = false
    @State private var photosShown = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var dropTargeted = false
    /// Tile width that follows the text size.
    @ScaledMetric(relativeTo: .body) private var tileWidth: CGFloat = 150
    @State private var errorMessage: String?
    /// What a "common conversions" tile asked for, applied once files are picked.
    @State private var pendingFormat: OutputFormat?

    private static let common: [(title: String, detail: String, to: OutputFormat, symbol: String)] = [
        ("MKV to MP4", "No quality loss when the codecs fit", .mp4, "arrow.triangle.2.circlepath"),
        ("Video to MP3", "Keep only the sound", .mp3, "waveform"),
        ("Video to GIF", "A looping picture", .gif, "photo.on.rectangle.angled"),
        ("MOV to MP4", "Plays almost everywhere", .mp4, "play.rectangle"),
        ("WebM to MP4", "Plays on iPhone and iPad", .mp4, "globe"),
        ("Video to AVI", "For older computers", .avi, "pc")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MT.Space.l) {
                MTHeader(title: "Convert", subtitle: "Change the format of video, audio and GIF files. It all happens on your device.")
                actions
                if !queue.items.isEmpty { chosen }
                // The samples sit right under the buttons, so they are on screen without scrolling on every iPhone and iPad.
                samples
                conversions
                formats
            }
            .padding(.horizontal, MT.Space.m)
            .padding(.vertical, MT.Space.m)
            .readableWidth()
        }
        .toolScreen()
        .toolbar { ToolCloseItem(close: close) }
        .overlay { if dropTargeted { dropHint } }
        .fileImporter(isPresented: $filesShown, allowedContentTypes: InputFormats.contentTypes, allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                queue.add(urls: urls, scoped: true)
                openSetup()
            }
        }
        .photosPicker(isPresented: $photosShown, selection: $photoItems, maxSelectionCount: nil, matching: .videos)
        .onChangeCompat(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            let chosen = items
            photoItems = []
            Task { await load(chosen) }
        }
        .onDrop(of: [UTType.item], isTargeted: $dropTargeted) { providers in
            ToolImport.handleDrop(providers) { url in
                guard let url else {
                    errorMessage = "A dropped item couldn't be opened. Try adding it with Choose files."
                    return
                }
                queue.addLocal(url: url, displayName: url.lastPathComponent)
                openSetup()
            }
        }
        .alert("Can't add that", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var actions: some View {
        VStack(spacing: MT.Space.s) {
            Button { filesShown = true } label: { Label("Choose files", systemImage: "folder") }
                .buttonStyle(.mtPrimaryWide)
                .accessibilityIdentifier("chooseFiles")
            Button { photosShown = true } label: { Label("Choose from Photos", systemImage: "photo.on.rectangle") }
                .buttonStyle(.mtSecondaryWide)
                .accessibilityIdentifier("choosePhotos")
        }
    }

    private var chosen: some View {
        Button { openSetup() } label: {
            MTRow(title: queue.items.count == 1 ? "Continue with 1 file" : "Continue with \(queue.items.count) files", symbol: "slider.horizontal.3")
                .padding(.horizontal, MT.Space.m)
                .mtCard(radius: MT.Radius.tile)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("continueConvert")
    }

    private var conversions: some View {
        VStack(alignment: .leading, spacing: MT.Space.s) {
            MTSectionTitle(text: "Common conversions")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: min(tileWidth, 320)), spacing: MT.Space.s)], spacing: MT.Space.s) {
                ForEach(Self.common, id: \.title) { item in
                    ToolTile(title: item.title, detail: item.detail, symbol: item.symbol, selected: false) {
                        pendingFormat = item.to
                        filesShown = true
                    }
                }
            }
        }
    }

    private var samples: some View {
        VStack(alignment: .leading, spacing: MT.Space.s) {
            MTSectionTitle(text: "Try a sample file")
            MTChipFlow {
                ForEach(ConvertSample.all) { sample in
                    MTChip(title: "\(sample.title) (\(sample.ext.uppercased()))", selected: false) {
                        guard let url = sample.importCopy() else {
                            errorMessage = "The sample file couldn't be opened."
                            return
                        }
                        queue.addLocal(url: url, displayName: url.lastPathComponent)
                        openSetup()
                    }
                    .accessibilityHint(Text(sample.caption))
                    .accessibilityIdentifier("sample-\(sample.id)")
                }
            }
        }
    }

    private var formats: some View {
        VStack(alignment: .leading, spacing: MT.Space.s) {
            Button { path.append(.guide) } label: {
                MTRow(title: "Formats guide", symbol: "list.bullet.rectangle")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("formatsRow")
            PanelNote(text: "Files protected by DRM, such as rented or streamed films, can't be converted.")
        }
    }

    private var dropHint: some View {
        RoundedRectangle(cornerRadius: MT.Radius.panel, style: .continuous)
            .strokeBorder(MT.Palette.iris, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            .background(MT.Palette.ink.opacity(0.85), in: RoundedRectangle(cornerRadius: MT.Radius.panel, style: .continuous))
            .overlay(Text("Drop files to convert").mtTitle(22))
            .padding(MT.Space.m)
            .allowsHitTesting(false)
    }

    private func load(_ items: [PhotosPickerItem]) async {
        var loaded = 0
        for item in items {
            if let movie = try? await item.loadTransferable(type: ToolMovie.self) {
                queue.addLocal(url: movie.url, displayName: movie.url.lastPathComponent)
                loaded += 1
            }
        }
        openSetup()
        if let message = ToolImport.photosFailureMessage(failed: items.count - loaded, of: items.count) { errorMessage = message }
    }

    private func openSetup() {
        if let format = pendingFormat {
            var spec = queue.spec
            spec.format = format
            spec.videoCodec = nil
            spec.audioCodec = nil
            spec.audioBitrateKbps = nil
            queue.spec = spec
            pendingFormat = nil
        }
        queue.refreshPlans()
        if !queue.items.isEmpty && path.isEmpty { path.append(.setup) }
    }
}
