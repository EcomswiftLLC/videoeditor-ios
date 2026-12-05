import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// New project: pick a ratio and a name, then add videos and photos from Photos or Files. The project is created,
/// the media copied in, and the editor opens.
struct NewProjectSheet: View {
    @EnvironmentObject private var library: ProjectLibrary
    @Environment(\.dismiss) private var dismiss
    let onCreated: (Project) -> Void

    @State private var aspect: AspectRatio = .portrait9x16
    @State private var name = ""
    @State private var items: [PhotosPickerItem] = []
    @State private var showFiles = false
    @State private var importing = false
    @State private var failures: [String] = []
    @State private var created: Project?
    @FocusState private var nameFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: MT.Space.l) {
                    MTHeader(title: "New project", subtitle: "Choose a shape for your video. You can change it later in Canvas.", size: 28)
                        .padding(.top, MT.Space.s)
                    ratioSection
                    nameSection
                    if importing {
                        HStack(spacing: MT.Space.m) {
                            ProgressView().tint(MT.Palette.iris)
                            Text("Copying your clips into the project. Large videos take a moment.")
                                .font(MT.Font.callout)
                                .foregroundStyle(MT.Palette.pearl)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(MT.Space.m)
                        .mtCard(radius: MT.Radius.tile)
                    } else if !failures.isEmpty {
                        failureCard
                    }
                    addSection
                }
                .padding(.horizontal, MT.Space.m)
                .padding(.bottom, MT.Space.xl)
                .readableWidth(MT.Layout.narrow)
            }
            .mtScreen()
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { cancel() }
                        .foregroundStyle(MT.Palette.iris)
                        .disabled(importing)
                }
            }
        }
        .interactiveDismissDisabled(importing)
        .preferredColorScheme(.dark)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .onChangeCompat(of: items) { _, picked in
            guard !picked.isEmpty else { return }
            run { project in await MediaImporter.importPickerItems(picked, into: project.id, store: library.store) }
            items = []
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.movie, .image], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            run { project in await MediaImporter.importFiles(urls, into: project.id, store: library.store) }
        }
    }

    private var ratioSection: some View {
        PanelSection(title: "Ratio") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 6)], spacing: 6) {
                ForEach(AspectRatio.allCases) { a in
                    AspectRow(aspect: a, selected: aspect == a) { aspect = a }
                }
            }
        }
    }

    private var nameSection: some View {
        PanelSection(title: "Name") {
            TextField("", text: $name, prompt: Text("Optional").foregroundColor(MT.Palette.mist))
                .font(MT.Font.body)
                .foregroundStyle(MT.Palette.pearl)
                .padding(.horizontal, 14)
                .frame(minHeight: 50)
                .background(MT.Palette.deep, in: RoundedRectangle(cornerRadius: MT.Radius.control, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: MT.Radius.control, style: .continuous).strokeBorder(nameFocused ? MT.Palette.iris : MT.Palette.line, lineWidth: 1))
                .focused($nameFocused)
                .submitLabel(.done)
                .accessibilityLabel(Text("Project name"))
            Text("Leave it empty to name the project by today's date.")
                .font(MT.Font.caption)
                .foregroundStyle(MT.Palette.mist)
        }
    }

    private var addSection: some View {
        PanelSection(title: "Add videos and photos") {
            PhotosPicker(selection: $items, maxSelectionCount: nil, selectionBehavior: .ordered, matching: .any(of: [.videos, .images]), preferredItemEncoding: .current) {
                Label("Choose from Photos", systemImage: "photo.on.rectangle")
            }
            .buttonStyle(.mtPrimaryWide)
            .disabled(importing)
            Button {
                showFiles = true
            } label: {
                Label("Choose from Files", systemImage: "folder")
            }
            .buttonStyle(.mtSecondaryWide)
            .disabled(importing)
            Button("Start with an empty timeline") { startEmpty() }
                .buttonStyle(.mtQuiet)
                .frame(maxWidth: .infinity)
                .disabled(importing)
            Text("Montara copies what you choose into the project, so the originals stay untouched. Everything stays on this device.")
                .font(MT.Font.caption)
                .foregroundStyle(MT.Palette.mist)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var failureCard: some View {
        VStack(alignment: .leading, spacing: MT.Space.s) {
            Text(created == nil ? "Nothing could be added" : "Some files were skipped")
                .font(MT.Font.headline)
                .foregroundStyle(MT.Palette.pearl)
            ForEach(failures, id: \.self) { line in
                Text(line).font(MT.Font.callout).foregroundStyle(MT.Palette.mist).fixedSize(horizontal: false, vertical: true)
            }
            if let created {
                Button("Open the project") { onCreated(created) }.buttonStyle(.mtPrimaryWide)
            } else {
                Text("Try other files, or start with an empty timeline.").font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
            }
        }
        .padding(MT.Space.m)
        .mtCard(radius: MT.Radius.tile)
    }

    private func makeProject() throws -> Project {
        if let created { return created }
        let p = try library.create(name: name, aspect: aspect)
        created = p
        return p
    }

    private func startEmpty() {
        do {
            onCreated(try makeProject())
        } catch {
            failures = [MTEngineError.describe(error)]
        }
    }

    private func run(_ work: @escaping (Project) async -> MediaImportResult) {
        let project: Project
        do {
            project = try makeProject()
        } catch {
            failures = [MTEngineError.describe(error)]
            return
        }
        importing = true
        failures = []
        Task {
            let result = await work(project)
            var p = (try? library.load(project.id)) ?? project
            p.media.append(contentsOf: result.assets)
            let clips = result.assets.filter(\.isVisual).map { p.makeClip(for: $0) }
            p.appendMain(clips)
            library.save(p)
            created = p
            importing = false
            failures = result.failures
            if result.failures.isEmpty && !clips.isEmpty {
                onCreated(p)
            } else if clips.isEmpty && result.failures.isEmpty {
                failures = ["No videos or photos were added."]
            }
        }
    }

    private func cancel() {
        // An empty project made for a failed import is not kept.
        if let created, created.mainTrack.isEmpty, created.media.isEmpty { library.delete(created.id) }
        dismiss()
    }
}
