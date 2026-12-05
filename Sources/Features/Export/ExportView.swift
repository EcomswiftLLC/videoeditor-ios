import SwiftUI
import StoreKit
import UIKit

/// Export sheet: resolution, frame rate and codec, one rewarded ad per export (the export still runs when no ad is
/// available), progress with Cancel, then Save to Photos or Share. No watermark.
struct ExportView: View {
    let project: Project
    let store: ProjectStore
    var missingMedia: [String] = []

    @StateObject private var exporter = ExportController()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.requestReview) private var requestReview
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var saveState: SaveState = .idle
    @State private var poster: UIImage?
    @State private var keepingAwake = false
    @State private var previousIdle = false

    enum SaveState: Equatable {
        case idle, saving, saved
        case failed(String)
    }

    var body: some View {
        NavigationStack {
            Group {
                if showsExportBar && !shortHeight {
                    // When every setting fits (iPad, large iPhones), Export video follows the settings directly
                    // instead of sitting at the bottom of a tall sheet; otherwise the settings scroll above a pinned bar.
                    ViewThatFits(in: .vertical) {
                        fittedSettings
                        scrolledContent
                    }
                } else {
                    scrolledContent
                }
            }
            .mtScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isFinished ? "Done" : "Close") { dismiss() }
                        .foregroundStyle(MT.Palette.iris)
                        .disabled(exporter.isRunning)
                }
            }
        }
        #if DEBUG
        .overlay(alignment: .topLeading) {
            QAExportProbe(phase: qaPhase, progress: exporter.progress, save: qaSave)
        }
        #endif
        .interactiveDismissDisabled(exporter.isRunning)
        .preferredColorScheme(.dark)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .task { await loadPoster() }
        .onChangeCompat(of: exporter.phase) { _, phase in handle(phase) }
        .onDisappear {
            if exporter.isRunning { exporter.cancel() }
            stopKeepingAwake()
        }
    }

    private var scrolledContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MT.Space.l) {
                content
            }
            .padding(.horizontal, MT.Space.m)
            .padding(.bottom, MT.Space.xl)
            .readableWidth(MT.Layout.narrow)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if showsExportBar { exportBar }
        }
    }

    private var fittedSettings: some View {
        VStack(alignment: .leading, spacing: MT.Space.l) {
            content
            exportControls
                .padding(.top, MT.Space.xs)
        }
        .padding(.horizontal, MT.Space.m)
        .padding(.bottom, MT.Space.l)
        .readableWidth(MT.Layout.narrow)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    #if DEBUG
    private var qaSave: String {
        switch saveState {
        case .idle: return "idle"
        case .saving: return "saving"
        case .saved: return "saved"
        case .failed(let message): return "failed:" + message
        }
    }

    private var qaPhase: String {
        switch exporter.phase {
        case .idle: return "idle"
        case .preparing: return "preparing"
        case .exporting: return "exporting"
        case .finished: return "finished"
        case .failed: return "failed"
        case .cancelled: return "canceled"
        }
    }
    #endif

    private var isFinished: Bool {
        if case .finished = exporter.phase { return true }
        return false
    }

    @ViewBuilder private var content: some View {
        switch exporter.phase {
        case .preparing, .exporting:
            running
        case .finished(let url):
            finished(url)
        case .failed(let message):
            header(title: "The export stopped", subtitle: nil)
            Text(message)
                .font(MT.Font.body)
                .foregroundStyle(MT.Palette.pearl)
                .fixedSize(horizontal: false, vertical: true)
            Button("Try again") { startExport() }.buttonStyle(.mtPrimaryWide)
            Button("Change settings") { exporter.reset() }.buttonStyle(.mtSecondaryWide)
        case .idle, .cancelled:
            settings
        }
    }

    private func header(title: String, subtitle: String?) -> some View {
        MTHeader(title: title, subtitle: subtitle, size: 28)
            .padding(.top, MT.Space.s)
    }

    // MARK: Settings

    @ViewBuilder private var settings: some View {
        header(title: "Export video", subtitle: "Made on this device, with no watermark.")
        if shortHeight {
            // iPhone in landscape: one line instead of the poster card, so the settings start above the fold.
            Text("\(project.name), \(TimeMath.format(project.duration)) long, \(project.canvas.aspect.title)")
                .font(MT.Font.callout)
                .foregroundStyle(MT.Palette.pearl)
                .lineLimit(2)
        } else {
            posterCard
        }
        if exporter.phase == .cancelled {
            Text("The export was canceled. Nothing was saved.")
                .font(MT.Font.callout)
                .foregroundStyle(MT.Palette.mist)
        }
        PanelSection(title: "Resolution") {
            MTChipFlow {
                ForEach(exporter.availableResolutions) { r in
                    MTChip(title: r.title, selected: exporter.settings.resolution == r) { exporter.choose(resolution: r) }
                }
            }
            Text(pixelText)
                .font(MT.Font.caption)
                .foregroundStyle(MT.Palette.mist)
        }
        PanelSection(title: "Frame rate") {
            MTChipFlow {
                ForEach(ExportSettings.frameRates, id: \.self) { fps in
                    MTChip(title: "\(fps) fps", selected: exporter.settings.fps == fps) { exporter.choose(fps: fps) }
                }
            }
        }
        PanelSection(title: "Format") {
            MTChipFlow {
                ForEach(exporter.availableCodecs) { c in
                    MTChip(title: c.title, selected: exporter.settings.codec == c) { exporter.choose(codec: c) }
                }
            }
            Text(exporter.settings.codec.detail)
                .font(MT.Font.caption)
                .foregroundStyle(MT.Palette.mist)
            if exporter.settings.resolution == .p2160 && ExportCapabilities.fourK60NeedsHEVC {
                Text("4K at 60 fps is saved as HEVC. H.264 at 4K uses 30 fps.")
                    .font(MT.Font.caption)
                    .foregroundStyle(MT.Palette.mist)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if !missingMedia.isEmpty {
            MissingMediaNote(names: missingMedia)
        }
        HStack {
            Text("Estimated file size").font(MT.Font.callout).foregroundStyle(MT.Palette.mist)
            Spacer()
            Text(exporter.estimatedSizeText(for: project)).font(MT.Font.readout).foregroundStyle(MT.Palette.pearl)
        }
        .padding(.vertical, MT.Space.s)
        .accessibilityElement(children: .combine)
    }

    /// Export video stays pinned under the settings, so it is on screen on every device and orientation (a short
    /// iPad sheet in landscape used to hide it below the fold).
    private var exportBar: some View {
        exportControls
            .padding(.horizontal, MT.Space.m)
            .padding(.top, MT.Space.s)
            .padding(.bottom, MT.Space.s)
            .readableWidth(MT.Layout.narrow)
            .frame(maxWidth: .infinity)
            .background(MT.Palette.ink.opacity(0.97).ignoresSafeArea(edges: .bottom))
            .overlay(alignment: .top) { MTHairline() }
    }

    private var exportControls: some View {
        Group {
            if shortHeight {
                // iPhone in landscape: note and button side by side, so the bar takes one row of the short screen.
                HStack(alignment: .center, spacing: MT.Space.m) {
                    adNote.frame(maxWidth: .infinity, alignment: .leading)
                    exportButton.buttonStyle(.mtPrimary)
                }
            } else {
                VStack(alignment: .leading, spacing: MT.Space.s) {
                    exportButton.buttonStyle(.mtPrimaryWide)
                    adNote
                }
            }
        }
    }

    private var exportButton: some View {
        Button {
            startExport()
        } label: {
            Label("Export video", systemImage: "square.and.arrow.up")
        }
    }

    private var adNote: some View {
        Text("Montara is free. A short ad may play before your export starts.")
            .font(MT.Font.caption)
            .foregroundStyle(MT.Palette.mist)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var shortHeight: Bool { verticalSizeClass == .compact }

    private var showsExportBar: Bool { exporter.phase == .idle || exporter.phase == .cancelled }

    private var pixelText: String {
        let size = project.canvas.aspect.renderSize(shortSide: exporter.settings.resolution.shortSide)
        return "\(Int(size.width)) × \(Int(size.height)) pixels, \(project.canvas.aspect.title)"
    }

    private var posterCard: some View {
        HStack(spacing: MT.Space.m) {
            ZStack {
                MT.Palette.raised
                if let poster {
                    Image(uiImage: poster).resizable().scaledToFill()
                } else {
                    MontaraMark().frame(width: 34, height: 34)
                }
            }
            .frame(width: 64, height: 64 / CGFloat(max(0.5, min(2, project.canvas.aspect.ratio))))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(project.name).font(MT.Font.headline).foregroundStyle(MT.Palette.pearl).lineLimit(2)
                Text("\(TimeMath.format(project.duration)) long, \(project.canvas.aspect.title)")
                    .font(MT.Font.callout)
                    .foregroundStyle(MT.Palette.mist)
            }
            Spacer(minLength: 0)
        }
        .padding(MT.Space.m)
        .mtCard(radius: MT.Radius.tile)
        .accessibilityElement(children: .combine)
    }

    // MARK: Running

    @ViewBuilder private var running: some View {
        header(title: exporter.phase == .preparing ? "Preparing your video" : "Exporting", subtitle: "Keep Montara open until it finishes.")
        ProgressRing(progress: exporter.progress)
            .frame(width: 180, height: 180)
            .frame(maxWidth: .infinity)
            .padding(.vertical, MT.Space.l)
        Button("Cancel export", role: .cancel) { exporter.cancel() }
            .buttonStyle(.mtSecondaryWide)
    }

    // MARK: Finished

    @ViewBuilder
    private func finished(_ url: URL) -> some View {
        header(title: "Your video is ready", subtitle: "\(exporter.settings.resolution.title), \(exporter.settings.fps) fps, \(exporter.settings.codec.title). No watermark.")
        posterCard
        switch saveState {
        case .saved:
            Label("Saved to Photos", systemImage: "checkmark.circle.fill")
                .font(MT.Font.headline)
                .foregroundStyle(MT.Palette.success)
        case .failed(let message):
            Text(message).font(MT.Font.callout).foregroundStyle(MT.Palette.danger).fixedSize(horizontal: false, vertical: true)
        default:
            EmptyView()
        }
        Button {
            save(url)
        } label: {
            if saveState == .saving {
                ProgressView().tint(MT.Palette.onIris)
            } else {
                Label(saveState == .saved ? "Save again" : "Save to Photos", systemImage: symbolCompat("photo.badge.arrow.down", else: "square.and.arrow.down"))
            }
        }
        .buttonStyle(.mtPrimaryWide)
        .disabled(saveState == .saving)
        ShareLink(item: url) {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        .buttonStyle(.mtSecondaryWide)
        Button("Export again with other settings") {
            saveState = .idle
            exporter.reset()
        }
        .buttonStyle(.mtQuiet)
        .frame(maxWidth: .infinity)
    }

    // MARK: Actions

    private func startExport() {
        saveState = .idle
        let p = project, s = store, exporter = self.exporter
        RewardedGate.shared.requestExport {
            exporter.start(project: p, store: s)
        }
    }

    private func handle(_ phase: ExportController.Phase) {
        switch phase {
        case .preparing, .exporting:
            if !keepingAwake {
                previousIdle = UIApplication.shared.isIdleTimerDisabled
                UIApplication.shared.isIdleTimerDisabled = true
                keepingAwake = true
            }
        case .finished(let url):
            #if DEBUG
            QAExportSidecar.write(for: url, project: project, settings: ExportCapabilities.supported(exporter.settings))
            #endif
            _ = url
            stopKeepingAwake()
            RewardedGate.shared.exportEnded()
            MTHaptics.success()
            UIAccessibility.post(notification: .announcement, argument: "Your video is ready")
        case .failed:
            stopKeepingAwake()
            RewardedGate.shared.exportEnded()
            ReviewPromptTracker.shared.recordExport(.failed, adOrShareSheetOnScreen: false)
            MTHaptics.warning()
        case .cancelled:
            stopKeepingAwake()
            RewardedGate.shared.exportEnded()
            ReviewPromptTracker.shared.recordExport(.cancelled, adOrShareSheetOnScreen: false)
        case .idle:
            break
        }
    }

    private func stopKeepingAwake() {
        guard keepingAwake else { return }
        UIApplication.shared.isIdleTimerDisabled = previousIdle
        keepingAwake = false
    }

    private func save(_ url: URL) {
        saveState = .saving
        Task {
            do {
                try await ExportController.saveToPhotos(url)
                saveState = .saved
                MTHaptics.success()
                let show = ReviewPromptTracker.shared.recordExport(.saved, adOrShareSheetOnScreen: RewardedGate.shared.isPresentingAd)
                if show {
                    // A moment after "Saved" appears, never over an ad.
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    guard !RewardedGate.shared.isPresentingAd else { return }
                    requestReview()
                    ReviewPromptTracker.shared.recordPromptShown()
                }
            } catch {
                saveState = .failed(MTEngineError.describe(error))
            }
        }
    }

    private func loadPoster() async {
        let url = store.thumbnailURL(project.id)
        let image = await Task.detached(priority: .utility) { ImageFiles.downsampled(url, maxPixel: 300) }.value
        if let image { poster = UIImage(cgImage: image) }
    }
}

/// Iris progress ring with the percentage in the middle.
struct ProgressRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle().stroke(MT.Palette.raised, lineWidth: 10)
            Circle()
                .trim(from: 0, to: CGFloat(progress.clamped(0, 1)))
                .stroke(MT.Palette.iris, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.2), value: progress)
            Text("\(Int((progress * 100).rounded())) %")
                .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(MT.Palette.pearl)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Export progress"))
        .accessibilityValue(Text("\(Int((progress * 100).rounded())) percent"))
    }
}
