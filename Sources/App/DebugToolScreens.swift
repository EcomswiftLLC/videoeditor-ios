#if DEBUG
import SwiftUI

/// Debug builds only: the Compress and Convert screens opened directly (`-mtScreen <name>`), filled with the bundled
/// sample files and real engine output, for CI screenshots and UI tests. None of this exists in Release builds.
enum DebugToolScreens {
    static let names = ["compress", "compress-setup", "compress-results", "convert", "convert-setup", "convert-results",
                        "formats", "license-texts"]

    @MainActor @ViewBuilder
    static func view(for name: String) -> some View {
        switch name {
        case "compress":
            CompressToolView {}
        case "compress-setup":
            DebugCompress(run: false)
        case "compress-results":
            DebugCompress(run: true)
        case "convert":
            ConvertToolView {}
        case "convert-setup":
            DebugConvert(run: false)
        case "convert-results":
            DebugConvert(run: true)
        case "formats":
            NavigationStack { FormatsGuideView() }.preferredColorScheme(.dark)
        default:
            NavigationStack { LicenseTextsView() }.preferredColorScheme(.dark)
        }
    }
}

private struct DebugCompress: View {
    let run: Bool
    @StateObject private var model = CompressModel()

    var body: some View {
        CompressToolView(seeded: model)
            .task {
                guard model.items.isEmpty else { return }
                ToolWorkspace.clear()
                let urls = CompressSamplesSheet.samples().prefix(2).compactMap { try? ToolImport.copy($0.url) }
                await model.add(urls: urls)
                // Settings that make a real and visible saving on the small sample clips: a 1 MB target for the settings
                // picture, and a single fast pass at 720p for the results picture.
                if run {
                    model.settings.mode = .quality(0.15)
                    model.settings.maxLongSide = 1280
                    model.start()
                } else {
                    model.settings.mode = .targetSize(bytes: 1_000_000)
                }
            }
    }
}

private struct DebugConvert: View {
    let run: Bool
    @StateObject private var queue = ConversionQueue()

    var body: some View {
        ConvertToolView(seeded: queue, path: run ? [.setup, .progress] : [.setup])
            .task {
                guard queue.items.isEmpty else { return }
                ToolWorkspace.clear()
                for sample in ConvertSample.all.filter({ $0.id != "rings" }) {
                    if let url = sample.importCopy() { queue.addLocal(url: url, displayName: url.lastPathComponent) }
                }
                guard run else { return }
                for _ in 0..<100 where queue.anyProbing {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                queue.refreshPlans()
                queue.start()
            }
    }
}
#endif
