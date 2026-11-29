#if DEBUG
import SwiftUI

/// Store captures: the real editor opened on the bundled sample project with the relevant tool open, and real
/// compositor frames in the preview. `-mtScreen shot-<name> -mtNoAds YES`. Nothing here draws UI of its own.
enum StoreScreens {
    /// STORE_SHOTS in .github/workflows/ios.yml, in slide order.
    static let names = ["editor", "timeline", "pip", "text", "color", "transitions", "captions", "audio", "export", "home"]

    @MainActor @ViewBuilder
    static func view(for name: String, library: ProjectLibrary) -> some View {
        switch name {
        case "home":
            SeededHome(library: library)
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
                ("Golden hour by the water", 0.4, 2.6),
                ("Every minute the light changes", 2.8, 5.0),
                ("Worth the early start", 5.2, 7.4),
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
            for (name, aspect) in seeds {
                _ = try? await DebugProjects.make(in: library, name: name, aspect: aspect)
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
