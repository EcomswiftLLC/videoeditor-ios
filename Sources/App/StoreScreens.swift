#if DEBUG
import SwiftUI

/// Store captures: the real editor opened on the bundled sample project with the relevant tool open, and real
/// compositor frames in the preview. `-mtScreen shot-<name> -mtNoAds YES`. Nothing here draws UI of its own.
enum StoreScreens {
    /// STORE_SHOTS in .github/workflows/ios.yml, in slide order.
    static let names = ["editor", "timeline", "pip", "text", "color", "transitions", "captions", "audio", "export", "home",
                        "compress", "convert"]

    @MainActor @ViewBuilder
    static func view(for name: String, library: ProjectLibrary) -> some View {
        switch name {
        case "home":
            SeededHome(library: library)
        case "compress":
            // The results screen: no third-party service names on a store picture.
            DebugToolScreens.view(for: "compress-results")
        case "convert":
            DebugToolScreens.view(for: "convert-setup")
        default:
            DebugEditorScreen(library: library) { p in setup(for: name, project: &p) }
        }
    }

    static func setup(for name: String, project p: inout Project) -> EditorSetup {
        switch name {
        case "timeline":
            let id = p.mainTrack.dropFirst().first?.id
            let slots = Timeline.mainLayout(p.mainTrack)
            let t = slots.count > 1 ? slots[1].start + slots[1].duration * 0.45 : 1.5
            return EditorSetup(select: { _ in id.map { Selection.main($0) } }, time: t, pointsPerSecond: 70)
        case "pip":
            let pip = p.overlays.first { $0.clip != nil }
            return EditorSetup(select: { _ in pip.map { Selection.overlay($0.id) } }, panel: .blend, time: (pip?.start ?? 1) + 1.1)
        case "text":
            let text = DebugScreens.firstText(p)
            return EditorSetup(select: { _ in text.map { Selection.overlay($0.id) } }, panel: .textStyle, time: (text?.start ?? 0) + 1.4)
        case "color":
            let id = p.mainTrack.first?.id
            return EditorSetup(select: { _ in id.map { Selection.main($0) } }, panel: .looks, time: 1.2)
        case "transitions":
            let id = p.mainTrack.dropFirst().first?.id
            return EditorSetup(select: { _ in id.map { Selection.main($0) } }, panel: .transition, time: DebugScreens.cutTime(p, index: 1))
        case "captions":
            // Captions added as caption items (the same items Auto captions makes), styled with the shared caption style.
            let lines: [(String, Double, Double)] = [
                ("The city after dark", 0.4, 2.8),
                ("Then the first light of morning", 3.0, 5.4),
                ("Out to the coast", 5.6, 8.0),
            ]
            var style = TextStyle.captionDefault
            style.size = 0.042
            p.captionStyle = style
            let total = p.duration
            let timed = lines.map { (text: $0.0, start: $0.1, end: min($0.2, max($0.1 + 0.5, total))) }
            p.replaceCaptions(timed)
            p.overlays.removeAll { $0.text != nil && !$0.isCaption }
            return EditorSetup(panel: .captions, time: 1.6)
        case "audio":
            let id = p.audio.first?.id
            return EditorSetup(select: { _ in id.map { Selection.audio($0) } }, panel: .beats, time: 2.2, pointsPerSecond: 60)
        case "export":
            return EditorSetup(time: 1.4, showExport: true)
        default:
            return EditorSetup(time: 1.6)
        }
    }
}

/// Home with four real projects made from the sample footage.
private struct SeededHome: View {
    let library: ProjectLibrary
    @State private var ready = false

    var body: some View {
        Group {
            if ready { HomeView() } else { MT.Palette.ink.ignoresSafeArea() }
        }
        .task {
            DebugProjects.reset(library)
            let seeds: [(String, AspectRatio)] = [
                ("Harbour morning", .landscape16x9),
                ("Studio cut", .portrait4x5),
                ("City at dusk", .square1x1),
                ("Weekend reel", .portrait9x16),
            ]
            for (index, seed) in seeds.enumerated() {
                guard var p = try? await DebugProjects.make(in: library, name: seed.0, aspect: seed.1) else { continue }
                // Each project opens on a different clip, so the library shows different pictures.
                let k = p.mainTrack.isEmpty ? 0 : (seeds.count - 1 - index) % p.mainTrack.count
                if k > 0 {
                    p.mainTrack = Array(p.mainTrack[k...]) + Array(p.mainTrack[..<k])
                    p.mainTrack[0].transitionIn = nil
                    // Let the first thumbnail finish, so the new one is written last.
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    library.save(p)
                }
            }
            library.flushPendingSaves()
            // Thumbnails are written in the background after each save.
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            library.reload()
            ready = true
        }
    }
}
#endif
