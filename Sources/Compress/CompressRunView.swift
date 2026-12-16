import SwiftUI
import StoreKit

/// Progress while compressing, then the results with Compare, Save and Share.
struct CompressRunView: View {
    @EnvironmentObject private var model: CompressModel
    @Environment(\.requestReview) private var requestReview
    @State private var startedAt = Date()
    @State private var now = Date()
    @State private var comparing: CompressQueueItem?
    @State private var message: ToolMessage?
    @State private var saving = false
    @State private var confirmDiscard = false
    @State private var exported = false

    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MT.Space.l) {
                if model.isRunning { progress } else { summary }
                videos
                if !model.isRunning { actions }
            }
            .padding(.horizontal, MT.Space.m)
            .padding(.vertical, MT.Space.m)
            .readableWidth()
        }
        .toolScreen()
        .navigationTitle(model.isRunning ? "Compressing" : "Results")
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if !model.isRunning {
                    Button("Back") { model.backToSetup() }
                        .foregroundStyle(MT.Palette.iris)
                        .accessibilityLabel(Text("Back to compression settings"))
                        .accessibilityIdentifier("backToSetup")
                }
            }
        }
        .onAppear { startedAt = Date() }
        .onReceive(ticker) { now = $0 }
        .sheet(item: $comparing) { job in CompressCompareView(job: job) }
        .toolMessage($message)
        .confirmationDialog("Start over?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Delete results and start over", role: .destructive) { model.finish() }
            Button("Keep them", role: .cancel) {}
        } message: {
            Text("Compressed videos that you haven't saved or shared will be deleted. Your originals stay.")
        }
    }

    // MARK: While compressing

    private var fraction: Double {
        var sum = 0.0
        for job in model.jobs {
            switch job.state {
            case .done, .failed, .cancelled: sum += 1
            case .running(let done, let pass): sum += pass == 2 ? 0.99 : done
            case .waiting: break
            }
        }
        return min(1, sum / Double(max(1, model.jobs.count)))
    }

    private var current: (index: Int, pass: Int)? {
        for (index, job) in model.jobs.enumerated() {
            if case .running(_, let pass) = job.state { return (index, pass) }
        }
        return nil
    }

    private var progress: some View {
        let done = fraction
        let elapsed = now.timeIntervalSince(startedAt)
        let left: String? = done > 0.05 ? ToolFormat.duration(max(0, elapsed / done - elapsed)) : nil
        return VStack(spacing: MT.Space.m) {
            ProgressRing(progress: done, label: "Compression progress")
                .frame(width: 180, height: 180)
                .accessibilityIdentifier("progressRing")
            VStack(spacing: MT.Space.xs) {
                if model.jobs.count > 1, let current {
                    Text("Video \(current.index + 1) of \(model.jobs.count)").font(MT.Font.headline).foregroundStyle(MT.Palette.pearl)
                }
                if let left { Text("About \(left) left").font(MT.Font.callout).foregroundStyle(MT.Palette.pearl) }
                Text(current?.pass == 2 ? "Fine-tuning the size…" : "Keep Montara open while it works.")
                    .font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
                    .multilineTextAlignment(.center)
            }
            Button("Cancel") { model.cancel() }
                .buttonStyle(.mtSecondaryWide)
                .accessibilityIdentifier("cancelButton")
        }
        .frame(maxWidth: .infinity)
        .toolCard(padding: MT.Space.l)
    }

    // MARK: Finished

    @ViewBuilder
    private var summary: some View {
        if model.results.isEmpty {
            VStack(alignment: .leading, spacing: MT.Space.s) {
                Text(model.failures.isEmpty ? "Nothing was compressed" : "Compression didn't finish")
                    .mtTitle(22)
                    .accessibilityAddTraits(.isHeader)
                Text(model.failures.first?.1 ?? "You cancelled before any video finished.")
                    .font(MT.Font.callout).foregroundStyle(MT.Palette.mist)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .toolCard()
        } else {
            VStack(alignment: .leading, spacing: MT.Space.m) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Space saved").font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
                        Text(ToolFormat.bytes(max(0, model.totalOriginal - model.totalOutput)))
                            .mtDisplay(34)
                            .accessibilityIdentifier("savedText")
                    }
                    Spacer()
                    Text("\(SizeEstimator.savedPercent(original: model.totalOriginal, now: model.totalOutput)) % smaller")
                        .font(MT.Font.readout).foregroundStyle(MT.Palette.success)
                }
                CompressSizeBars(before: model.totalOriginal, after: model.totalOutput)
            }
            .toolCard()
        }
    }

    private var videos: some View {
        VStack(alignment: .leading, spacing: MT.Space.s) {
            MTSectionTitle(text: model.isRunning ? "Queue" : "Your videos")
            VStack(spacing: 0) {
                MTHairline()
                ForEach(model.jobs) { job in
                    CompressResultRow(job: job, running: model.isRunning) { comparing = job }
                    MTHairline()
                }
            }
        }
    }

    private var actions: some View {
        VStack(spacing: MT.Space.s) {
            if !model.results.isEmpty {
                Button { saveToPhotos() } label: {
                    Label(model.results.count > 1 ? "Save all to Photos" : "Save to Photos", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.mtPrimaryWide)
                .disabled(saving)
                .accessibilityIdentifier("saveToPhotos")

                Button { share() } label: { Label("Share", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.mtSecondaryWide)
                    .accessibilityIdentifier("share")
                Button { saveToFiles() } label: { Label("Save to Files", systemImage: "folder") }
                    .buttonStyle(.mtSecondaryWide)
                    .accessibilityIdentifier("saveToFiles")
            }
            Button("Compress more videos") {
                if model.results.isEmpty || exported { model.finish() } else { confirmDiscard = true }
            }
            .buttonStyle(.mtQuiet)
            .accessibilityIdentifier("compressMore")
        }
    }

    // MARK: Saving and sharing (each runs straight away)

    private func saveToPhotos() {
        let items = model.results.map { (url: $0.outputURL, isPicture: false) }
        Task {
            saving = true
            defer { saving = false }
            do {
                try await ToolExport.saveToPhotos(items)
                exported = true
                MTHaptics.success()
                message = ToolMessage(text: items.count > 1 ? "Saved \(items.count) videos to Photos." : "Saved to Photos.")
                ToolExport.countSavedExport(requestReview)
            } catch {
                message = ToolMessage(text: error.localizedDescription, isError: true)
            }
        }
    }

    private func share() {
        ToolExport.share(urls: model.results.map(\.outputURL)) { completed in
            // Only a completed share counts; closing the sheet does not.
            if completed { exported = true }
        }
    }

    private func saveToFiles() {
        ToolExport.saveToFiles(urls: model.results.map(\.outputURL)) { saved in
            if saved {
                exported = true
                message = ToolMessage(text: "Saved to Files.")
            }
        }
    }
}

private struct CompressResultRow: View {
    let job: CompressQueueItem
    let running: Bool
    let compare: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: MT.Space.m) {
            ToolThumbnail(image: job.item.thumbnail)
            VStack(alignment: .leading, spacing: MT.Space.xs) {
                Text(job.item.info.displayName).font(MT.Font.label).foregroundStyle(MT.Palette.pearl)
                    .lineLimit(1).truncationMode(.middle)
                detail
                if case .done = job.state, !running {
                    Button("Compare before and after", action: compare)
                        .font(MT.Font.label)
                        .foregroundStyle(MT.Palette.iris)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("compare-\(job.item.info.displayName)")
                        .accessibilityLabel(Text("Compare before and after, \(job.item.info.displayName)"))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, MT.Space.s)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var detail: some View {
        switch job.state {
        case .waiting:
            Text("Waiting").font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
        case .running(let done, _):
            ProgressView(value: done)
                .tint(MT.Palette.iris)
                .accessibilityLabel(Text("Progress"))
        case .done(let result):
            Text("\(ToolFormat.bytes(result.originalBytes)) to \(ToolFormat.bytes(result.outputBytes)), \(result.savedPercent) % smaller")
                .font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
                .fixedSize(horizontal: false, vertical: true)
            if let target = result.targetBytes, !result.metTarget {
                Text("Closest possible to \(ToolFormat.bytes(target))").font(MT.Font.caption).foregroundStyle(MT.Palette.warning)
            }
        case .failed(let reason):
            Text(reason).font(MT.Font.caption).foregroundStyle(MT.Palette.danger)
                .fixedSize(horizontal: false, vertical: true)
        case .cancelled:
            Text("Cancelled").font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
        }
    }
}
