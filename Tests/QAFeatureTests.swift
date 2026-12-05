import XCTest
import AVFoundation
import CoreImage
import Speech
import UIKit
@testable import Montara

/// Feature tests on real footage (4K HEVC 60 fps, rotated, HDR, speech, music; see make-qa-fixtures.sh), driving the
/// same EditorModel the screens use and checking real outcomes: decoded exports with the right size, frame rate,
/// codec, duration and sound, no black frames at cuts, and memory on the heavy paths.
/// Skipped when MT_FIXTURES is not set (the normal CI run).
@MainActor
final class QAFeatureTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
    }

    // MARK: Helpers

    static func render(_ p: Project, store: ProjectStore, at t: Double, purpose: CompositionPurpose = .preview) async throws -> CGImage {
        let built = try await CompositionBuilder.build(p, store: store, purpose: purpose)
        let gen = AVAssetImageGenerator(asset: built.composition)
        gen.videoComposition = built.videoComposition
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        return try await gen.image(at: .mt(t)).image
    }

    /// The picture as an n x n grid of RGB values (row 0 is the top).
    static func grid(_ image: CGImage, n: Int = 8) -> [Double] {
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return [] }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        let p = data.assumingMemoryBound(to: UInt8.self)
        var out: [Double] = []
        for i in 0..<(n * n) { out += [Double(p[i * 4]) / 255, Double(p[i * 4 + 1]) / 255, Double(p[i * 4 + 2]) / 255] }
        return out
    }

    static func gridDiff(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 1 }
        return zip(a, b).map { abs($0 - $1) }.reduce(0, +) / Double(a.count)
    }

    static func cell(_ g: [Double], n: Int = 8, x: Int, y: Int) -> (r: Double, g: Double, b: Double) {
        let i = (y * n + x) * 3
        return (g[i], g[i + 1], g[i + 2])
    }

    /// A project in a temp store with the named fixtures imported (not on the timeline yet).
    static func project(_ names: [String], aspect: AspectRatio = .portrait9x16) async throws -> (Project, ProjectStore, [MediaAsset]) {
        let store = ProjectStore(root: TestMedia.tempDir())
        var p = Project(name: "QA", canvas: CanvasSettings(aspect: aspect))
        var assets: [MediaAsset] = []
        for name in names {
            let url = try QAFixtures.url(name)
            let ext = url.pathExtension.lowercased()
            let kind: MediaImporter.Kind = ["jpg", "jpeg", "heic", "png"].contains(ext) ? .photo
                : (["m4a", "mp3", "wav"].contains(ext) ? .audio : .video)
            let a: MediaAsset
            if kind == .photo {
                a = try MediaImporter.importPhotoData(try Data(contentsOf: url), ext: ext, displayName: name, into: p.id, store: store)
            } else {
                a = try await MediaImporter.importLocalFile(url, kind: kind, displayName: name, into: p.id, store: store)
            }
            assets.append(a)
        }
        p.media = assets
        try store.write(p)
        return (p, store, assets)
    }

    static func clip(_ p: Project, _ a: MediaAsset, seconds: Double, start: Double = 0) -> Clip {
        var c = p.makeClip(for: a)
        if !c.isPhoto {
            c.sourceStart = TimeMath.quantize(min(start, max(0, a.duration - seconds - 0.05)))
            c.sourceDuration = TimeMath.quantize(min(seconds, a.duration - c.sourceStart))
        } else {
            c.sourceDuration = seconds
        }
        return c
    }

    // MARK: Import

    func testImportEveryFormatThroughTheEditor() async throws {
        let qa = try QAEditor.make()
        let visuals = ["uhd60_portrait.mov", "uhd60_landscape.mov", "rotated.mov", "hdr_hlg.mov", "clip25.mp4", "speech.mov",
                       "green.mov", "photo.jpg", "photo_48mp.jpg", "photo.heic"]
        let memory = QAMemory()
        try await qa.importFiles(visuals, to: .main)
        let peak = memory.stop()
        let m = qa.model
        XCTAssertEqual(m.project.mainTrack.count, visuals.count, "every file became a clip (notice: \(m.notice ?? "none"))")
        XCTAssertEqual(m.project.mainTrack.filter(\.isPhoto).count, 3, "JPEG, 48 MP JPEG and HEIC are photos")
        // Display names drop the file extension ("uhd60_portrait").
        func asset(_ name: String) -> MediaAsset? {
            let base = (name as NSString).deletingPathExtension
            return m.project.media.first { $0.displayName == name || $0.displayName == base }
        }
        if let a = asset("uhd60_portrait.mov") {
            XCTAssertEqual(a.size, CGSize(width: 2160, height: 3840))
            XCTAssertEqual(a.frameRate, 60, accuracy: 1)
            XCTAssertTrue(a.hasAudio)
        } else { XCTFail("4K portrait missing") }
        if let a = asset("rotated.mov") {
            XCTAssertGreaterThan(a.pixelHeight, a.pixelWidth, "a phone clip with a rotation matrix shows upright (portrait)")
        } else { XCTFail("rotated clip missing") }
        if let a = asset("photo_48mp.jpg") {
            XCTAssertLessThanOrEqual(max(a.pixelWidth, a.pixelHeight), 4096, "a 48 MP photo is downscaled on import")
        }
        QAReport.record("import", ["clips": m.project.mainTrack.count, "peakMB": peak,
                                   "assets": m.project.media.map { "\($0.displayName) \(Int($0.pixelWidth))x\(Int($0.pixelHeight)) \($0.frameRate)fps audio=\($0.hasAudio)" }])

        try await qa.importFiles(["music.m4a", "music.mp3", "sfx.wav", "speech.m4a"], to: .audio(.music))
        XCTAssertEqual(m.project.audio.count, 4, "m4a, mp3, wav and speech import as audio (notice: \(m.notice ?? "none"))")

        // Every clip shows a real picture in the preview composition.
        let slots = Timeline.mainLayout(m.project.mainTrack)
        for (i, slot) in slots.enumerated() {
            let image = try await Self.render(m.project, store: qa.library.store, at: slot.start + min(0.6, slot.duration / 2))
            let luma = ExportInspector.luma(image)
            XCTAssertGreaterThan(luma, 0.03, "clip \(i) (\(m.project.mainTrack[i].mediaID)) renders black")
            QAReport.save(image, name: "import-\(i)-\(visuals[i])", in: self)
        }
    }

    // MARK: Timeline editing

    func testSplitDuplicateReorderDeleteUndoRedoAndFrameStep() async throws {
        let qa = try QAEditor.make()
        try await qa.importFiles(["uhd60_portrait.mov", "clip25.mp4", "photo.jpg"], to: .main)
        qa.trimMain(to: 3)
        let m = qa.model
        XCTAssertEqual(m.project.mainTrack.count, 3)
        try await qa.seek(1.0)

        m.selection = nil
        m.split()
        XCTAssertEqual(m.project.mainTrack.count, 4, "split at the playhead")
        XCTAssertEqual(Timeline.mainLayout(m.project.mainTrack)[1].start, 1.0, accuracy: 0.02)

        m.select(.main(m.project.mainTrack[1].id))
        m.duplicateSelection()
        XCTAssertEqual(m.project.mainTrack.count, 5, "duplicate")
        let dupID = m.selection?.id
        XCTAssertNotNil(dupID)

        let firstID = m.project.mainTrack[0].id
        m.moveMain(from: 0, to: 4)
        XCTAssertEqual(m.project.mainTrack.last?.id, firstID, "reorder moved the first clip to the end")
        XCTAssertNil(m.project.mainTrack[0].transitionIn, "the first clip never keeps a transition")

        if let dupID { m.select(.main(dupID)) }
        m.deleteSelection()
        XCTAssertEqual(m.project.mainTrack.count, 4, "delete")
        XCTAssertNil(m.selection)

        for _ in 0..<4 { m.undo() }
        XCTAssertEqual(m.project.mainTrack.count, 3, "four undos return to the trimmed import")
        XCTAssertTrue(m.canRedo)
        for _ in 0..<4 { m.redo() }
        XCTAssertEqual(m.project.mainTrack.count, 4, "redo replays every step")
        XCTAssertFalse(m.canRedo)

        // Frame step at the project rate.
        try await qa.seek(0.5)
        let before = m.playback.currentTime
        m.playback.step(by: 1)
        XCTAssertEqual(m.playback.currentTime - before, 1.0 / 30, accuracy: 0.004, "one frame forward")
        m.playback.step(by: -2)
        XCTAssertEqual(m.playback.currentTime - before, -1.0 / 30, accuracy: 0.004, "two frames back")
        QAReport.record("timeline", ["clips": m.project.mainTrack.count, "duration": m.project.duration])
    }

    func testLiveTrimMoveAndCanvasGestures() async throws {
        let qa = try QAEditor.make()
        try await qa.importFiles(["uhd60_portrait.mov", "clip25.mp4"], to: .main)
        qa.trimMain(to: 3)
        let m = qa.model
        m.pointsPerSecond = 400
        try await qa.seek(0.5)
        m.addText(TextPreset.all[0])
        guard let textID = m.project.overlays.last?.id else { return XCTFail("no text") }
        let sel = Selection.overlay(textID)
        let r0 = try XCTUnwrap(m.project.range(of: sel))

        // Drag the text along the timeline.
        m.beginGesture()
        m.liveMove(sel, delta: 0.73, laneDelta: 0)
        m.endGesture("Move")
        let r1 = try XCTUnwrap(m.project.range(of: sel))
        XCTAssertEqual(r1.start, r0.start + 0.73, accuracy: 0.03, "move")

        // Trim its start handle.
        m.beginGesture()
        m.liveTrim(sel, edge: .start, delta: 0.4)
        m.endGesture("Trim")
        let r2 = try XCTUnwrap(m.project.range(of: sel))
        XCTAssertEqual(r2.start, r1.start + 0.4, accuracy: 0.03, "trim start")
        XCTAssertEqual(r2.end, r1.end, accuracy: 0.01, "the end stays")

        // Trim the first clip's end handle.
        let clipID = m.project.mainTrack[0].id
        let d0 = m.project.mainTrack[0].timelineDuration
        m.beginGesture()
        m.liveTrim(.main(clipID), edge: .end, delta: -0.6)
        m.endGesture("Trim")
        XCTAssertEqual(m.project.mainTrack[0].timelineDuration, d0 - 0.6, accuracy: 0.03, "trim clip end")

        // Pinch, rotate and drag on the canvas.
        m.select(sel)
        try await qa.seek(r2.start + 0.5)
        let base = try XCTUnwrap(m.selectedPlacement).base
        m.beginGesture()
        m.liveTransform(base: base, dx: 0.1, dy: -0.07, scale: 1.5, rotation: 30)
        m.endGesture("Transform")
        let t = try XCTUnwrap(m.selectedPlacement).base
        func expected(_ v: Double) -> Double { abs(v - 0.5) < 0.012 ? 0.5 : v }
        XCTAssertEqual(t.scale, base.scale * 1.5, accuracy: 0.001, "pinch")
        XCTAssertEqual(t.rotation, base.rotation + 30, accuracy: 0.001, "rotate")
        XCTAssertEqual(t.x, expected(base.x + 0.1), accuracy: 0.001, "drag x")
        XCTAssertEqual(t.y, expected(base.y - 0.07), accuracy: 0.001, "drag y")
        m.undo()
        XCTAssertEqual(try XCTUnwrap(m.selectedPlacement).base, base, "one undo step per gesture")

        // A main clip can be scaled too (picture inside the canvas).
        m.select(.main(clipID))
        try await qa.seek(0.5)
        let mainBase = try XCTUnwrap(m.selectedPlacement).base
        m.beginGesture()
        m.liveTransform(base: mainBase, dx: 0, dy: 0, scale: 0.5, rotation: 0)
        m.endGesture("Transform")
        XCTAssertEqual(try XCTUnwrap(m.selectedPlacement).base.scale, mainBase.scale * 0.5, accuracy: 0.001)
        QAReport.record("gestures", ["move": r1.start - r0.start, "trimStart": r2.start - r1.start, "scale": t.scale, "rotation": t.rotation])
    }

    func testKeyframesWithEveryEasing() async throws {
        let qa = try QAEditor.make()
        try await qa.importFiles(["uhd60_landscape.mov"], to: .main)
        qa.trimMain(to: 4)
        let m = qa.model
        try await qa.seek(0.2)
        m.addText(TextPreset.all[1])
        guard let id = m.project.overlays.last?.id else { return XCTFail("no text") }
        m.select(.overlay(id))
        let start = try XCTUnwrap(m.project.range(of: .overlay(id))).start
        try await qa.seek(start + 0.1)
        m.toggleKeyframe()
        // The first keyframe also pins the start (time 0), so the item does not jump.
        XCTAssertEqual(m.selectedPlacement?.keyframes.count, 2)
        try await qa.seek(start + 1.6)
        let local = try XCTUnwrap(m.localTime)
        let from = try XCTUnwrap(m.selectedPlacement).transform(at: local)
        m.beginGesture()
        m.liveTransform(base: from, dx: 0.3, dy: 0, scale: 1, rotation: 0)
        m.endGesture("Move")
        XCTAssertEqual(m.selectedPlacement?.keyframes.count, 3, "moving at another time adds a keyframe")

        var values: [String: Double] = [:]
        for easing in Easing.allCases {
            try await qa.seek(start + 0.1)
            m.setEasingAtPlayhead(easing)
            let placement = try XCTUnwrap(m.selectedPlacement)
            XCTAssertEqual(placement.keyframe(near: 0.1, tolerance: 0.02)?.easing, easing)
            values[easing.rawValue] = placement.transform(at: 0.1 + 0.375).x
        }
        let xs = Array(values.values)
        XCTAssertGreaterThanOrEqual(Set(xs.map { ($0 * 1000).rounded() }).count, 3, "easings give different paths: \(values)")
        for x in xs { XCTAssertTrue(x >= from.x - 0.001 && x <= from.x + 0.301, "x stays between the keyframes: \(values)") }
        QAReport.record("keyframes", ["midX": values])
    }

    // MARK: Look of the picture

    func testEveryBlendModeRendersDifferently() async throws {
        var (p, store, a) = try await Self.project(["uhd60_landscape.mov", "clip25.mp4"])
        p.mainTrack = [Self.clip(p, a[0], seconds: 2)]
        let pip = p.addOverlay(.media(Self.clip(p, a[1], seconds: 2)), at: 0, duration: 2)
        var grids: [String: [Double]] = [:]
        for mode in BlendMode.allCases {
            _ = p.updateOverlay(pip) { $0.placement.blend = mode }
            let image = try await Self.render(p, store: store, at: 1.0)
            grids[mode.rawValue] = Self.grid(image)
            if mode == .multiply || mode == .screen || mode == .difference { QAReport.save(image, name: "blend-\(mode.rawValue)", in: self) }
        }
        let normal = try XCTUnwrap(grids["normal"])
        var changed: [String] = []
        for (k, g) in grids where k != "normal" && Self.gridDiff(g, normal) > 0.01 { changed.append(k) }
        XCTAssertGreaterThanOrEqual(changed.count, 10, "blend modes that change the picture: \(changed.sorted())")
        QAReport.record("blend", ["changed": changed.sorted()])
    }

    func testCropRotateFlipFitChangeThePicture() async throws {
        var (p, store, a) = try await Self.project(["uhd60_landscape.mov"])
        p.mainTrack = [Self.clip(p, a[0], seconds: 2)]
        let base = Self.grid(try await Self.render(p, store: store, at: 1))
        let variants: [(String, (inout VisualSettings) -> Void)] = [
            ("crop", { $0.crop = CropRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5) }),
            ("rotate90", { $0.quarterTurns = 1 }),
            ("flipH", { $0.flipHorizontal = true }),
            ("flipV", { $0.flipVertical = true }),
            ("fill", { $0.fit = .fill }),
        ]
        var diffs: [String: Double] = [:]
        for (name, change) in variants {
            var q = p
            _ = q.updateMain(q.mainTrack[0].id) { change(&$0.visual) }
            let image = try await Self.render(q, store: store, at: 1)
            diffs[name] = Self.gridDiff(Self.grid(image), base)
            QAReport.save(image, name: "visual-\(name)", in: self)
            XCTAssertGreaterThan(diffs[name] ?? 0, 0.01, "\(name) changes the picture")
        }
        QAReport.record("crop-rotate-flip-fit", ["diffs": diffs])
    }

    func testLooksAdjustmentsChromaKeyAndLUT() async throws {
        var (p, store, a) = try await Self.project(["hdr_sdr_ref.mov", "green.mov"])
        p.mainTrack = [Self.clip(p, a[0], seconds: 3)]
        let id = p.mainTrack[0].id
        let neutral = Self.grid(try await Self.render(p, store: store, at: 1))
        var lookDiffs: [String: Double] = [:]
        for look in Look.all {
            var q = p
            _ = q.updateMain(id) { $0.visual.lookID = look.id }
            lookDiffs[look.id] = Self.gridDiff(Self.grid(try await Self.render(q, store: store, at: 1)), neutral)
            XCTAssertGreaterThan(lookDiffs[look.id] ?? 0, 0.004, "look \(look.title) changes the picture")
        }
        let adjustments: [(String, WritableKeyPath<Adjustments, Double>)] = [
            ("exposure", \.exposure), ("contrast", \.contrast), ("saturation", \.saturation), ("temperature", \.temperature),
            ("tint", \.tint), ("highlights", \.highlights), ("shadows", \.shadows), ("vignette", \.vignette),
            ("sharpness", \.sharpness), ("fade", \.fade), ("grain", \.grain),
        ]
        var adjDiffs: [String: Double] = [:]
        for (name, kp) in adjustments {
            var q = p
            _ = q.updateMain(id) { $0.visual.adjustments[keyPath: kp] = 0.6 }
            adjDiffs[name] = Self.gridDiff(Self.grid(try await Self.render(q, store: store, at: 1)), neutral)
        }
        for name in ["exposure", "contrast", "saturation", "temperature", "tint", "vignette", "fade"] {
            XCTAssertGreaterThan(adjDiffs[name] ?? 0, 0.003, "\(name) changes the picture")
        }

        // Chroma key: the green goes, the red square stays.
        var k = p
        let green = k.addOverlay(.media(Self.clip(k, a[1], seconds: 3)), at: 0, duration: 3)
        // A new overlay comes in at half size; fill the frame so the corners are green screen, not the clip below.
        _ = k.updateOverlay(green) { $0.placement.base = Transform2D(x: 0.5, y: 0.5, scale: 1) }
        let unkeyed = Self.grid(try await Self.render(k, store: store, at: 1))
        _ = k.updateOverlay(green) { item in
            if case .media(var c) = item.content { c.visual.chromaKey = ChromaKey(); item.content = .media(c) }
        }
        let keyedImage = try await Self.render(k, store: store, at: 1)
        let keyed = Self.grid(keyedImage)
        QAReport.save(keyedImage, name: "chroma-keyed", in: self)
        let corner0 = Self.cell(unkeyed, x: 0, y: 1), corner1 = Self.cell(keyed, x: 0, y: 1)
        XCTAssertGreaterThan(corner0.g, corner0.r + 0.2, "without the key the corner is green")
        XCTAssertLessThan(corner1.g - max(corner1.r, corner1.b), 0.15, "with the key the green is gone")
        let center = Self.cell(keyed, x: 4, y: 4)
        XCTAssertGreaterThan(center.r, center.g + 0.25, "the red square stays")

        // LUT through the editor: a warm cube makes the picture warmer; a broken one is refused with a message.
        let qa = try QAEditor.make()
        try await qa.importFiles(["hdr_sdr_ref.mov"], to: .main)
        let m = qa.model
        m.select(.main(m.project.mainTrack[0].id))
        let before = TestMedia.meanColor(try await Self.render(m.project, store: qa.library.store, at: 1))
        m.importLUT(try QAFixtures.url("warm.cube"))
        try await qa.waitIdle()
        XCTAssertEqual(m.project.luts.count, 1)
        XCTAssertNotNil(m.project.mainTrack[0].visual.lutID, "the LUT is applied to the selected clip")
        let after = TestMedia.meanColor(try await Self.render(m.project, store: qa.library.store, at: 1))
        XCTAssertGreaterThan(after.r - after.b, before.r - before.b + 0.03, "warm LUT: more red, less blue")
        m.notice = nil
        m.importLUT(try QAFixtures.url("broken.cube"))
        try await qa.waitIdle()
        XCTAssertEqual(m.project.luts.count, 1, "a broken cube adds nothing")
        XCTAssertNotNil(m.notice, "a broken cube shows a message")
        QAReport.record("color", ["looks": lookDiffs, "adjustments": adjDiffs, "lutNotice": m.notice ?? "",
                                  "lutBefore": [before.r, before.g, before.b], "lutAfter": [after.r, after.g, after.b]])
    }

    // MARK: Canvas

    func testEveryCanvasRatioAndBackgroundExports() async throws {
        let (p0, store, a) = try await Self.project(["uhd60_landscape.mov"])
        let settings = ExportSettings(resolution: .p720, fps: 30, codec: .h264)
        for aspect in AspectRatio.allCases {
            var p = p0
            p.canvas.aspect = aspect
            p.canvas.background = .color(RGBA(r: 1, g: 0, b: 0, a: 1))
            p.mainTrack = [Self.clip(p, a[0], seconds: 2)]
            let (url, facts, _) = try await QAExport.run(p, store: store, settings: settings, name: "canvas-\(aspect.title)")
            QAExport.check(facts, project: p, settings: settings, expectAudio: true)
            let image = try await ExportInspector.frame(ExportInspector.generator(url), at: 1)
            QAReport.save(image, name: "canvas-\(aspect.rawValue.replacingOccurrences(of: ":", with: "x"))", in: self)
            let corner = Self.cell(Self.grid(image), x: 0, y: 0)
            if aspect == .landscape16x9 {
                XCTAssertFalse(corner.r > 0.6 && corner.g < 0.25, "16:9 footage fills a 16:9 canvas")
            } else {
                XCTAssertTrue(corner.r > 0.6 && corner.g < 0.25, "\(aspect.rawValue): the red background shows around fitted footage (\(corner))")
            }
        }
        var blur = p0
        blur.canvas.background = .blur
        blur.mainTrack = [Self.clip(blur, a[0], seconds: 2)]
        let image = try await Self.render(blur, store: store, at: 1, purpose: .export(settings))
        let top = Self.cell(Self.grid(image), x: 3, y: 0)
        XCTAssertGreaterThan(0.2126 * top.r + 0.7152 * top.g + 0.0722 * top.b, 0.04, "the blurred background is not black")
        QAReport.save(image, name: "canvas-blur", in: self)
    }

    // MARK: Text, stickers, fonts, animation

    func testTextPresetsFontsStickersAndAnimations() async throws {
        let qa = try QAEditor.make()
        try await qa.importFiles(["uhd60_portrait.mov"], to: .main)
        qa.trimMain(to: 3)
        let m = qa.model
        try await qa.seek(0.3)
        for preset in TextPreset.all { m.addText(preset) }
        XCTAssertEqual(m.project.overlays.filter { $0.text != nil }.count, TextPreset.all.count, "every text preset")
        for shape in StickerShape.allCases { m.addSticker(shape) }
        XCTAssertEqual(m.project.overlays.filter { $0.sticker != nil }.count, StickerShape.allCases.count, "every sticker")

        var fallbacks: [String] = []
        for font in FontCatalog.all {
            let content = TextContent(text: "Montara 123", style: TextStyle(fontID: font.id))
            let image = TextRenderer.render(content, canvas: CGSize(width: 1080, height: 1920))
            XCTAssertNotNil(image, "font \(font.displayName) renders")
            if let image { XCTAssertGreaterThan(TestMedia.meanAlpha(image), 0.0005, "font \(font.displayName) draws glyphs") }
            let ui = FontCatalog.font(font.id, size: 40)
            if !font.postScriptName.isEmpty && ui.fontName != font.postScriptName { fallbacks.append(font.displayName) }
        }
        XCTAssertTrue(fallbacks.isEmpty, "bundled fonts fall back to the system font: \(fallbacks)")

        // Every motion preset, in and out, renders mid-animation.
        guard let textID = m.project.overlays.first(where: { $0.text != nil })?.id,
              let r = m.project.range(of: .overlay(textID)) else { return XCTFail("no text") }
        var p = m.project
        for motion in MotionPreset.allCases {
            _ = p.updateOverlay(textID) { $0.animationIn = motion; $0.animationOut = motion }
            let early = try await Self.render(p, store: qa.library.store, at: r.start + 0.2)
            let late = try await Self.render(p, store: qa.library.store, at: r.end - 0.2)
            XCTAssertGreaterThan(early.width, 0, "\(motion.title) in")
            XCTAssertGreaterThan(late.width, 0, "\(motion.title) out")
            if motion == .pop || motion == .typewriter { QAReport.save(early, name: "motion-\(motion.rawValue)", in: self) }
        }
        let settings = ExportSettings(resolution: .p1080, fps: 30, codec: .h264)
        let (url, facts, peak) = try await QAExport.run(m.project, store: qa.library.store, settings: settings, name: "text-stickers")
        QAExport.check(facts, project: m.project, settings: settings, expectAudio: true)
        QAReport.save(try await ExportInspector.frame(ExportInspector.generator(url), at: 1.2), name: "text-stickers-export", in: self)
        QAReport.record("text", ["fonts": FontCatalog.all.count, "fallbacks": fallbacks, "peakMB": peak])
    }

    // MARK: Audio

    func testMusicSoundFadesBeatsAndDetachAudio() async throws {
        let qa = try QAEditor.make()
        try await qa.importFiles(["uhd60_portrait.mov"], to: .main)
        qa.trimMain(to: 4)
        let m = qa.model
        try await qa.seek(0)
        try await qa.importFiles(["music.m4a"], to: .audio(.music))
        guard let musicID = m.project.audio.first?.id else { return XCTFail("no music") }
        m.select(.audio(musicID))
        _ = m.editAudio("Trim") { $0.sourceDuration = 4; $0.fadeIn = 1; $0.fadeOut = 1 }
        m.detectBeats()
        try await qa.waitIdle(timeout: 120)
        let beats = m.project.audio.first { $0.id == musicID }?.beats ?? []
        XCTAssertGreaterThan(beats.count, 3, "beats found in 100 bpm music")
        let gaps = zip(beats.dropFirst(), beats).map { $0 - $1 }.sorted()
        let median = gaps.isEmpty ? 0 : gaps[gaps.count / 2]

        try await qa.seek(2)
        try await qa.importFiles(["sfx.wav"], to: .audio(.sound))
        XCTAssertEqual(m.project.audio.filter { $0.role == .sound }.count, 1, "sound effect added")

        m.select(.main(m.project.mainTrack[0].id))
        m.extractAudio()
        XCTAssertEqual(m.project.audio.filter { $0.role == .extracted }.count, 1, "clip audio detached (notice: \(m.notice ?? "none"))")
        XCTAssertTrue(m.project.mainTrack[0].audio.muted || m.project.mainTrack[0].audio.volume == 0, "the clip itself goes silent")
        // Silence everything but the music to measure its fade.
        if let ex = m.project.audio.first(where: { $0.role == .extracted }) {
            m.select(.audio(ex.id))
            _ = m.editAudio("Mute") { $0.muted = true }
        }
        if let sfx = m.project.audio.first(where: { $0.role == .sound }) {
            m.select(.audio(sfx.id))
            _ = m.editAudio("Mute") { $0.muted = true }
        }
        let settings = ExportSettings(resolution: .p720, fps: 30, codec: .h264)
        let (url, facts, _) = try await QAExport.run(m.project, store: qa.library.store, settings: settings, name: "audio")
        QAExport.check(facts, project: m.project, settings: settings, expectAudio: true)
        let head = try await ExportInspector.rms(url, from: 0, to: 0.12)
        let body = try await ExportInspector.rms(url, from: 1.4, to: 2.4)
        let tail = try await ExportInspector.rms(url, from: 3.88, to: 3.99)
        XCTAssertGreaterThan(body, 0.01, "music is audible")
        XCTAssertLessThan(head, body * 0.5, "fade in")
        XCTAssertLessThan(tail, body * 0.5, "fade out")
        QAReport.record("audio", ["beats": beats.count, "medianGap": median, "rmsHead": head, "rmsBody": body, "rmsTail": tail])
    }

    // MARK: Reverse, freeze, HDR

    func testReverseAndFreezeOn4KHEVC60() async throws {
        let qa = try QAEditor.make()
        try await qa.importFiles(["uhd60_portrait.mov"], to: .main)
        let m = qa.model
        let clipID = m.project.mainTrack[0].id
        m.select(.main(clipID))
        let memory = QAMemory()
        let started = Date()
        m.reverseSelectedClip()
        try await qa.waitIdle(timeout: 900)
        let seconds = Date().timeIntervalSince(started)
        let peak = memory.stop()
        let clip = try XCTUnwrap(m.project.mainTrack.first { $0.id == clipID })
        XCTAssertTrue(clip.reversed, "reversed (notice: \(m.notice ?? "none"))")
        let reversedID = try XCTUnwrap(clip.reversedMediaID)
        let source = try XCTUnwrap(m.project.asset(clip.mediaID))
        let reversed = try XCTUnwrap(m.project.asset(reversedID))
        XCTAssertEqual(reversed.duration, source.duration, accuracy: 0.1)
        let srcURL = qa.library.store.mediaURL(for: source, in: m.project.id)
        let revURL = qa.library.store.mediaURL(for: reversed, in: m.project.id)
        let a = Self.grid(try await ExportInspector.frame(ExportInspector.generator(srcURL), at: 0.5))
        let b = Self.grid(try await ExportInspector.frame(ExportInspector.generator(revURL), at: reversed.duration - 0.5))
        XCTAssertLessThan(Self.gridDiff(a, b), 0.06, "the reversed copy's frame at T-0.5 matches the source at 0.5")
        let revFacts = try await ExportInspector.inspect(revURL)
        XCTAssertTrue(revFacts.hasAudio, "the reversed copy keeps the sound")
        let srcFacts = try await ExportInspector.inspect(srcURL)
        XCTAssertEqual(revFacts.decodedFrames, srcFacts.decodedFrames, "every frame is kept (\(revFacts) vs \(srcFacts))")

        try await qa.seek(1.0)
        m.selection = nil
        m.freezeFrame()
        try await qa.waitIdle(timeout: 120)
        XCTAssertEqual(m.project.mainTrack.filter(\.isPhoto).count, 1, "freeze frame inserted (notice: \(m.notice ?? "none"))")
        QAReport.record("reverse-4k", ["seconds": seconds, "peakMB": peak, "startMB": memory.startMB, "reversed": revFacts.description])
    }

    func testHDRFootageIsToneMappedNotWashedOutAndReverseKeepsColour() async throws {
        let (p0, store, a) = try await Self.project(["hdr_hlg.mov", "hdr_sdr_ref.mov"])
        var hdr = p0
        hdr.mainTrack = [Self.clip(hdr, a[0], seconds: 3)]
        var sdr = p0
        sdr.mainTrack = [Self.clip(sdr, a[1], seconds: 3)]
        let hdrImage = try await Self.render(hdr, store: store, at: 1)
        let sdrImage = try await Self.render(sdr, store: store, at: 1)
        QAReport.save(hdrImage, name: "hdr-preview", in: self)
        QAReport.save(sdrImage, name: "sdr-reference", in: self)
        let hdrMean = TestMedia.meanColor(hdrImage), sdrMean = TestMedia.meanColor(sdrImage)
        let diff = Self.gridDiff(Self.grid(hdrImage), Self.grid(sdrImage))
        XCTAssertLessThan(diff, 0.15, "HLG footage looks like its SDR source (hdr \(hdrMean) sdr \(sdrMean))")

        let settings = ExportSettings(resolution: .p1080, fps: 30, codec: .hevc)
        let (url, facts, _) = try await QAExport.run(hdr, store: store, settings: settings, name: "hdr-export")
        QAExport.check(facts, project: hdr, settings: settings, expectAudio: true)
        XCTAssertFalse(facts.transfer.contains("2100_HLG") || facts.transfer.contains("2084"), "the export is SDR: \(facts.transfer)")
        let exported = try await ExportInspector.frame(ExportInspector.generator(url), at: 1)
        QAReport.save(exported, name: "hdr-exported", in: self)
        let exportDiff = Self.gridDiff(Self.grid(exported), Self.grid(sdrImage))
        XCTAssertLessThan(exportDiff, 0.15, "exported HDR footage keeps its colors")

        // Reverse an HDR clip: the reversed picture must match the forward one (audit item: colour loss).
        let revURL = TestMedia.tempDir().appendingPathComponent("hdr-reversed.mov")
        try await ReverseRenderer.reverse(source: store.mediaURL(for: a[0], in: p0.id), to: revURL) { _ in }
        var rp = hdr
        let revAsset = try await MediaImporter.importLocalFile(revURL, kind: .video, displayName: "hdr reversed", into: rp.id, store: store)
        rp.media.append(revAsset)
        _ = rp.updateMain(rp.mainTrack[0].id) { $0.reversed = true; $0.reversedMediaID = revAsset.id }
        let forward = try await Self.render(hdr, store: store, at: 0.5)
        let backward = try await Self.render(rp, store: store, at: rp.duration - 0.5)
        QAReport.save(backward, name: "hdr-reversed", in: self)
        let revDiff = Self.gridDiff(Self.grid(forward), Self.grid(backward))
        XCTAssertLessThan(revDiff, 0.06, "a reversed HDR clip keeps its colors")
        QAReport.record("hdr", ["previewDiff": diff, "exportDiff": exportDiff, "reverseDiff": revDiff, "transfer": facts.transfer,
                                "hdrMean": [hdrMean.r, hdrMean.g, hdrMean.b], "sdrMean": [sdrMean.r, sdrMean.g, sdrMean.b]])
    }

    // MARK: Speed

    func testSpeedAndEveryCurveExport() async throws {
        var (p, store, a) = try await Self.project(["uhd60_portrait.mov"])
        p.mainTrack = [Self.clip(p, a[0], seconds: 6)]
        let id = p.mainTrack[0].id
        _ = p.updateMain(id) { $0.setSpeed(rate: 2) }
        XCTAssertEqual(p.mainTrack[0].timelineDuration, 3, accuracy: 0.01, "2x halves the length")
        for curve in SpeedCurve.presets {
            var q = p
            _ = q.updateMain(id) { $0.setSpeed(rate: 1, curve: curve) }
            XCTAssertGreaterThan(q.duration, 1, curve.title)
            let image = try await Self.render(q, store: store, at: q.duration / 2)
            XCTAssertGreaterThan(ExportInspector.luma(image), 0.03, "\(curve.title) renders")
        }
        var hero = p
        _ = hero.updateMain(id) { $0.setSpeed(rate: 1, curve: SpeedCurve.presets[1]) }
        let settings = ExportSettings(resolution: .p720, fps: 30, codec: .h264)
        let (_, facts, _) = try await QAExport.run(hero, store: store, settings: settings, name: "speed-curve")
        QAExport.check(facts, project: hero, settings: settings, expectAudio: true)
    }

    // MARK: Transitions

    func testAllEighteenTransitionsExportWithoutBlackFramesAtCuts() async throws {
        let names = ["uhd60_portrait.mov", "uhd60_landscape.mov", "clip25.mp4", "rotated.mov", "speech.mov"]
        var (p, store, a) = try await Self.project(names)
        let kinds = TransitionKind.allCases
        XCTAssertEqual(kinds.count, 18)
        for i in 0...kinds.count {
            var c = Self.clip(p, a[i % a.count], seconds: 1.2, start: Double(i / a.count) * 1.3)
            if i > 0 { c.transitionIn = Transition(kind: kinds[i - 1], duration: 0.4) }
            p.mainTrack.append(c)
        }
        let settings = ExportSettings(resolution: .p720, fps: 30, codec: .h264)
        let (url, facts, peak) = try await QAExport.run(p, store: store, settings: settings, name: "transitions")
        QAExport.check(facts, project: p, settings: settings, expectAudio: true)
        let gen = ExportInspector.generator(url)
        let slots = Timeline.mainLayout(p.mainTrack)
        var rows: [String] = []
        for slot in slots.dropFirst() {
            let kind = kinds[slot.index - 1]
            XCTAssertEqual(slot.overlapIn, 0.4, accuracy: 0.01, "\(kind.rawValue) keeps its length")
            let times: [(String, Double)] = [("before", slot.start - 0.05), ("start", slot.start), ("mid", slot.start + slot.overlapIn / 2),
                                             ("end", slot.start + slot.overlapIn), ("after", slot.start + slot.overlapIn + 0.05)]
            var lumas: [String] = []
            for (label, t) in times {
                let image = try await ExportInspector.frame(gen, at: t)
                let l = ExportInspector.luma(image)
                lumas.append("\(label)=\(String(format: "%.3f", l))")
                if label == "mid" { QAReport.save(image, name: "transition-\(slot.index)-\(kind.rawValue)", in: self) }
                let dipsByDesign = (kind == .fadeBlack) && label != "before" && label != "after"
                if !dipsByDesign { XCTAssertGreaterThan(l, 0.03, "black frame at \(kind.rawValue) \(label) (t=\(t))") }
            }
            rows.append("\(kind.rawValue): " + lumas.joined(separator: " "))
        }
        QAReport.record("transitions", ["rows": rows, "peakMB": peak, "facts": facts.description])
    }

    // MARK: Export matrix

    func testExportMatrixEveryResolutionFrameRateAndCodec() async throws {
        // Every size, frame rate and codec: the iOS 16 simulator's software HEVC needs well over ten minutes for these.
        executionTimeAllowance = 30 * 60
        var (p, store, a) = try await Self.project(["uhd60_portrait.mov", "music.m4a"])
        p.mainTrack = [Self.clip(p, a[0], seconds: 2)]
        _ = p.updateMain(p.mainTrack[0].id) { $0.audio.muted = true }
        _ = p.addAudio(a[1], role: .music, at: 0, maxDuration: 2)
        var rows: [String] = []
        for resolution in ExportSettings.Resolution.allCases {
            for fps in ExportSettings.frameRates {
                for codec in ExportSettings.Codec.allCases {
                    // What the export screen would make from this choice (4K 60 fps H.264 becomes HEVC).
                    let s = ExportCapabilities.supported(ExportSettings(resolution: resolution, fps: fps, codec: codec), keep: .fps)
                    let name = "matrix-\(resolution.title)-\(fps)-\(codec.rawValue)"
                    let (url, facts, peak) = try await QAExport.run(p, store: store, settings: s, name: name)
                    QAExport.check(facts, project: p, settings: s, expectAudio: true)
                    let mid = try await ExportInspector.frame(ExportInspector.generator(url), at: 1)
                    XCTAssertGreaterThan(ExportInspector.luma(mid), 0.03, "\(name) has a picture")
                    let supported = ExportCapabilities.supported(s)
                    rows.append("\(name) -> \(supported.resolution.title) \(supported.fps) \(supported.codec.title): \(facts) peak=\(Int(peak))MB")
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
        QAReport.record("export-matrix", ["rows": rows, "canUseHEVC": ExportCapabilities.canUseHEVC, "canExport4K": ExportCapabilities.canExport4K])
    }

    /// The full QA project (4K portrait and landscape, rotated, HDR, photo, title, sticker, PiP, music with beats)
    /// through the export screen's controller, then saved to Photos.
    func testFullProjectThroughExportControllerAndSaveToPhotos() async throws {
        guard let folder = QAFixtures.folder else { throw XCTSkip("No QA footage (MT_FIXTURES is not set)") }
        UserDefaults.standard.set(folder.path, forKey: "mtFixtures")
        defer { UserDefaults.standard.removeObject(forKey: "mtFixtures") }
        let library = ProjectLibrary(store: ProjectStore(root: TestMedia.tempDir()))
        let p = try await DebugProjects.makeQAProject(in: library)
        XCTAssertGreaterThanOrEqual(p.mainTrack.count, 5)
        let controller = ExportController()
        // 4K H.264: the simulator has no hardware HEVC encoder, so 4K HEVC runs about ten times slower than on a
        // device (2 s of 4K 60 fps HEVC took over 5 minutes on CI); the HEVC paths are covered by the export matrix.
        controller.settings = ExportSettings(resolution: .p2160, fps: 30, codec: .h264)
        let memory = QAMemory()
        controller.start(project: p, store: library.store)
        let started = Date()
        var finished: URL?
        while Date().timeIntervalSince(started) < 900 {
            if case .finished(let url) = controller.phase { finished = url; break }
            if case .failed(let message) = controller.phase { XCTFail("export failed: \(message)"); break }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        let peak = memory.stop()
        let url = try XCTUnwrap(finished, "export did not finish (\(controller.phase))")
        let facts = try await ExportInspector.inspect(url)
        QAExport.check(facts, project: p, settings: controller.settings, expectAudio: true)
        let gen = ExportInspector.generator(url)
        for slot in Timeline.mainLayout(p.mainTrack) {
            for t in [slot.start, slot.start + slot.overlapIn, slot.end - 0.04] {
                let image = try await ExportInspector.frame(gen, at: min(t, p.duration - 0.04))
                XCTAssertGreaterThan(ExportInspector.luma(image), 0.03, "black frame at \(t)")
            }
        }
        QAReport.save(try await ExportInspector.frame(gen, at: 2.2), name: "full-export", in: self)
        var saved = "not tried"
        do {
            try await ExportController.saveToPhotos(url)
            saved = "saved"
        } catch {
            saved = MTEngineError.describe(error)
        }
        QAReport.record("full-export", ["facts": facts.description, "seconds": Date().timeIntervalSince(started), "peakMB": peak, "photos": saved])
        XCTAssertEqual(saved, "saved", "save to Photos (photos-add is granted on the simulator)")
    }

    // MARK: Autosave

    func testAutosaveAndReopenKeepsEveryEdit() async throws {
        let qa = try QAEditor.make()
        try await qa.importFiles(["uhd60_landscape.mov", "photo.heic"], to: .main)
        let m = qa.model
        try await qa.seek(0.5)
        m.addText(TextPreset.all[2])
        m.addSticker(.crown)
        m.setAspect(.square1x1)
        m.setBackground(.color(RGBA(r: 0.1, g: 0.2, b: 0.3, a: 1)))
        m.setTransition(.spin, clipID: m.project.mainTrack[1].id)
        _ = m.edit("Speed") { p in p.updateMain(p.mainTrack[0].id) { $0.setSpeed(rate: 1.5) } }
        // The autosave is coalesced (0.8 s) and written off the main thread, so wait for the file itself, read by a
        // fresh library as a relaunch would.
        let fresh = { try? ProjectLibrary(store: qa.library.store).load(m.project.id) }
        var difference: String? = "no project file yet"
        do {
            try await QAWait.until(timeout: 30, "autosave on disk") {
                guard let p = fresh() else { return false }
                difference = jsonRoundTripDifference(p.mainTrack, m.project.mainTrack).map { "mainTrack" + $0 }
                    ?? jsonRoundTripDifference(p.overlays, m.project.overlays).map { "overlays" + $0 }
                    ?? jsonRoundTripDifference(p.canvas, m.project.canvas).map { "canvas" + $0 }
                return difference == nil
            }
        } catch {
            XCTFail("The saved project still differs at \(difference ?? "nothing")")
            throw error
        }
        let reopened = try ProjectLibrary(store: qa.library.store).load(m.project.id)
        XCTAssertNil(jsonRoundTripDifference(reopened.mainTrack, m.project.mainTrack))
        XCTAssertNil(jsonRoundTripDifference(reopened.overlays, m.project.overlays))
        XCTAssertNil(jsonRoundTripDifference(reopened.canvas, m.project.canvas))
        XCTAssertEqual(reopened.media.count, m.project.media.count)
        for asset in reopened.media {
            XCTAssertTrue(FileManager.default.fileExists(atPath: qa.library.store.mediaURL(for: asset, in: reopened.id).path), "media \(asset.displayName) kept")
        }
        m.close()
        let afterClose = try ProjectLibrary(store: qa.library.store).load(m.project.id)
        XCTAssertEqual(afterClose.overlays.count, m.project.overlays.count, "closing keeps the edits")
    }

    // MARK: Captions and voiceover

    func testAutoCaptionsOnSpeech() async throws {
        let availability = CaptionGenerator.currentAvailability(locale: Locale(identifier: "en-US"))
        let status = SFSpeechRecognizer.authorizationStatus()
        let onDevice = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))?.supportsOnDeviceRecognition ?? false
        QAReport.record("captions-availability", ["availability": "\(availability)", "auth": status.rawValue, "onDevice": onDevice])
        guard case .available = availability else {
            throw XCTSkip("Captions are not available here (\(availability), auth \(status.rawValue), on-device \(onDevice)); the panel hides the button and explains why")
        }
        var (p, store, a) = try await Self.project(["speech.mov"])
        p.mainTrack = [Self.clip(p, a[0], seconds: a[0].duration)]
        let lines = try await CaptionGenerator.generate(project: p, store: store, locale: Locale(identifier: "en-US"))
        let heard = lines.map(\.text).joined(separator: " ").lowercased()
        let truth = try String(contentsOf: try QAFixtures.url("speech.txt"), encoding: .utf8).lowercased()
        let words = Set(truth.split { !$0.isLetter }.map(String.init))
        let got = Set(heard.split { !$0.isLetter }.map(String.init))
        let overlap = Double(words.intersection(got).count) / Double(max(1, words.count))
        QAReport.record("captions", ["lines": lines.count, "heard": heard, "overlap": overlap])
        XCTAssertGreaterThan(overlap, 0.6, "captions match the spoken words: \(heard)")
    }

    func testVoiceoverRecordsWhilePreviewPlays() async throws {
        let qa = try QAEditor.make()
        try await qa.importFiles(["uhd60_portrait.mov"], to: .main)
        let m = qa.model
        try await qa.seek(0.5)
        guard await VoiceoverRecorder.requestPermission() else { throw XCTSkip("microphone permission not granted on this simulator") }
        m.startVoiceover()
        XCTAssertFalse(m.canExport == true && m.countdown != nil, "Export waits during the countdown")
        try await QAWait.until(timeout: 15, "countdown") { m.countdown == nil && (m.isRecordingVoiceover || m.notice != nil) }
        guard m.isRecordingVoiceover else {
            throw XCTSkip("recording could not start on this runner (no audio input): \(m.notice ?? "")")
        }
        XCTAssertFalse(m.canExport, "Export is disabled while recording")
        XCTAssertTrue(m.playback.isPlaying, "the preview plays while recording")
        try await Task.sleep(nanoseconds: 2_000_000_000)
        m.stopVoiceover()
        try await QAWait.until(timeout: 15, "voiceover clip") { m.project.audio.contains { $0.role == .voiceover } }
        let vo = try XCTUnwrap(m.project.audio.first { $0.role == .voiceover })
        XCTAssertEqual(vo.start, 0.5, accuracy: 0.1, "the take starts where the playhead was")
        XCTAssertEqual(vo.duration, 2, accuracy: 0.8)
        XCTAssertTrue(m.canExport)
        QAReport.record("voiceover", ["start": vo.start, "duration": vo.duration])
    }

    // MARK: Long 4K project (MT_LONG=1)

    func testTenMinute4KProjectMemoryAndExport() async throws {
        guard QAFixtures.isLongRun else { throw XCTSkip("long run only (MT_LONG=1)") }
        var (p, store, a) = try await Self.project(["uhd60_landscape.mov", "uhd60_portrait.mov", "music.m4a"])
        var i = 0
        while p.duration < 610 {
            var c = Self.clip(p, a[i % 2], seconds: 7.5, start: 0.2)
            if i > 0 && i % 4 == 0 { c.transitionIn = Transition(kind: .crossDissolve, duration: 0.5) }
            p.mainTrack.append(c)
            i += 1
        }
        _ = p.addAudio(a[2], role: .music, at: 0)
        let memory = QAMemory()
        let playback = PlaybackController(store: store)
        playback.update(project: p)
        try await QAWait.until(timeout: 300, "long preview") { playback.duration > 600 }
        for k in 0..<25 {
            playback.seek(to: Double(k) * 24.4, precise: true)
            try await Task.sleep(nanoseconds: 150_000_000)
        }
        playback.play()
        try await Task.sleep(nanoseconds: 4_000_000_000)
        playback.pause()
        let previewPeak = memory.stop()
        let settings = ExportSettings(resolution: .p1080, fps: 30, codec: .hevc)
        let (_, facts, exportPeak) = try await QAExport.run(p, store: store, settings: settings, name: "long-4k")
        QAExport.check(facts, project: p, settings: settings, expectAudio: true)
        QAReport.record("long-4k", ["clips": p.mainTrack.count, "duration": p.duration, "previewPeakMB": previewPeak, "exportPeakMB": exportPeak])
        XCTAssertLessThan(previewPeak, 1500, "preview of a 10 minute 4K project stays under 1.5 GB")
        XCTAssertLessThan(exportPeak, 1500, "export of a 10 minute 4K project stays under 1.5 GB")
    }
}
