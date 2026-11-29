import SwiftUI
import UIKit

/// The projects library: start a new project or the sample, open, rename, duplicate or delete projects.
/// The only screen with a banner ad, at the end of the scrolling content.
struct HomeView: View {
    @EnvironmentObject private var library: ProjectLibrary
    @State private var showNew = false
    @State private var showSettings = false
    @State private var openProject: Project?
    @State private var pendingOpen: Project?
    @State private var renaming: ProjectSummary?
    @State private var renameText = ""
    @State private var deleting: ProjectSummary?
    @State private var errorMessage: String?
    @State private var preparingSample = false

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: MT.Space.l) {
                    header
                    actions(wide: geo.size.width >= 600)
                    projectsSection(width: geo.size.width)
                    if !library.projects.isEmpty {
                        MTInlineBanner()
                    }
                }
                .padding(.horizontal, geo.size.width >= 600 ? MT.Space.xl : MT.Space.m)
                .padding(.bottom, MT.Space.l)
                .frame(maxWidth: 1100)
                .frame(maxWidth: .infinity)
            }
        }
        .mtScreen()
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .sheet(isPresented: $showNew, onDismiss: {
            if let p = pendingOpen {
                pendingOpen = nil
                openProject = p
            }
        }) {
            NewProjectSheet { project in
                pendingOpen = project
                showNew = false
            }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .fullScreenCover(item: $openProject) { project in
            EditorView(project: project, library: library) {
                openProject = nil
                library.reload()
            }
        }
        .alert("Rename project", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Rename") {
                if let r = renaming {
                    do { try library.rename(r.id, to: renameText) } catch { errorMessage = MTEngineError.describe(error) }
                }
                renaming = nil
            }
        }
        .confirmationDialog(deleting.map { "Delete “\($0.name)”?" } ?? "Delete project?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete project", role: .destructive) {
                if let d = deleting { library.delete(d.id) }
                deleting = nil
            }
        } message: {
            Text("The project and its copies of your clips are removed from this device. Your originals in Photos and Files stay.")
        }
        .alert("Something went wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: Header and actions

    private var header: some View {
        HStack(alignment: .center, spacing: MT.Space.s) {
            MontaraMark().frame(width: 34, height: 34)
            Text("Montara")
                .mtDisplay(32)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            MTIconButton(symbol: "gearshape", label: "Settings") { showSettings = true }
                .hoverEffect(.highlight)
        }
        .padding(.top, MT.Space.m)
    }

    private var sampleAvailable: Bool {
        #if DEBUG
        return true
        #else
        return SampleProject.isAvailable
        #endif
    }

    @ViewBuilder
    private func actions(wide: Bool) -> some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: MT.Space.s)) : AnyLayout(VStackLayout(spacing: MT.Space.s))
        layout {
            Button {
                showNew = true
            } label: {
                Label("New project", systemImage: "plus")
            }
            .buttonStyle(.mtPrimaryWide)
            .hoverEffect(.lift)
            if sampleAvailable {
                Button {
                    openSample()
                } label: {
                    if preparingSample {
                        HStack(spacing: MT.Space.s) {
                            ProgressView().tint(MT.Palette.pearl)
                            Text("Preparing the sample")
                        }
                    } else {
                        Label("Try the sample project", systemImage: "play.rectangle")
                    }
                }
                .buttonStyle(.mtSecondaryWide)
                .disabled(preparingSample)
                .hoverEffect(.lift)
            }
        }
        .frame(maxWidth: wide ? 640 : .infinity, alignment: .leading)
    }

    // MARK: Projects

    @ViewBuilder
    private func projectsSection(width: CGFloat) -> some View {
        if library.projects.isEmpty {
            emptyState
        } else {
            VStack(alignment: .leading, spacing: MT.Space.m) {
                HStack(alignment: .firstTextBaseline) {
                    MTSectionTitle(text: "Your projects")
                    Spacer()
                    Text(library.projects.count == 1 ? "1 project" : "\(library.projects.count) projects")
                        .font(MT.Font.callout)
                        .foregroundStyle(MT.Palette.mist)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: width >= 600 ? 200 : 150, maximum: 280), spacing: MT.Space.m)],
                          alignment: .leading, spacing: MT.Space.l) {
                    ForEach(library.projects) { summary in
                        ProjectCard(summary: summary,
                                    open: { open(summary) },
                                    rename: { renameText = summary.name; renaming = summary },
                                    duplicate: { duplicate(summary) },
                                    delete: { deleting = summary })
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: MT.Space.m) {
            EmptyTimelineArt()
                .frame(height: 120)
                .accessibilityHidden(true)
            Text("Your projects will appear here")
                .font(MT.Font.title(20))
                .foregroundStyle(MT.Palette.pearl)
                .accessibilityAddTraits(.isHeader)
            Text("Start a new project with videos and photos from your library, or open the sample to see how the timeline works.")
                .font(MT.Font.callout)
                .foregroundStyle(MT.Palette.mist)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(MT.Space.l)
        .frame(maxWidth: 640, alignment: .leading)
        .mtCard()
    }

    // MARK: Actions

    private func open(_ summary: ProjectSummary) {
        guard !summary.isDamaged else {
            errorMessage = MTEngineError.projectDamaged(summary.name).errorDescription
            return
        }
        do {
            openProject = try library.load(summary.id)
        } catch {
            errorMessage = MTEngineError.describe(error)
        }
    }

    private func duplicate(_ summary: ProjectSummary) {
        do {
            try library.duplicate(summary.id)
        } catch {
            errorMessage = MTEngineError.describe(error)
        }
    }

    private func openSample() {
        preparingSample = true
        Task {
            defer { preparingSample = false }
            do {
                if SampleProject.isAvailable {
                    openProject = try await SampleProject.make(in: library)
                } else {
                    #if DEBUG
                    openProject = try await DebugProjects.makeTestProject(in: library)
                    #else
                    throw MTEngineError.samplesMissing
                    #endif
                }
            } catch {
                errorMessage = MTEngineError.describe(error)
            }
        }
    }
}

/// One project: picture, name, length, ratio and when it was last edited. Long-press for more.
struct ProjectCard: View {
    let summary: ProjectSummary
    let open: () -> Void
    let rename: () -> Void
    let duplicate: () -> Void
    let delete: () -> Void

    @State private var thumbnail: UIImage?

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: MT.Space.s) {
                picture
                VStack(alignment: .leading, spacing: 2) {
                    Text(summary.name)
                        .font(MT.Font.headline)
                        .foregroundStyle(MT.Palette.pearl)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if summary.isDamaged {
                        Text("Can't be opened").font(MT.Font.caption).foregroundStyle(MT.Palette.danger)
                    } else {
                        (Text("Edited ") + Text(summary.modifiedAt, format: .relative(presentation: .named)))
                            .font(MT.Font.caption)
                            .foregroundStyle(MT.Palette.mist)
                            .lineLimit(1)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPressStyle())
        .hoverEffect(.lift)
        .contextMenu { menu }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text(summary.isDamaged ? "This project is damaged and can only be deleted." : "Opens the editor."))
        .accessibilityActions {
            if !summary.isDamaged {
                Button("Rename", action: rename)
                Button("Duplicate", action: duplicate)
            }
            Button("Delete", action: delete)
        }
        .task(id: "\(summary.thumbnailURL?.path ?? "")|\(summary.modifiedAt.timeIntervalSince1970)") { await loadThumbnail() }
    }

    @ViewBuilder private var menu: some View {
        if !summary.isDamaged {
            Button(action: open) { Label("Open", systemImage: "play.rectangle") }
            Button(action: rename) { Label("Rename", systemImage: "pencil") }
            Button(action: duplicate) { Label("Duplicate", systemImage: "plus.square.on.square") }
        }
        Button(role: .destructive, action: delete) { Label("Delete", systemImage: "trash") }
    }

    private var accessibilityText: String {
        if summary.isDamaged { return "\(summary.name), damaged project" }
        return "\(summary.name), \(TimeMath.spoken(summary.duration)), \(summary.aspect.title)"
    }

    private var picture: some View {
        ZStack {
            LinearGradient(colors: [MT.Palette.raised, MT.Palette.deep], startPoint: .top, endPoint: .bottom)
            if let thumbnail {
                Image(uiImage: thumbnail).resizable().scaledToFill()
            } else if summary.isDamaged {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 26)).foregroundStyle(MT.Palette.danger)
            } else {
                MontaraMark().frame(width: 40, height: 40).opacity(0.6)
            }
        }
        .aspectRatio(4.0 / 5.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: MT.Radius.tile, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MT.Radius.tile, style: .continuous).strokeBorder(MT.Palette.line, lineWidth: 1))
        .overlay(alignment: .topLeading) {
            if !summary.isDamaged { badge(summary.aspect.title) }
        }
        .overlay(alignment: .bottomTrailing) {
            if !summary.isDamaged && summary.duration > 0 { badge(TimeMath.format(summary.duration, tenths: false)) }
        }
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(MT.Palette.pearl)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(MT.Palette.ink.opacity(0.72), in: Capsule())
            .padding(8)
    }

    private func loadThumbnail() async {
        guard let url = summary.thumbnailURL else { thumbnail = nil; return }
        let image = await Task.detached(priority: .utility) { ImageFiles.downsampled(url, maxPixel: 600) }.value
        thumbnail = image.map { UIImage(cgImage: $0) }
    }
}

private struct CardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A quiet drawing of the timeline (ribbons and the champagne playhead), used on empty states and onboarding.
struct EmptyTimelineArt: View {
    var body: some View {
        Canvas { ctx, size in
            let rows: [(y: CGFloat, h: CGFloat, color: Color, pieces: [(CGFloat, CGFloat)])] = [
                (0.08, 0.34, MT.Palette.Track.video, [(0.0, 0.3), (0.31, 0.27), (0.59, 0.41)]),
                (0.50, 0.17, MT.Palette.Track.text, [(0.12, 0.3), (0.62, 0.22)]),
                (0.73, 0.17, MT.Palette.Track.audio, [(0.0, 0.86)]),
            ]
            for row in rows {
                for piece in row.pieces {
                    let rect = CGRect(x: piece.0 * size.width, y: row.y * size.height, width: piece.1 * size.width - 3, height: row.h * size.height)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 6), with: .color(row.color.opacity(0.55)))
                }
            }
            let x = size.width * 0.44
            ctx.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)), with: .color(MT.Palette.champagne))
            var diamond = Path()
            diamond.move(to: CGPoint(x: x, y: -1))
            diamond.addLine(to: CGPoint(x: x + 6, y: 6))
            diamond.addLine(to: CGPoint(x: x, y: 13))
            diamond.addLine(to: CGPoint(x: x - 6, y: 6))
            diamond.closeSubpath()
            ctx.fill(diamond, with: .color(MT.Palette.champagne))
        }
    }
}
