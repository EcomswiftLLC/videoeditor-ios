#if DEBUG
import SwiftUI
import UIKit
import AVFoundation

/// Debug builds can open a screen directly, so CI can screenshot every screen without tapping through the app:
/// `xcrun simctl launch <device> com.ecomswift.montara -mtScreen editor`. None of this exists in Release builds.
enum DebugScreens {
    static var requested: String? {
        guard let value = UserDefaults.standard.string(forKey: "mtScreen"), !value.isEmpty else { return nil }
        return value
    }

    /// Every screen CI screenshots (SCREENS in .github/workflows/ios.yml).
    static let names = ["onboarding", "home", "new-project", "editor", "editor-text", "editor-audio", "editor-color",
                        "editor-transitions", "export", "settings", "licenses"] + DebugToolScreens.names

    @MainActor @ViewBuilder
    static func view(for screen: String, library: ProjectLibrary) -> some View {
        switch screen {
        case "onboarding":
            OnboardingView().environmentObject(AppState())
        case "home":
            DebugHome(library: library)
        case "new-project":
            NewProjectSheet { _ in }
        case "editor":
            DebugEditorScreen(library: library) { _ in EditorSetup(time: 1.4) }
        case "editor-text":
            DebugEditorScreen(library: library) { p in
                EditorSetup(select: { q in firstText(q).map { Selection.overlay($0.id) } }, panel: .textStyle, time: (firstText(p)?.start ?? 0) + 1.2)
            }
        case "editor-audio":
            DebugEditorScreen(library: library) { p in
                EditorSetup(select: { q in q.audio.first.map { Selection.audio($0.id) } }, panel: .volume, time: 2)
            }
        case "editor-color":
            DebugEditorScreen(library: library) { p in
                EditorSetup(select: { q in q.mainTrack.first.map { Selection.main($0.id) } }, panel: .adjust, time: 1)
            }
        case "editor-transitions":
            DebugEditorScreen(library: library) { p in
                EditorSetup(select: { q in q.mainTrack.dropFirst().first.map { Selection.main($0.id) } }, panel: .transition, time: cutTime(p, index: 1))
            }
        case "export":
            DebugEditorScreen(library: library) { _ in EditorSetup(time: 1.4, showExport: true) }
        case "qa-editor":
            // The QA footage (4K HEVC 60 fps, a rotated phone clip, HLG HDR, a photo, music) from `-mtFixtures`.
            DebugEditorScreen(library: library, make: { try await DebugProjects.makeQAProject(in: $0) }) { _ in EditorSetup(time: 1.0) }
        case "qa-export":
            DebugEditorScreen(library: library, make: { try await DebugProjects.makeQAProject(in: $0) }) { _ in EditorSetup(time: 1.0, showExport: true) }
        case "editor-empty":
            DebugEditorScreen(library: library, make: { try await $0.create(name: "Empty project", aspect: .portrait9x16) }) { _ in EditorSetup() }
        case "settings":
            SettingsView()
        case "licenses":
            NavigationStack { LicensesView() }.preferredColorScheme(.dark)
        case let name where DebugToolScreens.names.contains(name):
            DebugToolScreens.view(for: name)
        case let name where name.hasPrefix("shot-"):
            StoreScreens.view(for: String(name.dropFirst("shot-".count)), library: library)
        default:
            HomeView()
        }
    }

    static func firstText(_ p: Project) -> OverlayItem? {
        p.overlays.first { $0.text != nil && !$0.isCaption }
    }

    /// The time of the cut before main clip `index` (a little after, so the transition is on screen).
    static func cutTime(_ p: Project, index: Int) -> Double {
        let slots = Timeline.mainLayout(p.mainTrack)
        guard index < slots.count else { return 1 }
        return slots[index].start + slots[index].overlapIn * 0.5
    }
}

/// Home on an empty library (the first-run state).
private struct DebugHome: View {
    let library: ProjectLibrary
    @State private var ready = false

    var body: some View {
        Group {
            if ready { HomeView() } else { MT.Palette.ink.ignoresSafeArea() }
        }
        .task {
            DebugProjects.reset(library)
            ready = true
            // Builds without sample footage: make the test clips now, so the editor screens that follow open quickly.
            if !SampleProject.isAvailable { await DebugProjects.warmTestMedia() }
        }
    }
}

/// Opens the real editor on a freshly built project (bundled samples, or labelled test clips when the build has none).
struct DebugEditorScreen: View {
    let library: ProjectLibrary
    var name: String? = nil
    /// Builds the project instead of the sample (QA footage, an empty project).
    var make: ((ProjectLibrary) async throws -> Project)? = nil
    let configure: (inout Project) -> EditorSetup

    @State private var project: Project?
    @State private var setup: EditorSetup?
    @State private var failure: String?

    var body: some View {
        Group {
            if let project, let setup {
                EditorView(project: project, library: library, setup: setup) {}
            } else if let failure {
                Text(failure).font(MT.Font.body).foregroundStyle(MT.Palette.pearl).padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity).mtScreen()
            } else {
                MT.Palette.ink.ignoresSafeArea().overlay(ProgressView().tint(MT.Palette.iris))
            }
        }
        .task {
            DebugProjects.reset(library)
            do {
                var p: Project
                if let make {
                    p = try await make(library)
                } else {
                    p = try await DebugProjects.make(in: library, name: name)
                }
                let s = configure(&p)
                library.save(p)
                setup = s
                project = p
            } catch {
                failure = MTEngineError.describe(error)
            }
        }
    }
}

/// Projects for debug screens, store captures and UI tests.
enum DebugProjects {
    @MainActor
    static func reset(_ library: ProjectLibrary) {
        library.reload()
        for p in library.projects { library.delete(p.id) }
    }

    /// The bundled sample when the build has one, otherwise generated test clips.
    @MainActor
    static func make(in library: ProjectLibrary, name: String? = nil, aspect: AspectRatio? = nil) async throws -> Project {
        guard SampleProject.isAvailable else { return try await makeTestProject(in: library, name: name, aspect: aspect) }
        let m = SampleProject.manifest()
        var p = try library.create(name: name ?? m.title, aspect: aspect ?? m.aspect)
        do {
            p = try await SampleProject.populate(p, manifest: m, store: library.store)
        } catch {
            library.delete(p.id)
            throw error
        }
        library.save(p)
        return p
    }

    /// A project from the QA footage folder (`-mtFixtures`): 4K HEVC 60 fps portrait and landscape clips, a rotated
    /// phone clip, an HLG HDR clip and a photo on the main track with four transitions, a title, a sticker, a
    /// picture in picture with speech and music with beat markers. Falls back to the sample when there is no folder.
    @MainActor
    static func makeQAProject(in library: ProjectLibrary) async throws -> Project {
        guard let dir = QAFlags.fixtures else { return try await make(in: library, name: "QA footage (sample)") }
        var p = try library.create(name: "QA footage", aspect: .portrait9x16)
        let store = library.store
        func url(_ name: String) -> URL? {
            let u = dir.appendingPathComponent(name)
            return FileManager.default.fileExists(atPath: u.path) ? u : nil
        }
        var main: [MediaAsset] = []
        for name in ["uhd60_portrait.mov", "uhd60_landscape.mov", "rotated.mov", "hdr_hlg.mov"] {
            guard let u = url(name) else { continue }
            main.append(try await MediaImporter.importLocalFile(u, kind: .video, displayName: name, into: p.id, store: store))
        }
        if let u = url("photo.jpg") {
            let data = try Data(contentsOf: u)
            main.append(try MediaImporter.importPhotoData(data, ext: "jpg", displayName: "photo.jpg", into: p.id, store: store))
        }
        p.media += main
        let transitions: [TransitionKind] = [.crossDissolve, .slideLeft, .zoomIn, .wipeUp]
        for (i, a) in main.enumerated() {
            var c = p.makeClip(for: a)
            if !c.isPhoto { c.sourceDuration = TimeMath.quantize(min(3, c.sourceDuration)) }
            if i > 0 { c.transitionIn = Transition(kind: transitions[(i - 1) % transitions.count], duration: 0.5) }
            p.mainTrack.append(c)
        }
        let titleID = p.addOverlay(.text(TextContent(text: "QA footage", style: TextPreset.all[0].style)), at: 0.2, duration: 2.5)
        _ = p.updateOverlay(titleID) { $0.placement.base = Transform2D(x: 0.5, y: 0.3) }
        let stickerID = p.addOverlay(.sticker(StickerContent(shape: .star)), at: 0.5, duration: 2)
        _ = p.updateOverlay(stickerID) { $0.placement.base = Transform2D(x: 0.78, y: 0.2, scale: 0.18) }
        if let u = url("speech.mov") {
            let speech = try await MediaImporter.importLocalFile(u, kind: .video, displayName: "speech.mov", into: p.id, store: store)
            p.media.append(speech)
            var c = p.makeClip(for: speech)
            c.sourceDuration = TimeMath.quantize(min(3, c.sourceDuration))
            let id = p.addOverlay(.media(c), at: 2.0, duration: c.timelineDuration)
            _ = p.updateOverlay(id) { $0.placement.base = Transform2D(x: 0.7, y: 0.66, scale: 0.4) }
        }
        if let u = url("music.m4a") {
            let music = try await MediaImporter.importLocalFile(u, kind: .audio, displayName: "music.m4a", into: p.id, store: store)
            p.media.append(music)
            let id = p.addAudio(music, role: .music, at: 0, maxDuration: Timeline.mainDuration(p.mainTrack))
            let beats = (try? await BeatDetector.detectBeats(in: store.mediaURL(for: music, in: p.id))) ?? []
            _ = p.updateAudio(id) { a in a.fadeIn = 0.5; a.fadeOut = 1; a.volume = 0.7; a.beats = beats }
        }
        p.normalize()
        library.save(p)
        return p
    }

    static var testMediaFolder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("MontaraDebugMedia", isDirectory: true)
    }

    static func warmTestMedia() async {
        let dir = testMediaFolder
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for i in 0..<3 {
            let url = dir.appendingPathComponent("test-clip-\(i).mov")
            if !FileManager.default.fileExists(atPath: url.path) { try? await TestMediaWriter.writeClip(to: url, index: i) }
        }
    }

    /// A project made of clearly labelled generated clips ("Test clip (debug build)") with the same structure as the sample.
    @MainActor
    static func makeTestProject(in library: ProjectLibrary, name: String? = nil, aspect: AspectRatio? = nil) async throws -> Project {
        var p = try library.create(name: name ?? "Test project (debug build)", aspect: aspect ?? .portrait9x16)
        let store = library.store
        let dir = testMediaFolder
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var videos: [MediaAsset] = []
        for i in 0..<3 {
            let url = dir.appendingPathComponent("test-clip-\(i).mov")
            if !FileManager.default.fileExists(atPath: url.path) { try await TestMediaWriter.writeClip(to: url, index: i) }
            videos.append(try await MediaImporter.importLocalFile(url, kind: .video, displayName: "Test clip \(i + 1) (debug build)", into: p.id, store: store))
        }
        let audioURL = dir.appendingPathComponent("test-beat.wav")
        if !FileManager.default.fileExists(atPath: audioURL.path) { try TestMediaWriter.writeClicks(to: audioURL, seconds: 12, interval: 0.5) }
        let music = try await MediaImporter.importLocalFile(audioURL, kind: .audio, displayName: "Test beat (debug build)", into: p.id, store: store)
        p.media = videos + [music]

        let transitions: [TransitionKind] = [.crossDissolve, .slideLeft]
        for (i, v) in videos.enumerated() {
            var c = p.makeClip(for: v)
            c.audio.volume = 0.4
            if i == 0 { c.visual.lookID = "velvet"; c.visual.lookIntensity = 0.8 }
            if i > 0 { c.transitionIn = Transition(kind: transitions[(i - 1) % transitions.count], duration: 0.5) }
            if i == 1 {
                c.placement.setKeyframe(at: 0, value: Transform2D(scale: 1), easing: .easeInOut)
                c.placement.setKeyframe(at: c.timelineDuration, value: Transform2D(scale: 1.15), easing: .easeInOut)
            }
            p.mainTrack.append(c)
        }
        var titleStyle = TextPreset.all[0].style
        titleStyle.size = 0.06
        let titleID = p.addOverlay(.text(TextContent(text: "Test project (debug build)", style: titleStyle)), at: 0.3, duration: 2.6)
        _ = p.updateOverlay(titleID) { $0.placement.base = Transform2D(x: 0.5, y: 0.3) }
        let stickerID = p.addOverlay(.sticker(StickerContent(shape: .sparkle)), at: 0.8, duration: 2.2)
        _ = p.updateOverlay(stickerID) { $0.placement.base = Transform2D(x: 0.78, y: 0.2, scale: 0.18) }
        if let pip = videos.last {
            var c = p.makeClip(for: pip)
            c.sourceDuration = min(2.6, pip.duration)
            c.audio.muted = true
            let id = p.addOverlay(.media(c), at: 3.4, duration: c.timelineDuration)
            _ = p.updateOverlay(id) { o in
                o.placement.base = Transform2D(x: 0.7, y: 0.66, scale: 0.42)
                o.animationIn = .pop
            }
        }
        let length = min(music.duration, Timeline.mainDuration(p.mainTrack))
        let audioID = p.addAudio(music, role: .music, at: 0, maxDuration: length)
        let beats = (try? await BeatDetector.detectBeats(in: store.mediaURL(for: music, in: p.id))) ?? []
        _ = p.updateAudio(audioID) { a in
            a.fadeIn = 0.4
            a.fadeOut = 1
            a.volume = 0.8
            a.beats = beats
        }
        p.normalize()
        library.save(p)
        return p
    }
}

/// Generated media for debug builds: every frame says "Test clip (debug build)".
enum TestMediaWriter {
    static func writeClip(to target: URL, index: Int, width: Int = 540, height: Int = 960, seconds: Double = 4, fps: Int32 = 30) async throws {
        // Written under a temporary name first, so a clip cut short by the app closing is never reused.
        let url = target.deletingLastPathComponent().appendingPathComponent(".partial-\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw MTEngineError.copyFailed(url.lastPathComponent) }
        writer.startSession(atSourceTime: .zero)

        let palettes: [[UInt32]] = [[0x2B2350, 0x6F5FE0, 0xF4D9A8], [0x13364A, 0x3E8FD0, 0xCFE9E4], [0x3A1A14, 0xC06AA8, 0xFFD7A0]]
        let colors = palettes[index % palettes.count].map { UIColor(hex: $0).cgColor } as CFArray
        let space = CGColorSpaceCreateDeviceRGB()
        let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.55, 1])
        let label = labelImage("Test clip \(index + 1) (debug build)", width: width)
        let count = Int(seconds * Double(fps))
        for i in 0..<count {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferIOSurfacePropertiesKey as String: [String: String]()] as CFDictionary, &pb)
            guard let buffer = pb else { throw MTEngineError.copyFailed(url.lastPathComponent) }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer),
               let ctx = CGContext(data: base, width: width, height: height, bitsPerComponent: 8,
                                   bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                let t = CGFloat(i) / CGFloat(max(1, count - 1))
                let w = CGFloat(width), h = CGFloat(height)
                if let gradient {
                    ctx.drawLinearGradient(gradient, start: CGPoint(x: w * t, y: 0), end: CGPoint(x: w * (1 - t), y: h), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                }
                ctx.setFillColor(UIColor.white.withAlphaComponent(0.85).cgColor)
                let r: CGFloat = w * 0.12
                ctx.fillEllipse(in: CGRect(x: w * (0.15 + 0.6 * t) - r, y: h * 0.55 - r, width: r * 2, height: r * 2))
                if let label {
                    ctx.draw(label, in: CGRect(x: 0, y: h * 0.18, width: CGFloat(label.width), height: CGFloat(label.height)))
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(count), timescale: fps))
        await writer.finishWriting()
        guard writer.status == .completed else { throw MTEngineError.copyFailed(url.lastPathComponent) }
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: url, to: target)
    }

    private static func labelImage(_ text: String, width: Int) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: width, height: 80)
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            (text as NSString).draw(in: CGRect(x: 0, y: 18, width: size.width, height: 50), withAttributes: [
                .font: UIFont.systemFont(ofSize: 30, weight: .semibold),
                .foregroundColor: UIColor.white,
                .paragraphStyle: style,
            ])
        }.cgImage
    }

    /// 16-bit mono WAV with a click every `interval` seconds.
    static func writeClicks(to url: URL, seconds: Double, interval: Double, sampleRate: Int = 44_100) throws {
        let n = Int(seconds * Double(sampleRate))
        var pcm = [Int16](repeating: 0, count: n)
        var t = 0.25
        while t < seconds - 0.05 {
            let s = Int(t * Double(sampleRate))
            for k in 0..<2_000 where s + k < n {
                let v = sin(Double(k) * 0.35) * exp(-Double(k) / 400)
                pcm[s + k] = Int16((v * 30_000).rounded())
            }
            t += interval
        }
        var data = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + n * 2))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        data.append(contentsOf: Array("data".utf8)); u32(UInt32(n * 2))
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        try data.write(to: url)
    }
}
#endif
