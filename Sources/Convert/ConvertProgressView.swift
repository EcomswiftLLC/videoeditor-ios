import SwiftUI
import AVFoundation
import StoreKit
import UIKit

extension OutputFormat {
    /// Formats the Photos library accepts.
    var savesToPhotos: Bool { [.mp4, .mov, .m4v, .threeGP, .gif].contains(self) }
    /// Formats the built-in player can play.
    var playsInApp: Bool { [.mp4, .mov, .m4v, .threeGP, .m4a, .wav, .aiff, .caf, .mp3].contains(self) }
}

private struct PreviewTarget: Identifiable {
    let id = UUID()
    let url: URL
}

/// Progress while converting, then the finished files with Save and Share. Saving and sharing run straight away.
struct ConvertProgressView: View {
    @EnvironmentObject private var queue: ConversionQueue
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.requestReview) private var requestReview
    var onDone: () -> Void

    @State private var message: ToolMessage?
    @State private var preview: PreviewTarget?
    @State private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MT.Space.l) {
                MTHeader(title: headerTitle, subtitle: headerSubtitle)
                ForEach(queue.items) { item in
                    ConvertResultCard(item: item, onPreview: { url in preview = PreviewTarget(url: url) })
                }
                if queue.hasFinished && !queue.doneItems.isEmpty { actions }
                if queue.isRunning {
                    PanelNote(text: "Keep Montara open while it converts. Long videos can take a few minutes.")
                }
                if queue.hasFinished { footer }
            }
            .padding(.horizontal, MT.Space.m)
            .padding(.vertical, MT.Space.m)
            .readableWidth()
        }
        .toolScreen()
        .navigationBarBackButtonHidden(queue.isRunning)
        .navigationTitle(queue.hasFinished ? "Results" : "Converting")
        .toolbar {
            if queue.isRunning {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel all") { queue.cancelAll() }
                        .foregroundStyle(MT.Palette.danger)
                        .accessibilityIdentifier("cancelAll")
                }
            }
        }
        .toolMessage($message)
        .fullScreenCover(item: $preview) { target in ToolPlayer(url: target.url) }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            endBackgroundTask()
        }
        .onChangeCompat(of: scenePhase) { _, phase in
            if phase == .background && queue.isRunning { beginBackgroundTask() }
            if phase == .active { endBackgroundTask() }
        }
        .onChangeCompat(of: queue.isRunning) { _, running in
            if !running && queue.hasFinished && !queue.doneItems.isEmpty { MTHaptics.success() }
        }
    }

    // MARK: Header

    private var headerTitle: String {
        if queue.isRunning { return "Converting…" }
        if queue.hasFinished {
            let done = queue.doneItems.count
            if done == 0 { return "Nothing was converted" }
            return done == 1 ? "Your file is ready" : "\(done) files are ready"
        }
        return "Getting ready…"
    }

    private var headerSubtitle: String? {
        guard queue.hasFinished, !queue.doneItems.isEmpty else { return nil }
        let several = queue.doneItems.count > 1
        // Only claim a saving when it is worth saying; a re-wrapped file is the same size and the same quality.
        if savedBytes >= 100_000 {
            return "You saved \(ToolFormat.bytes(savedBytes)) compared with the \(several ? "originals" : "original")."
        }
        return several ? "Save or share your converted files below." : "Save or share your converted file below."
    }

    private var savedBytes: Int64 {
        queue.doneItems.reduce(0) { total, item in
            guard let probe = item.probe else { return total }
            return total + max(0, probe.fileSize - item.resultBytes)
        }
    }

    // MARK: Actions

    private var urls: [URL] { queue.doneItems.compactMap { $0.resultURL } }

    /// True when the Photos library can take every finished file. The system is asked, so a video it cannot hold
    /// (some codecs inside MP4) never gets a button that could only fail.
    private var canSaveToPhotos: Bool {
        guard queue.spec.format.savesToPhotos, !urls.isEmpty else { return false }
        if queue.spec.format == .gif { return true }
        return urls.allSatisfy { UIVideoAtPathIsCompatibleWithSavedPhotosAlbum($0.path) }
    }

    private var actions: some View {
        VStack(spacing: MT.Space.s) {
            if canSaveToPhotos {
                Button { saveToPhotos() } label: {
                    Label(urls.count > 1 ? "Save all to Photos" : "Save to Photos", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.mtPrimaryWide)
                .accessibilityIdentifier("savePhotos")
                shareButton.buttonStyle(.mtSecondaryWide)
            } else {
                shareButton.buttonStyle(.mtPrimaryWide)
            }

            Button {
                ToolExport.saveToFiles(urls: urls) { saved in
                    if saved { message = ToolMessage(text: "Saved to Files.") }
                }
            } label: {
                Label("Save to Files", systemImage: "folder")
            }
            .buttonStyle(.mtSecondaryWide)
            .accessibilityIdentifier("saveFiles")
        }
    }

    private var shareButton: some View {
        Button {
            ToolExport.share(urls: urls) { _ in }
        } label: {
            Label(queue.doneItems.count > 1 ? "Share all" : "Share", systemImage: "square.and.arrow.up")
        }
        .accessibilityIdentifier("shareAll")
    }

    private func saveToPhotos() {
        let picture = queue.spec.format == .gif
        let items = urls.map { (url: $0, isPicture: picture) }
        Task {
            do {
                try await ToolExport.saveToPhotos(items)
                message = ToolMessage(text: items.count == 1 ? "Saved to Photos." : "Saved \(items.count) files to Photos.")
                ToolExport.countSavedExport(requestReview)
            } catch {
                message = ToolMessage(text: error.localizedDescription, isError: true)
            }
        }
    }

    private var footer: some View {
        VStack(spacing: MT.Space.s) {
            Button { dismiss() } label: {
                Label("Convert to another format", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.mtSecondaryWide)
            .accessibilityIdentifier("another")
            Button("Start over", action: onDone)
                .buttonStyle(.mtQuiet)
                .accessibilityIdentifier("done")
        }
    }

    private func beginBackgroundTask() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Montara convert") {
            endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}

// MARK: - One file's card

private struct ConvertResultCard: View {
    @ObservedObject var item: ConversionItem
    var onPreview: (URL) -> Void
    @EnvironmentObject private var queue: ConversionQueue
    /// Set once the system says it can play the result.
    @State private var playable = false

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.s) {
            HStack(alignment: .top, spacing: MT.Space.m) {
                ToolThumbnail(image: item.thumbnail, symbol: queue.spec.format.category == .audio ? "waveform" : "film")
                VStack(alignment: .leading, spacing: MT.Space.xs) {
                    Text(item.resultURL?.lastPathComponent ?? item.displayName)
                        .font(MT.Font.headline).foregroundStyle(MT.Palette.pearl)
                        .lineLimit(1).truncationMode(.middle)
                    detail
                }
                Spacer(minLength: 0)
            }
            controls
        }
        .toolCard(padding: 12)
        .accessibilityElement(children: .contain)
        .task(id: item.resultURL) {
            guard let url = item.resultURL else { playable = false; return }
            playable = (try? await AVURLAsset(url: url).load(.isPlayable)) ?? false
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch item.state {
        case .waiting:
            caption("Waiting")
        case .running:
            caption(runningText)
        case .done:
            Text(summaryText).font(MT.Font.caption).foregroundStyle(MT.Palette.pearl)
                .fixedSize(horizontal: false, vertical: true)
            caption(sizeText)
            if let plan = item.plan {
                Label(plan.badge, systemImage: plan.kind == .remux ? "bolt.fill" : "checkmark.seal")
                    .font(MT.Font.label).foregroundStyle(MT.Palette.success)
            }
        case .failed(let error):
            Text(error.title).font(MT.Font.label).foregroundStyle(MT.Palette.danger)
        case .cancelled:
            caption("Cancelled")
        default:
            EmptyView()
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var controls: some View {
        switch item.state {
        case .waiting, .running:
            ProgressView(value: item.progress)
                .tint(MT.Palette.iris)
                .accessibilityLabel(Text("Progress"))
                .accessibilityValue(Text("\(Int(item.progress * 100)) percent"))
            Button("Cancel") { queue.cancel(item) }
                .font(MT.Font.label).foregroundStyle(MT.Palette.danger)
                .frame(minHeight: 44)
                .accessibilityLabel(Text("Cancel \(item.displayName)"))
        case .failed(let error):
            caption(error.message)
        case .done:
            if let url = item.resultURL, queue.spec.format.playsInApp, playable {
                Button { onPreview(url) } label: { Label("Play", systemImage: "play.circle") }
                    .font(MT.Font.label).foregroundStyle(MT.Palette.iris)
                    .frame(minHeight: 44)
                    .accessibilityLabel(Text("Play \(url.lastPathComponent)"))
            }
        default:
            EmptyView()
        }
    }

    private var runningText: String {
        let percent = Int((item.progress * 100).rounded())
        if let speed = item.speed, speed > 0.05, let probe = item.probe {
            let total = max(BitrateEstimator.effectiveDuration(probe: probe, spec: queue.spec), 1)
            let remaining = max(0, (1 - item.progress) * total / speed)
            return "\(percent) %, about \(ToolFormat.duration(remaining)) left"
        }
        return "\(percent) %"
    }

    private var summaryText: String {
        var parts = [queue.spec.format.displayName]
        if let probe = item.probe {
            let seconds = BitrateEstimator.effectiveDuration(probe: probe, spec: queue.spec)
            if seconds > 0 { parts.append(ToolFormat.duration(seconds)) }
        }
        parts.append(ToolFormat.bytes(item.resultBytes))
        return parts.joined(separator: ", ")
    }

    private var sizeText: String {
        guard let probe = item.probe, probe.fileSize > 0 else { return ToolFormat.bytes(item.resultBytes) }
        let delta = Int((1 - Double(item.resultBytes) / Double(probe.fileSize)) * 100)
        let change = delta > 0 ? "\(delta) % smaller" : (delta < 0 ? "\(-delta) % larger" : "same size")
        return "\(ToolFormat.bytes(probe.fileSize)) to \(ToolFormat.bytes(item.resultBytes)), \(change)"
    }
}
