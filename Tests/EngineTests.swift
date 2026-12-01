import XCTest
import AVFoundation
import CoreImage
import Speech
@testable import Montara

final class CompositionTests: XCTestCase {
    /// Two videos (second at 2x with a dissolve), a photo, a PiP overlay and a WAV on an audio lane.
    private func makeProject() async throws -> (TestProjectFixture, MediaAsset) {
        var fx = try await TestProjectFixture.make()
        let photoData = try XCTUnwrap(TestMedia.pngData(width: 400, height: 300))
        let photo = try MediaImporter.importPhotoData(photoData, ext: "png", displayName: "Photo", into: fx.project.id, store: fx.store)
        let wavURL = TestMedia.tempDir().appendingPathComponent("tone.wav")
        try TestMedia.makeWAV(at: wavURL, seconds: 1.5) { i in sin(Double(i) * 0.06) * 0.5 }
        let wav = try await MediaImporter.importLocalFile(wavURL, kind: .audio, displayName: "Tone", into: fx.project.id, store: fx.store)
        fx.project.media += [photo, wav]
        var c1 = fx.project.makeClip(for: fx.video)
        c1.audio.fadeIn = 0.2
        var c2 = fx.project.makeClip(for: fx.video)
        c2.setSpeed(rate: 2)
        c2.transitionIn = Transition(kind: .crossDissolve, duration: 0.5)
        var c3 = fx.project.makeClip(for: photo)
        c3.sourceDuration = 1.5
        fx.project.mainTrack = [c1, c2, c3]
        var pip = fx.project.makeClip(for: fx.video)
        pip.sourceDuration = 1
        fx.project.addOverlay(.media(pip), at: 0.5, duration: 1)
        fx.project.addOverlay(.text(TextContent(text: "Hello")), at: 0, duration: 2)
        let audioID = fx.project.addAudio(wav, role: .music, at: 1, maxDuration: 1)
        _ = fx.project.updateAudio(audioID) { a in a.fadeIn = 0.5; a.fadeOut = 0.25 }
        return (fx, wav)
    }

    func testCompositionTimingMatchesTimeline() async throws {
        let (fx, _) = try await makeProject()
        let p = fx.project
        // 0-2 clip 1; 1.5-2.5 clip 2 (2 s at 2x = 1 s, 0.5 s dissolve); 2.5-4 photo.
        XCTAssertEqual(p.duration, 4, accuracy: 1e-9)
        let built = try await CompositionBuilder.build(p, store: fx.store, purpose: .preview)
        XCTAssertEqual(built.duration, 4, accuracy: 1e-9)
        XCTAssertEqual(built.composition.duration.seconds, 4, accuracy: 1.0 / 600 * 2)
        XCTAssertEqual(built.renderSize, AspectRatio.portrait9x16.renderSize(shortSide: 720))

        let video = built.composition.tracks(withMediaType: .video)
        XCTAssertEqual(video.count, 3, "main A, main B and one picture-in-picture track")
        let mainA = try XCTUnwrap(built.layout.mainVideo[p.mainTrack[0].id])
        let mainB = try XCTUnwrap(built.layout.mainVideo[p.mainTrack[1].id])
        XCTAssertNotEqual(mainA, mainB, "neighbouring clips alternate tracks so the transition can overlap")
        XCTAssertEqual(built.layout.mainVideo[p.mainTrack[2].id], mainA)

        // The 2x clip: 2 s of source mapped onto 1 s starting at 1.5 s.
        let trackB = try XCTUnwrap(video.first { $0.trackID == mainB } as? AVCompositionTrack)
        let seg = try XCTUnwrap(trackB.segment(forTrackTime: .mt(2.0)))
        XCTAssertEqual(seg.timeMapping.target.start.seconds, 1.5, accuracy: 0.002)
        XCTAssertEqual(seg.timeMapping.target.duration.seconds, 1.0, accuracy: 0.002)
        XCTAssertEqual(seg.timeMapping.source.duration.seconds, 2.0, accuracy: 0.02)

        // The photo is covered by the scaled filler on track A from 2.5 s to 4 s.
        let trackA = try XCTUnwrap(video.first { $0.trackID == mainA } as? AVCompositionTrack)
        let photoSeg = try XCTUnwrap(trackA.segment(forTrackTime: .mt(3.0)))
        XCTAssertFalse(photoSeg.isEmpty)
        XCTAssertEqual(photoSeg.timeMapping.target.start.seconds, 2.5, accuracy: 0.002)
        XCTAssertEqual(photoSeg.timeMapping.target.duration.seconds, 1.5, accuracy: 0.002)

        // Overlay video at 0.5...1.5.
        let pipID = try XCTUnwrap(built.layout.overlayVideo[p.overlays[0].id])
        let pipTrack = try XCTUnwrap(video.first { $0.trackID == pipID } as? AVCompositionTrack)
        let pipSeg = try XCTUnwrap(pipTrack.segment(forTrackTime: .mt(1.0)))
        XCTAssertEqual(pipSeg.timeMapping.target.start.seconds, 0.5, accuracy: 0.002)
        XCTAssertEqual(pipSeg.timeMapping.target.duration.seconds, 1.0, accuracy: 0.002)

        // Music lane: 1.0...2.0.
        let laneID = try XCTUnwrap(built.layout.audioLane[p.audio[0].id])
        let laneTrack = try XCTUnwrap(built.composition.tracks(withMediaType: .audio).first { $0.trackID == laneID } as? AVCompositionTrack)
        let laneSeg = try XCTUnwrap(laneTrack.segment(forTrackTime: .mt(1.5)))
        XCTAssertEqual(laneSeg.timeMapping.target.start.seconds, 1.0, accuracy: 0.002)
        XCTAssertEqual(laneSeg.timeMapping.target.duration.seconds, 1.0, accuracy: 0.01)

        // Instructions cover the whole timeline without gaps, and the dissolve range asks for both main tracks.
        let instructions = built.videoComposition.instructions.compactMap { $0 as? MTInstruction }
        XCTAssertEqual(instructions.count, built.videoComposition.instructions.count)
        XCTAssertEqual(instructions.first?.timeRange.start, .zero)
        for i in 1..<instructions.count {
            XCTAssertEqual(instructions[i].timeRange.start, instructions[i - 1].timeRange.end)
        }
        XCTAssertGreaterThanOrEqual(instructions.last?.timeRange.end ?? .zero, built.composition.duration)
        let dissolve = try XCTUnwrap(instructions.first { $0.timeRange.containsTime(.mt(1.75)) })
        let ids = (dissolve.requiredSourceTrackIDs ?? []).compactMap { ($0 as? NSNumber)?.int32Value }
        XCTAssertTrue(ids.contains(mainA) && ids.contains(mainB))
        XCTAssertEqual(built.videoComposition.frameDuration, CMTime(value: 1, timescale: 30))
    }

    func testAudioMixHasFadeRamps() async throws {
        let (fx, _) = try await makeProject()
        let built = try await CompositionBuilder.build(fx.project, store: fx.store, purpose: .preview)
        let mix = try XCTUnwrap(built.audioMix)
        let laneID = try XCTUnwrap(built.layout.audioLane[fx.project.audio[0].id])
        let params = try XCTUnwrap(mix.inputParameters.first { $0.trackID == laneID })
        var start: Float = -1, end: Float = -1
        var range = CMTimeRange.zero
        XCTAssertTrue(params.getVolumeRamp(for: .mt(1.0), startVolume: &start, endVolume: &end, timeRange: &range))
        XCTAssertEqual(start, 0, accuracy: 0.001, "fade in starts silent")
        XCTAssertTrue(params.getVolumeRamp(for: .mt(1.6), startVolume: &start, endVolume: &end, timeRange: &range))
        XCTAssertEqual(start, 1, accuracy: 0.001)
        XCTAssertTrue(params.getVolumeRamp(for: .mt(1.99), startVolume: &start, endVolume: &end, timeRange: &range))
        XCTAssertEqual(end, 0, accuracy: 0.05, "fade out ends silent")
    }

    func testVisualChangeRefreshesWithoutRebuildingTracks() async throws {
        let (fx, _) = try await makeProject()
        let built = try await CompositionBuilder.build(fx.project, store: fx.store, purpose: .preview)
        var p = fx.project
        p.mainTrack[0].visual.adjustments.exposure = 0.5
        p.mainTrack[1].transitionIn?.kind = .wipeLeft
        XCTAssertNotNil(CompositionBuilder.refreshed(built, project: p, store: fx.store, purpose: .preview))
        p.mainTrack[1].setSpeed(rate: 1)
        XCTAssertNil(CompositionBuilder.refreshed(built, project: p, store: fx.store, purpose: .preview), "speed changes rebuild the tracks")
    }

    func testEmptyProjectIsAPlainError() async {
        do {
            _ = try await CompositionBuilder.build(Project(name: "Empty"), store: ProjectStore(root: TestMedia.tempDir()), purpose: .preview)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? MTEngineError, .emptyProject)
            XCTAssertFalse(error.localizedDescription.isEmpty)
        }
    }

    func testRenderedFrameShowsTheClip() async throws {
        let fx = try await TestProjectFixture.make()
        var p = fx.project
        var clip = p.makeClip(for: fx.video)
        clip.visual.fit = .fill
        p.mainTrack = [clip]
        let built = try await CompositionBuilder.build(p, store: fx.store, purpose: .preview)
        let gen = AVAssetImageGenerator(asset: built.composition)
        gen.videoComposition = built.videoComposition
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        let frame = try await gen.image(at: .mt(0.1)).image
        XCTAssertEqual(frame.width, Int(built.renderSize.width))
        let mean = TestMedia.meanColor(frame)
        XCTAssertGreaterThan(mean.r, 0.6, "first frames of the ramp are red")
        XCTAssertLessThan(mean.b, 0.3)
    }
}

final class ExportTests: XCTestCase {
    func testExportEndToEnd() async throws {
        var fx = try await TestProjectFixture.make()
        fx.project.mainTrack = [fx.project.makeClip(for: fx.video)]
        XCTAssertNotNil(fx.project.splitMain(at: 1.0))
        XCTAssertTrue(fx.project.updateMain(fx.project.mainTrack[1].id) { c in
            c.setSpeed(rate: 2)
            c.transitionIn = Transition(kind: .crossDissolve, duration: 0.3)
        })
        fx.project.addOverlay(.text(TextContent(text: "Montara")), at: 0.2, duration: 1)
        let settings = ExportSettings(resolution: .p720, fps: 30, codec: .h264)
        let built = try await CompositionBuilder.build(fx.project, store: fx.store, purpose: .export(settings))
        let out = TestMedia.tempDir().appendingPathComponent("export.mp4")
        try await VideoExporter().export(built, settings: settings, to: out)
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.path))
        let asset = AVURLAsset(url: out)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, fx.project.duration, accuracy: 1.0 / 30 + 0.001)
        let track = try await XCTUnwrapAsync(try await asset.loadTracks(withMediaType: .video).first)
        let size = try await track.load(.naturalSize)
        XCTAssertEqual(size, AspectRatio.portrait9x16.renderSize(shortSide: 720))
    }

    @MainActor
    func testEstimatesAndFileNames() {
        let s = ExportSettings(resolution: .p1080, fps: 30, codec: .h264)
        XCTAssertGreaterThan(s.estimatedBytes(duration: 10), 1_000_000)
        var hevc = s
        hevc.codec = .hevc
        XCTAssertLessThan(hevc.estimatedBytes(duration: 10), s.estimatedBytes(duration: 10))
        XCTAssertTrue(s.estimatedSizeText(duration: 10).hasPrefix("About"))
        let name = ExportController.fileName(for: "My/Trip: day 1")
        XCTAssertFalse(name.contains("/"))
        XCTAssertTrue(name.hasSuffix(".mp4"))
        XCTAssertEqual(ExportCapabilities.supported(ExportSettings(resolution: .p720, fps: 50, codec: .h264)).fps, 30)
    }
}

func XCTUnwrapAsync<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) async throws -> T {
    try XCTUnwrap(value, file: file, line: line)
}

final class StorageTests: XCTestCase {
    @MainActor
    func testSaveLoadRoundTripDuplicateAndDamaged() async throws {
        let store = ProjectStore(root: TestMedia.tempDir())
        let library = ProjectLibrary(store: store)
        var p = try library.create(name: "Trip", aspect: .landscape16x9)
        let src = TestMedia.tempDir().appendingPathComponent("clip.mov")
        try await TestMedia.makeVideo(at: src, seconds: 1)
        let media = try await MediaImporter.importLocalFile(src, kind: .video, displayName: "Clip", into: p.id, store: store)
        p.media.append(media)
        p.mainTrack.append(p.makeClip(for: media))
        p.addOverlay(.text(TextContent(text: "Hi")), at: 0, duration: 1)
        library.scheduleSave(p)
        library.flushPendingSaves()

        let reopened = ProjectLibrary(store: store)
        XCTAssertEqual(reopened.projects.count, 1)
        XCTAssertEqual(reopened.projects.first?.aspect, .landscape16x9)
        XCTAssertEqual(reopened.projects.first?.duration ?? 0, 1, accuracy: 0.01)
        var loaded = try reopened.load(p.id)
        loaded.modifiedAt = p.modifiedAt
        XCTAssertEqual(loaded, p)

        let copy = try reopened.duplicate(p.id)
        XCTAssertNotEqual(copy.id, p.id)
        XCTAssertEqual(copy.name, "Trip copy")
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.mediaURL(for: media, in: copy.id).path), "duplicate copies media")

        // A damaged project is listed, never overwritten.
        let damagedID = UUID()
        try FileManager.default.createDirectory(at: store.folder(damagedID), withIntermediateDirectories: true)
        let garbage = Data("{\"name\": \"Broken\", \"mainTrack\": 7}".utf8)
        try garbage.write(to: store.projectFile(damagedID))
        reopened.reload()
        let row = try XCTUnwrap(reopened.projects.first { $0.id == damagedID })
        XCTAssertTrue(row.isDamaged)
        XCTAssertEqual(row.name, "Broken")
        XCTAssertThrowsError(try reopened.load(damagedID))
        var fake = Project(name: "Overwrite")
        fake.id = damagedID
        reopened.save(fake)
        reopened.flushPendingSaves()
        XCTAssertEqual(try Data(contentsOf: store.projectFile(damagedID)), garbage)

        // Purge removes only unused media.
        var edited = try reopened.load(p.id)
        edited.mainTrack.removeAll()
        let purged = reopened.purgeUnusedMedia(edited)
        reopened.flushPendingSaves()
        XCTAssertTrue(purged.media.isEmpty)
        reopened.delete(copy.id)
        XCTAssertNil(reopened.projects.first { $0.id == copy.id })
    }
}

final class ImportTests: XCTestCase {
    func testProbeVideoAudioAndPhotoDownscale() async throws {
        let store = ProjectStore(root: TestMedia.tempDir())
        let id = UUID()
        let src = TestMedia.tempDir().appendingPathComponent("v.mov")
        try await TestMedia.makeVideo(at: src, width: 320, height: 240, seconds: 2)
        let v = try await MediaImporter.importLocalFile(src, kind: .video, displayName: "V", into: id, store: store)
        XCTAssertEqual(v.kind, .video)
        XCTAssertEqual(v.duration, 2, accuracy: 0.05)
        XCTAssertEqual(v.pixelWidth, 320)
        XCTAssertEqual(v.pixelHeight, 240)
        XCTAssertFalse(v.hasAudio)
        XCTAssertEqual(v.frameRate, 30, accuracy: 0.5)

        let wav = TestMedia.tempDir().appendingPathComponent("a.wav")
        try TestMedia.makeWAV(at: wav, seconds: 1) { i in sin(Double(i) * 0.05) }
        let result = await MediaImporter.importFiles([wav], into: id, store: store, audioOnly: true)
        XCTAssertTrue(result.failures.isEmpty, "\(result.failures)")
        XCTAssertEqual(result.assets.first?.kind, .audio)
        XCTAssertEqual(result.assets.first?.duration ?? 0, 1, accuracy: 0.05)

        let big = try XCTUnwrap(TestMedia.pngData(width: 5000, height: 100))
        let photo = try MediaImporter.importPhotoData(big, ext: "png", displayName: "Wide", into: id, store: store)
        XCTAssertEqual(photo.pixelWidth, 4096)
        XCTAssertTrue(photo.fileName.hasSuffix(".jpg"))

        let text = TestMedia.tempDir().appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: text)
        let bad = await MediaImporter.importFiles([text], into: id, store: store)
        XCTAssertTrue(bad.assets.isEmpty)
        XCTAssertEqual(bad.failures.count, 1)
    }
}

final class ToolTests: XCTestCase {
    func testLUTParseValidAndInvalid() throws {
        var lines = ["# identity", "TITLE \"Test look\"", "LUT_3D_SIZE 2", "DOMAIN_MIN 0 0 0", "DOMAIN_MAX 1 1 1"]
        for b in 0..<2 { for g in 0..<2 { for r in 0..<2 { lines.append("\(r).0 \(g).0 \(b).0") } } }
        let cube = try LUTLoader.parse(lines.joined(separator: "\n"))
        XCTAssertEqual(cube.title, "Test look")
        XCTAssertEqual(cube.dimension, 2)
        XCTAssertEqual(cube.data.count, 2 * 2 * 2 * 4 * MemoryLayout<Float>.size)

        XCTAssertThrowsError(try LUTLoader.parse("LUT_3D_SIZE 2\n0 0 0\n1 1 1"), "too few values")
        XCTAssertThrowsError(try LUTLoader.parse("LUT_1D_SIZE 16\n0 0 0"), "1D LUTs are rejected")
        XCTAssertThrowsError(try LUTLoader.parse("0 0 0\n1 1 1"), "no size line")
        XCTAssertThrowsError(try LUTLoader.parse("LUT_3D_SIZE 2\n0 0\n"), "short colour line")
        XCTAssertThrowsError(try LUTLoader.parse("LUT_3D_SIZE 99"), "size out of range")
        do {
            _ = try LUTLoader.parse("LUT_3D_SIZE 2\n0 0 0")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("8 were expected"), error.localizedDescription)
        }

        // Import copies into luts/.
        let store = ProjectStore(root: TestMedia.tempDir())
        let url = TestMedia.tempDir().appendingPathComponent("look.cube")
        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        let asset = try LUTLoader.importLUT(from: url, into: UUID(), store: store)
        XCTAssertEqual(asset.dimension, 2)
        XCTAssertEqual(asset.displayName, "Test look")
    }

    func testReverseRenderFlipsTime() async throws {
        let src = TestMedia.tempDir().appendingPathComponent("ramp.mov")
        try await TestMedia.makeVideo(at: src, seconds: 2)
        let out = TestMedia.tempDir().appendingPathComponent("reversed.mov")
        let reported = ProgressBox()
        try await ReverseRenderer.reverse(source: src, to: out) { reported.set($0) }
        XCTAssertEqual(reported.value, 1, accuracy: 1e-9)
        let srcDuration = try await AVURLAsset(url: src).load(.duration).seconds
        let outDuration = try await AVURLAsset(url: out).load(.duration).seconds
        XCTAssertEqual(outDuration, srcDuration, accuracy: 1.0 / 30 + 0.001)
        let lastSource = try await FrameGrabber.frame(at: srcDuration - 1.0 / 30, of: src)
        let firstReversed = try await FrameGrabber.frame(at: 0, of: out)
        let a = TestMedia.meanColor(lastSource), b = TestMedia.meanColor(firstReversed)
        XCTAssertEqual(a.r, b.r, accuracy: 0.08)
        XCTAssertEqual(a.b, b.b, accuracy: 0.08)
        XCTAssertGreaterThan(b.b, 0.7, "the reversed copy starts on the blue end")
    }

    func testFreezeFrame() async throws {
        var fx = try await TestProjectFixture.make()
        fx.project.mainTrack = [fx.project.makeClip(for: fx.video)]
        fx.project.mainTrack[0].visual.lookID = "velvet"
        let frame = try await FrameGrabber.grabFreezeFrame(project: fx.project, at: 1.0, store: fx.store)
        XCTAssertEqual(frame.kind, .photo)
        XCTAssertEqual(frame.pixelWidth, 320)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fx.store.mediaURL(for: frame, in: fx.project.id).path))
        fx.project.media.append(frame)
        let id = fx.project.insertFreezeFrame(frame, at: 1.0, duration: 2)
        XCTAssertNotNil(id)
        XCTAssertEqual(fx.project.mainTrack.count, 3)
        XCTAssertTrue(fx.project.mainTrack[1].isPhoto)
        XCTAssertEqual(fx.project.mainTrack[1].visual.lookID, "velvet")
        let image = try XCTUnwrap(ImageFiles.downsampled(fx.store.mediaURL(for: frame, in: fx.project.id), maxPixel: 64))
        let mean = TestMedia.meanColor(image)
        // Halfway through the red→blue ramp.
        XCTAssertEqual(mean.r, 0.5, accuracy: 0.15)
        XCTAssertEqual(mean.b, 0.5, accuracy: 0.15)
    }

    func testBeatDetectorOnSyntheticPeaksAndClickTrack() async throws {
        // Peaks: a click every 0.5 s with a short decay, quiet noise elsewhere.
        var peaks = [Float](repeating: 0.02, count: 800)
        var expected: [Double] = []
        for k in 0..<16 {
            let i = 25 + k * 50
            expected.append(Double(i) / 100)
            peaks[i] = 0.9; peaks[i + 1] = 0.5; peaks[i + 2] = 0.25
        }
        let beats = BeatDetector.detect(peaks: peaks, peaksPerSecond: 100)
        XCTAssertEqual(beats.count, expected.count)
        for (b, e) in zip(beats, expected) { XCTAssertEqual(b, e, accuracy: 0.011) }
        XCTAssertTrue(BeatDetector.detect(peaks: [Float](repeating: 0, count: 500), peaksPerSecond: 100).isEmpty)

        let wav = TestMedia.tempDir().appendingPathComponent("clicks.wav")
        let clicks = try TestMedia.clickTrack(at: wav, seconds: 4, first: 0.25, interval: 0.5)
        let cache = WaveformCache(folder: TestMedia.tempDir())
        let wave = try await cache.waveform(for: wav)
        XCTAssertEqual(wave.duration, 4, accuracy: 0.05)
        let again = try await cache.waveform(for: wav)
        XCTAssertEqual(again, wave)
        let detected = BeatDetector.detect(peaks: wave.peaks, peaksPerSecond: wave.peaksPerSecond)
        XCTAssertEqual(detected.count, clicks.count)
        for (d, c) in zip(detected, clicks) { XCTAssertEqual(d, c, accuracy: 0.03) }
    }

    func testCaptionGateAndLines() {
        let gate = CaptionGenerator.availability
        XCTAssertEqual(gate(.authorized, true, true, true, "English"), .available)
        XCTAssertEqual(gate(.authorized, true, false, true, "English"), .notSupported(language: "English"),
                       "no server fallback when on-device recognition is missing")
        XCTAssertEqual(gate(.authorized, false, false, false, "Klingon"), .notSupported(language: "Klingon"))
        XCTAssertEqual(gate(.authorized, true, true, false, "English"), .temporarilyUnavailable)
        XCTAssertEqual(gate(.denied, true, true, true, "English"), .denied)
        XCTAssertEqual(gate(.restricted, true, true, true, "English"), .denied)
        XCTAssertEqual(gate(.notDetermined, true, true, true, "English"), .needsPermission)
        XCTAssertEqual(gate(.notDetermined, true, false, true, "English"), .notSupported(language: "English"))
        XCTAssertNotNil(CaptionAvailability.notSupported(language: "English").message)

        let words = (0..<14).map { i in TimedWord(text: i == 3 ? "end." : "w\(i)", start: Double(i) * 0.3, duration: 0.25) }
        let lines = CaptionGenerator.makeLines(words: words)
        XCTAssertEqual(lines.first?.text, "w0 w1 w2 end.", "sentence end breaks a line")
        for l in lines {
            XCTAssertLessThanOrEqual(l.text.split(separator: " ").count, 6)
            XCTAssertLessThanOrEqual(l.end - l.start, 2.5 + 1e-9)
        }
        for i in 1..<lines.count { XCTAssertLessThanOrEqual(lines[i - 1].end, lines[i].start + 1e-9) }
        let paused = CaptionGenerator.makeLines(words: [TimedWord(text: "a", start: 0, duration: 0.2), TimedWord(text: "b", start: 2, duration: 0.2)])
        XCTAssertEqual(paused.count, 2, "a long pause starts a new line")
    }

    func testFontManifestParsing() {
        let json = Data("""
        [{"id":"bricolage","family":"Bricolage Grotesque","postScriptName":"BricolageGrotesque-SemiBold","displayName":"Bricolage","file":"BricolageGrotesque-SemiBold.ttf","licence":"SIL Open Font License 1.1"}]
        """.utf8)
        let list = FontCatalog.parseManifest(json)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.first?.licence, "SIL Open Font License 1.1")
        XCTAssertEqual(FontCatalog.parseManifest(Data("{\"fonts\": []}".utf8)).count, 0)
        XCTAssertEqual(FontCatalog.systemFonts.map(\.id), ["system-regular", "system-bold", "system-serif", "system-rounded", "system-mono"])
        XCTAssertGreaterThan(FontCatalog.font("system-serif", size: 20).pointSize, 19)
        XCTAssertGreaterThan(FontCatalog.font("unknown-font", size: 20).pointSize, 19)
    }
}

final class RendererTests: XCTestCase {
    let canvas = CGSize(width: 360, height: 640)

    func testEveryStickerShapeDraws() {
        for shape in StickerShape.allCases {
            let size = StickerRenderer.naturalSize(shape, canvas: canvas)
            let image = StickerRenderer.render(StickerContent(shape: shape), size: CGSize(width: size.width * 0.5, height: size.height * 0.5))
            XCTAssertNotNil(image, shape.rawValue)
            if let image { XCTAssertGreaterThan(TestMedia.meanAlpha(image), 0.02, "\(shape.rawValue) drew nothing") }
        }
    }

    func testTextRendersEveryStyleAndReveal() {
        for background in TextBackground.allCases {
            for alignment in TextAlignmentOption.allCases {
                var style = TextStyle()
                style.background = background
                style.alignment = alignment
                style.strokeWidth = 4
                style.uppercase = true
                let image = TextRenderer.render(TextContent(text: "Two lines\nof text", style: style), canvas: canvas)
                XCTAssertNotNil(image)
                if let image { XCTAssertGreaterThan(TestMedia.meanAlpha(image), 0.01) }
            }
        }
        let content = TextContent(text: "Hello brave new world")
        XCTAssertNil(TextRenderer.render(TextContent(text: "   "), canvas: canvas))
        XCTAssertEqual(TextRenderer.hiddenRange("Hello world", reveal: .characters(5))?.location, 5)
        XCTAssertEqual(TextRenderer.hiddenRange("Hello brave world", reveal: .words(2))?.location, 12)
        XCTAssertNil(TextRenderer.hiddenRange("Hello", reveal: .full))
        let full = TextRenderer.render(content, canvas: canvas)
        let partial = TextRenderer.render(content, canvas: canvas, reveal: .words(1))
        XCTAssertEqual(full?.width, partial?.width, "reveal keeps the layout")
        if let full, let partial { XCTAssertLessThan(TestMedia.meanAlpha(partial), TestMedia.meanAlpha(full)) }
    }

    func testEveryMotionPresetRendersAtEveryPhase() {
        let plan0 = RenderPlan(renderSize: canvas, background: .color(.black), mains: [], overlays: [], frameRate: 30, isPreview: true)
        XCTAssertEqual(FrameRenderer.shared.render(plan0, time: 0, frames: [:]).extent, CGRect(origin: .zero, size: canvas))
        for preset in MotionPreset.allCases {
            for (i, content) in [RenderOverlay.Content.text(TextContent(text: "Motion test words")),
                                 .sticker(StickerContent(shape: .star))].enumerated() {
                let o = RenderOverlay(id: UUID(), lane: i, start: 0, end: 2, content: content, placement: Placement(base: Transform2D(scale: 0.5)),
                                      animationIn: preset, animationOut: preset, animationDuration: 0.5)
                let plan = RenderPlan(renderSize: canvas, background: .color(.black), mains: [], overlays: [o], frameRate: 30, isPreview: true)
                for t in [0.0, 0.1, 0.25, 1.0, 1.8, 1.99] {
                    let s = Motion.state(in: preset, out: preset, local: t, duration: 2, animation: 0.5)
                    XCTAssertTrue(s.opacity.isFinite && s.scale > 0 && s.dx.isFinite && s.rotation.isFinite, "\(preset) at \(t)")
                    let image = FrameRenderer.shared.render(plan, time: t, frames: [:])
                    XCTAssertEqual(image.extent, CGRect(origin: .zero, size: canvas), "\(preset) at \(t)")
                }
                // Fully visible in the middle (except the text-only reveals on a sticker, which simply show).
                let mid = Motion.state(in: preset, out: preset, local: 1, duration: 2, animation: 0.5)
                XCTAssertEqual(mid, .rest, "\(preset) rests in the middle")
            }
        }
    }

    func testEveryTransitionStartsOnAAndEndsOnB() {
        let rect = CGRect(origin: .zero, size: CGSize(width: 64, height: 96))
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: rect)
        let blue = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: rect)
        for kind in TransitionKind.allCases {
            let start = FrameRenderer.shared.averageColor(Transitions.apply(kind, from: red, to: blue, progress: 0, canvas: rect))
            let end = FrameRenderer.shared.averageColor(Transitions.apply(kind, from: red, to: blue, progress: 1, canvas: rect))
            XCTAssertGreaterThan(start.r, 0.9, "\(kind) at 0")
            XCTAssertGreaterThan(end.b, 0.9, "\(kind) at 1")
            XCTAssertLessThan(end.r, 0.1, "\(kind) at 1")
            let mid = Transitions.apply(kind, from: red, to: blue, progress: 0.5, canvas: rect)
            XCTAssertEqual(mid.extent, rect, "\(kind) mid")
        }
    }

    func testChromaKeyRemovesGreenKeepsOtherColours() {
        let cube = ChromaKeyCube.make(ChromaKey(), dimension: 16)
        XCTAssertEqual(cube.count, 16 * 16 * 16 * 4 * MemoryLayout<Float>.size)
        let rect = CGRect(x: 0, y: 0, width: 32, height: 32)
        let green = CIImage(color: CIColor(red: 0, green: 0.69, blue: 0.25)).cropped(to: rect)
        let skin = CIImage(color: CIColor(red: 0.85, green: 0.62, blue: 0.5)).cropped(to: rect)
        let bg = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: rect)
        let keyedGreen = FrameRenderer.shared.applyChromaKey(green, key: ChromaKey()).composited(over: bg)
        let keyedSkin = FrameRenderer.shared.applyChromaKey(skin, key: ChromaKey()).composited(over: bg)
        let g = FrameRenderer.shared.averageColor(keyedGreen)
        XCTAssertGreaterThan(g.b, 0.9, "green screen shows the background")
        let s = FrameRenderer.shared.averageColor(keyedSkin)
        XCTAssertGreaterThan(s.r, 0.7, "skin tones stay")
    }

    func testColourPipelineChangesTheImage() {
        let rect = CGRect(x: 0, y: 0, width: 32, height: 32)
        let grey = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: rect)
        var visual = VisualSettings()
        visual.adjustments.exposure = 1
        let brighter = FrameRenderer.shared.averageColor(FrameRenderer.shared.applyColor(grey, visual: visual, lutURL: nil, time: 0, preview: false))
        XCTAssertGreaterThan(brighter.r, 0.6)
        visual = VisualSettings()
        visual.adjustments.temperature = 1
        let warm = FrameRenderer.shared.averageColor(FrameRenderer.shared.applyColor(grey, visual: visual, lutURL: nil, time: 0, preview: false))
        XCTAssertGreaterThan(warm.r, warm.b)
        for look in Look.all {
            visual = VisualSettings()
            visual.lookID = look.id
            let out = FrameRenderer.shared.applyColor(grey, visual: visual, lutURL: nil, time: 0, preview: false)
            XCTAssertEqual(out.extent, rect, look.id)
        }
        visual = VisualSettings()
        visual.quarterTurns = 1
        let wide = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 40, height: 20))
        XCTAssertEqual(FrameRenderer.shared.applyGeometry(wide, visual: visual).extent.size, CGSize(width: 20, height: 40))
        visual.quarterTurns = 0
        visual.crop = CropRect(x: 0, y: 0, width: 0.5, height: 1)
        XCTAssertEqual(FrameRenderer.shared.applyGeometry(wide, visual: visual).extent.size, CGSize(width: 20, height: 20))
    }
}

final class KeyframeEngineTests: XCTestCase {
    func testInterpolatesEveryFieldAndEditsAtTime() {
        var p = Placement()
        p.keyframes = [
            TransformKeyframe(time: 0, value: Transform2D(x: 0.2, y: 0.2, scale: 1, rotation: 0, opacity: 1), easing: .linear),
            TransformKeyframe(time: 1, value: Transform2D(x: 0.8, y: 0.6, scale: 2, rotation: 90, opacity: 0), easing: .linear),
        ]
        let mid = p.transform(at: 0.5)
        XCTAssertEqual(mid.x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(mid.y, 0.4, accuracy: 1e-9)
        XCTAssertEqual(mid.scale, 1.5, accuracy: 1e-9)
        XCTAssertEqual(mid.rotation, 45, accuracy: 1e-9)
        XCTAssertEqual(mid.opacity, 0.5, accuracy: 1e-9)
        p.edit(at: 0.5) { $0.scale = 3 }
        XCTAssertEqual(p.keyframes.count, 3)
        XCTAssertEqual(p.transform(at: 0.5).scale, 3, accuracy: 1e-9)
        p.shiftKeyframes(by: 0.5)
        XCTAssertEqual(p.transform(at: 0).scale, 3, accuracy: 1e-9)
        var plain = Placement()
        plain.edit(at: 2) { $0.x = 0.9 }
        XCTAssertTrue(plain.keyframes.isEmpty)
        XCTAssertEqual(plain.base.x, 0.9)
    }

    func testVolumeSampleTimesFollowFadesAndKeyframes() {
        let times = VolumeEnvelope.sampleTimes(duration: 4, fadeIn: 0.5, fadeOut: 0.5,
                                               keyframes: [VolumeKeyframe(time: 2, level: 0.5, easing: .easeInOut), VolumeKeyframe(time: 3, level: 1)])
        XCTAssertEqual(times.first, 0)
        XCTAssertEqual(times.last, 4)
        XCTAssertTrue(times.contains(2))
        XCTAssertTrue(times.contains(0.5))
        XCTAssertTrue(times.filter { $0 > 2 && $0 < 3 }.count >= 5, "eased stretches are sampled densely")
        XCTAssertEqual(times, times.sorted())
    }
}

/// Thread-safe holder for progress callbacks.
final class ProgressBox: @unchecked Sendable {
    private let lock = NSLock()
    private var v: Double = 0
    func set(_ x: Double) { lock.lock(); v = x; lock.unlock() }
    var value: Double { lock.lock(); defer { lock.unlock() }; return v }
}

final class SampleAndPlaybackTests: XCTestCase {
    /// A folder laid out like the app bundle's Samples (two clips, a photo, a click-track "song").
    private func sampleBundle() async throws -> Bundle {
        let root = TestMedia.tempDir()
        let samples = root.appendingPathComponent("Samples", isDirectory: true)
        try FileManager.default.createDirectory(at: samples, withIntermediateDirectories: true)
        try await TestMedia.makeVideo(at: samples.appendingPathComponent("a-harbour.mov"), seconds: 2)
        try await TestMedia.makeVideo(at: samples.appendingPathComponent("b-street.mov"), seconds: 2) { i, n in (30, UInt8(200 * i / max(1, n - 1)), 90) }
        try XCTUnwrap(TestMedia.pngData(width: 640, height: 480)).write(to: samples.appendingPathComponent("c-photo.png"))
        _ = try TestMedia.clickTrack(at: samples.appendingPathComponent("d-music.wav"), seconds: 8, first: 0.2, interval: 0.5)
        return try XCTUnwrap(Bundle(url: root))
    }

    func testSampleProjectBuildsRendersAndExports() async throws {
        let bundle = try await sampleBundle()
        let manifest = SampleProject.manifest(bundle: bundle)
        XCTAssertEqual(manifest.videos.count, 2)
        XCTAssertEqual(manifest.photos.count, 1)
        XCTAssertEqual(manifest.music.count, 1)
        let store = ProjectStore(root: TestMedia.tempDir())
        let base = Project(name: manifest.title)
        let p = try await SampleProject.populate(base, manifest: manifest, store: store, bundle: bundle)
        XCTAssertEqual(p.mainTrack.count, 3, "two clips and the photo")
        XCTAssertNotNil(p.mainTrack[1].transitionIn)
        XCTAssertEqual(p.overlays.filter { $0.text != nil }.count, 1)
        XCTAssertEqual(p.overlays.filter { $0.sticker != nil }.count, 1)
        XCTAssertEqual(p.overlays.filter { $0.clip != nil }.count, 1, "picture in picture")
        XCTAssertEqual(p.audio.count, 1)
        XCTAssertFalse(p.audio[0].beats.isEmpty, "beat markers from Detect beats")

        let built = try await CompositionBuilder.build(p, store: store, purpose: .preview)
        let gen = AVAssetImageGenerator(asset: built.composition)
        gen.videoComposition = built.videoComposition
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        var t = 0.05
        while t < p.duration {
            let image = try await gen.image(at: .mt(t)).image
            XCTAssertEqual(image.width, Int(built.renderSize.width), "frame at \(t)")
            t += 0.4
        }

        let settings = ExportSettings(resolution: .p720, fps: 24, codec: .h264)
        let export = try await CompositionBuilder.build(p, store: store, purpose: .export(settings))
        let out = TestMedia.tempDir().appendingPathComponent("sample.mp4")
        try await VideoExporter().export(export, settings: settings, to: out)
        let asset = AVURLAsset(url: out)
        let exported = try await asset.load(.duration).seconds
        XCTAssertEqual(exported, p.duration, accuracy: 1.0 / 24 + 0.001)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertFalse(audioTracks.isEmpty, "music is mixed in")
    }

    @MainActor
    func testPlaybackControllerBuildsAndSeeks() async throws {
        var fx = try await TestProjectFixture.make()
        fx.project.mainTrack = [fx.project.makeClip(for: fx.video)]
        let playback = PlaybackController(store: fx.store)
        playback.update(project: fx.project)
        for _ in 0..<100 where playback.duration == 0 { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(playback.duration, 2, accuracy: 0.01)
        XCTAssertNil(playback.errorMessage)
        XCTAssertNotNil(playback.player.currentItem)
        playback.seek(to: 1.2, precise: false)
        playback.seek(to: 1.5, precise: true)
        XCTAssertEqual(playback.currentTime, 1.5, accuracy: 1e-9)
        for _ in 0..<60 { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(playback.player.currentTime().seconds, 1.5, accuracy: 0.05, "the latest seek target wins")

        // A visual-only change keeps the same player item; a structural one replaces it.
        let item = playback.player.currentItem
        var p = fx.project
        p.mainTrack[0].visual.adjustments.contrast = 0.4
        playback.update(project: p)
        XCTAssertTrue(playback.player.currentItem === item)
        XCTAssertNotNil(p.splitMain(at: 1))
        _ = p.updateMain(p.mainTrack[1].id) { $0.setSpeed(rate: 2) }
        playback.update(project: p)
        for _ in 0..<100 where playback.player.currentItem === item { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertFalse(playback.player.currentItem === item)
        XCTAssertEqual(playback.duration, 1.5, accuracy: 0.01)
        playback.step(by: 1)
        XCTAssertFalse(playback.isPlaying)
    }
}

final class AuditFixTests: XCTestCase {
    func testTrimAudioStaysInsideTheLaneGap() {
        var p = Project(name: "Music")
        let song = MediaAsset(kind: .audio, fileName: "song.m4a", displayName: "Song", duration: 30, hasAudio: true)
        p.media.append(song)
        let id = p.addAudio(song, role: .music, at: 0, maxDuration: 10)
        let right = try? XCTUnwrap(p.splitAudio(id, at: 4))
        XCTAssertNotNil(right)
        // Drag the left part's end handle far to the right: it stops at the right part's start.
        XCTAssertFalse(p.trimAudio(id, startDelta: 0, endDelta: 5), "no room to extend")
        XCTAssertEqual(p.audio.first { $0.id == id }?.end ?? 0, 4, accuracy: 1e-9)
        // Trim the right part's start handle to the left: it stops at the left part's end.
        if let right { _ = p.trimAudio(right, startDelta: -3, endDelta: 0) }
        let r = p.audio.first { $0.id == right }
        XCTAssertEqual(r?.start ?? 0, 4, accuracy: 1e-9)
        // With a gap, extending works up to the neighbour.
        if let right { _ = p.moveAudio(right, start: 6, lane: 0) }
        XCTAssertTrue(p.trimAudio(id, startDelta: 0, endDelta: 5))
        XCTAssertEqual(p.audio.first { $0.id == id }?.end ?? 0, 6, accuracy: 1e-9)
    }

    func testTransitionRoundsDownSoClipsNeverOverlapTwoBack() {
        var a = Clip(mediaID: UUID(), sourceDuration: 1)
        a.transitionIn = nil
        var b = Clip(mediaID: UUID(), sourceDuration: 1)
        b.transitionIn = Transition(kind: .crossDissolve, duration: 0.123456)
        XCTAssertEqual(Timeline.effectiveTransition(previous: a, current: b), 74.0 / 600, accuracy: 1e-12)
        // Odd lengths: clip i + 2 never starts before clip i ends.
        let clips: [Clip] = [0.2013, 0.2047, 0.2031, 0.2059, 0.2023].map { d in
            var c = Clip(mediaID: UUID(), sourceDuration: d)
            c.transitionIn = Transition(kind: .crossDissolve, duration: 2)
            return c
        }
        let slots = Timeline.mainLayout(clips)
        for i in 2..<slots.count { XCTAssertGreaterThanOrEqual(slots[i].start, slots[i - 2].end - 1e-12) }
    }

    func testBuilderLeavesGapForShortSourceAndSeparatesOverlaps() async throws {
        let store = ProjectStore(root: TestMedia.tempDir())
        var p = Project(name: "Audio")
        let wavURL = TestMedia.tempDir().appendingPathComponent("short.wav")
        try TestMedia.makeWAV(at: wavURL, seconds: 1) { i in sin(Double(i) * 0.05) * 0.4 }
        let wav = try await MediaImporter.importLocalFile(wavURL, kind: .audio, displayName: "Short", into: p.id, store: store)
        p.media.append(wav)
        // Ask for 1.5 s from a 1 s file: the sound keeps its timing and the rest is silence, not a slowed stretch.
        p.audio.append(AudioClip(mediaID: wav.id, lane: 0, start: 0, sourceDuration: 1.5))
        // An overlapping clip on the same lane (only possible from old files) must not push the first one.
        p.audio.append(AudioClip(mediaID: wav.id, lane: 0, start: 0.5, sourceDuration: 1))
        let built = try await CompositionBuilder.build(p, store: store, purpose: .preview)
        let first = try XCTUnwrap(built.layout.audioLane[p.audio[0].id])
        let second = try XCTUnwrap(built.layout.audioLane[p.audio[1].id])
        XCTAssertNotEqual(first, second)
        let track = try XCTUnwrap(built.composition.tracks(withMediaType: .audio).first { $0.trackID == first } as? AVCompositionTrack)
        let seg = try XCTUnwrap(track.segment(forTrackTime: .mt(0.5)))
        XCTAssertEqual(seg.timeMapping.target.start.seconds, 0, accuracy: 0.002)
        XCTAssertEqual(seg.timeMapping.target.duration.seconds, 1, accuracy: 0.03, "not stretched to 1.5 s")
    }

    func testOrphanFilesAreRemovedReferencedOnesKept() throws {
        let store = ProjectStore(root: TestMedia.tempDir())
        var p = Project(name: "Orphans")
        try store.prepare(p.id)
        let kept = MediaAsset(kind: .photo, fileName: "kept.jpg", displayName: "Kept", duration: 0)
        p.media.append(kept)
        p.luts.append(LUTAsset(fileName: "kept.cube", displayName: "Look", dimension: 2))
        for name in ["kept.jpg", "undone-import.mov", "old-voiceover.m4a"] {
            try Data([1, 2, 3]).write(to: store.mediaFolder(p.id).appendingPathComponent(name))
        }
        try Data([1]).write(to: store.lutFolder(p.id).appendingPathComponent("kept.cube"))
        try Data([1]).write(to: store.lutFolder(p.id).appendingPathComponent("removed.cube"))
        let work = store.mediaFolder(p.id).appendingPathComponent(".reverse-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        XCTAssertEqual(store.removeOrphanFiles(of: p, minimumAge: 3600), 0, "fresh files are left alone at launch")
        XCTAssertEqual(store.removeOrphanFiles(of: p), 4)
        let media = try FileManager.default.contentsOfDirectory(atPath: store.mediaFolder(p.id).path)
        XCTAssertEqual(media, ["kept.jpg"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.lutFolder(p.id).path), ["kept.cube"])
    }

    @MainActor
    func testSaveFailureIsReportedAndRetried() async throws {
        let store = ProjectStore(root: TestMedia.tempDir())
        let library = ProjectLibrary(store: store)
        var p = try library.create(name: "Blocked", aspect: .square1x1)
        // A folder where the project file should be makes the write fail.
        let file = store.projectFile(p.id)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        try Data([1]).write(to: file.appendingPathComponent("blocker"))
        p.name = "Renamed"
        library.save(p)
        // While the write is still running, a reload gets the newer copy, never the file on disk.
        XCTAssertEqual(try library.load(p.id).name, "Renamed", "the copy being written wins over the file")
        // A busy CI simulator can take a few seconds to run the write.
        for _ in 0..<500 where library.lastSaveError == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertNotNil(library.lastSaveError)
        XCTAssertEqual(try library.load(p.id).name, "Renamed", "the unsaved copy is kept")
        try FileManager.default.removeItem(at: file)
        library.flushPendingSaves()
        for _ in 0..<500 where library.lastSaveError != nil { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertNil(library.lastSaveError)
        XCTAssertEqual(try store.read(p.id).name, "Renamed")
    }

    func testLUTDomainIsAppliedOnce() async throws {
        var lines = ["LUT_3D_SIZE 2", "DOMAIN_MIN 0 0 0", "DOMAIN_MAX 2 2 2"]
        for b in 0..<2 { for g in 0..<2 { for r in 0..<2 { lines.append("\(r).0 \(g).0 \(b).0") } } }
        let url = TestMedia.tempDir().appendingPathComponent("domain.cube")
        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        let cube = try await LUTLoader.loadAsync(url)
        let floats = cube.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        XCTAssertEqual(floats[4], 1, "output values are used as written, not divided by the domain")
        XCTAssertEqual(cube.domainMax, [2, 2, 2])
        let asset = try await LUTLoader.importLUTAsync(from: url, into: UUID(), store: ProjectStore(root: TestMedia.tempDir()))
        XCTAssertEqual(asset.dimension, 2)
    }
}

final class SecondAuditTests: XCTestCase {
    @MainActor
    func testOlderFailedSaveNeverOverwritesNewerEditsAndDeletedStaysDeleted() async throws {
        let store = ProjectStore(root: TestMedia.tempDir())
        let library = ProjectLibrary(store: store)
        var p = try library.create(name: "Original", aspect: .square1x1)
        let file = store.projectFile(p.id)
        func block() throws {
            try FileManager.default.removeItem(at: file)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
            try Data([1]).write(to: file.appendingPathComponent("blocker"))
        }
        func unblock() throws { try FileManager.default.removeItem(at: file) }
        func settle() async throws { for _ in 0..<25 { try await Task.sleep(nanoseconds: 20_000_000) } }

        // Two failing saves: only the newest may come back as the pending copy.
        try block()
        p.name = "Older"
        library.save(p)
        p.name = "Newer"
        library.save(p)
        try await settle()
        XCTAssertNotNil(library.lastSaveError)
        XCTAssertEqual(try library.load(p.id).name, "Newer")

        // A failed save while a newer autosave is waiting keeps the newer edit.
        p.name = "Failing"
        library.save(p)
        p.name = "Waiting"
        library.scheduleSave(p)
        try await settle()
        XCTAssertEqual(try library.load(p.id).name, "Waiting")
        try unblock()
        library.flushPendingSaves()
        try await settle()
        XCTAssertNil(library.lastSaveError)
        XCTAssertFalse(library.hasPendingSave(p.id))
        XCTAssertEqual(try store.read(p.id).name, "Waiting")

        // A save that fails after the project was deleted does not bring it back.
        try block()
        p.name = "Gone"
        library.save(p)
        library.delete(p.id)
        try await settle()
        XCTAssertFalse(library.hasPendingSave(p.id))
        XCTAssertThrowsError(try library.load(p.id))
        library.scheduleSave(p)
        XCTAssertFalse(library.hasPendingSave(p.id), "saves of a deleted project are ignored")
    }

    func testImportedFilesAreMarkedNew() async throws {
        let store = ProjectStore(root: TestMedia.tempDir())
        let src = TestMedia.tempDir().appendingPathComponent("old.wav")
        try TestMedia.makeWAV(at: src, seconds: 0.5) { _ in 0 }
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86_400)], ofItemAtPath: src.path)
        let id = UUID()
        let asset = try await MediaImporter.importLocalFile(src, kind: .audio, displayName: "Old", into: id, store: store)
        var p = Project(name: "Fresh")
        p.id = id
        // Not referenced yet (the import has not reached the project): the launch sweep must leave it alone.
        XCTAssertEqual(store.removeOrphanFiles(of: p, minimumAge: ProjectLibrary.launchSweepMinimumAge), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.mediaURL(for: asset, in: id).path))
    }

    func testPlaybackDoesNotTakeTheSessionWhileRecording() {
        // Start from the recorder's category, as VoiceoverRecorder sets it (other tests may have left `.playback`).
        try? AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        AudioSessionManager.recordingStarted()
        XCTAssertTrue(AudioSessionManager.isRecording)
        AudioSessionManager.activatePlayback()
        XCTAssertNotEqual(AVAudioSession.sharedInstance().category, .playback, "recording keeps its session")
        AudioSessionManager.recordingEnded()
        XCTAssertFalse(AudioSessionManager.isRecording)
        AudioSessionManager.activatePlayback()
        XCTAssertEqual(AVAudioSession.sharedInstance().category, .playback)
    }
}
