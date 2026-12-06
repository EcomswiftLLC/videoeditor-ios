import XCTest
import AVFoundation
@testable import Montara

/// Regression tests for the bugs found in the QA audit (each failed before its fix). They use generated media only,
/// so they run in every CI build.
@MainActor
final class QARegressionTests: XCTestCase {
    private func editor(seconds: Double = 2) async throws -> (EditorModel, ProjectLibrary, MediaAsset) {
        let library = ProjectLibrary(store: ProjectStore(root: TestMedia.tempDir()))
        var p = try library.create(name: "Regression", aspect: .portrait9x16)
        let src = TestMedia.tempDir().appendingPathComponent("clip.mov")
        try await TestMedia.makeVideo(at: src, seconds: seconds)
        let video = try await MediaImporter.importLocalFile(src, kind: .video, displayName: "Clip", into: p.id, store: library.store)
        p.media.append(video)
        p.mainTrack = [p.makeClip(for: video)]
        library.save(p)
        return (EditorModel(project: p, library: library), library, video)
    }

    /// Audit 1: Undo right after a structural edit used to be overwritten by the late rebuild of the undone edit.
    func testUndoRightAfterAStructuralEditIsNotOverwrittenByTheOlderRebuild() async throws {
        var fx = try await TestProjectFixture.make()
        fx.project.mainTrack = [fx.project.makeClip(for: fx.video)]
        let playback = PlaybackController(store: fx.store)
        playback.update(project: fx.project)
        try await QAWait.until(timeout: 30, "first build") { playback.duration > 0 && !playback.isPreparing }
        XCTAssertEqual(playback.duration, 2, accuracy: 0.01)

        var faster = fx.project
        _ = faster.updateMain(faster.mainTrack[0].id) { $0.setSpeed(rate: 2) }
        playback.update(project: faster)          // structural: a rebuild is scheduled
        playback.update(project: fx.project)      // undo straight away: back on the built structure
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertEqual(playback.duration, 2, accuracy: 0.01, "the preview shows the undone project, not the 2x rebuild")
        XCTAssertFalse(playback.isPreparing)

        // The same with the rebuild already running when Undo arrives.
        for delay in [UInt64(160_000_000), 200_000_000, 260_000_000] {
            playback.update(project: faster)
            try await Task.sleep(nanoseconds: delay)
            playback.update(project: fx.project)
            try await Task.sleep(nanoseconds: 1_500_000_000)
            XCTAssertEqual(playback.duration, 2, accuracy: 0.01, "undo \(delay / 1_000_000) ms after the edit")
        }
    }

    /// Audit 2: beats found after Cancel were still written into the project.
    func testCancelledBeatDetectionWritesNothing() async throws {
        let (m, library, _) = try await editor()
        let wav = TestMedia.tempDir().appendingPathComponent("clicks.wav")
        _ = try TestMedia.clickTrack(at: wav, seconds: 30, first: 0.5, interval: 0.5)
        let music = try await MediaImporter.importLocalFile(wav, kind: .audio, displayName: "Clicks", into: m.project.id, store: library.store)
        var musicID: UUID?
        _ = m.edit("Add audio") { p in
            p.media.append(music)
            musicID = p.addAudio(music, role: .music, at: 0)
            return true
        }
        m.select(.audio(try XCTUnwrap(musicID)))
        m.detectBeats()
        XCTAssertNotNil(m.busy)
        m.cancelWork()
        try await Task.sleep(nanoseconds: 3_000_000_000)
        XCTAssertEqual(m.project.audio.first?.beats, [], "cancelled detection adds no beats")
        XCTAssertNil(m.busy)

        // Not cancelled: the beats arrive.
        m.detectBeats()
        try await QAWait.until(timeout: 60, "beats") { m.busy == nil }
        XCTAssertGreaterThan(m.project.audio.first?.beats.count ?? 0, 10, "message shown: \(m.notice ?? "none")")
    }

    /// Audit 3 and 4: Export (button and Cmd+E) and Close wait while recording or counting down, and an empty
    /// project cannot be exported.
    func testExportNeedsContentAndWaitsForWork() async throws {
        let library = ProjectLibrary(store: ProjectStore(root: TestMedia.tempDir()))
        let empty = try library.create(name: "Empty", aspect: .portrait9x16)
        let m = EditorModel(project: empty, library: library)
        XCTAssertFalse(m.canExport, "nothing to export")
        m.addText(TextPreset.all[0])
        XCTAssertTrue(m.canExport, "a title alone can be exported")
        m.countdown = 3
        XCTAssertTrue(m.isWorking)
        XCTAssertFalse(m.canExport, "no export during the voiceover countdown")
        m.cancelCountdown()
        XCTAssertNil(m.countdown)
        XCTAssertTrue(m.canExport)
        m.busy = BusyState(title: "Working", progress: nil, cancellable: true)
        XCTAssertFalse(m.canExport, "no export while files are being written")
        m.busy = nil
        XCTAssertFalse(m.isRecordingVoiceover)
    }

    /// Audit 6: a phone call (audio session interruption) pauses the preview and stops a countdown.
    func testInterruptionPausesPlaybackAndCancelsTheCountdown() async throws {
        let (m, _, _) = try await editor()
        try await QAWait.until(timeout: 30, "preview") { m.playback.duration > 0 && !m.playback.isPreparing }
        m.playback.play()
        XCTAssertTrue(m.playback.isPlaying)
        let began = Notification(name: AVAudioSession.interruptionNotification, object: nil,
                                 userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        m.handleAudioInterruption(began)
        XCTAssertFalse(m.playback.isPlaying, "an interruption pauses the preview")

        m.countdown = 2
        m.handleAudioInterruption(began)
        XCTAssertNil(m.countdown, "an interruption cancels the voiceover countdown")

        // The end of an interruption does not restart anything by itself.
        let ended = Notification(name: AVAudioSession.interruptionNotification, object: nil,
                                 userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue])
        m.handleAudioInterruption(ended)
        XCTAssertFalse(m.playback.isPlaying)
    }

    /// Audit minor: 4x on a very short clip made it shorter than the timeline minimum (impossible to select or trim).
    func testSpeedNeverMakesAClipShorterThanTheMinimum() {
        var c = Clip(mediaID: UUID(), sourceDuration: 0.2)
        c.setSpeed(rate: 4)
        XCTAssertGreaterThanOrEqual(c.timelineDuration, TimeMath.minimumDuration - 1e-6)
        XCTAssertEqual(c.speed.rate, 2, accuracy: 0.001, "the fastest speed that still fits")

        var curved = Clip(mediaID: UUID(), sourceDuration: 0.25)
        curved.setSpeed(rate: 1, curve: SpeedCurve.presets[3])
        XCTAssertGreaterThanOrEqual(curved.timelineDuration, TimeMath.minimumDuration - 1e-6)

        var normal = Clip(mediaID: UUID(), sourceDuration: 4)
        normal.setSpeed(rate: 4)
        XCTAssertEqual(normal.timelineDuration, 1, accuracy: 0.001, "longer clips are unchanged")
        XCTAssertEqual(normal.speed.rate, 4)
    }

    /// Close keeps everything already edited and stops background work (no late edits after Close).
    func testCloseDuringBeatDetectionLeavesTheSavedProjectAlone() async throws {
        let (m, library, _) = try await editor()
        let wav = TestMedia.tempDir().appendingPathComponent("clicks.wav")
        _ = try TestMedia.clickTrack(at: wav, seconds: 30, first: 0.5, interval: 0.5)
        let music = try await MediaImporter.importLocalFile(wav, kind: .audio, displayName: "Clicks", into: m.project.id, store: library.store)
        var musicID: UUID?
        _ = m.edit("Add audio") { p in
            p.media.append(music)
            musicID = p.addAudio(music, role: .music, at: 0)
            return true
        }
        m.select(.audio(try XCTUnwrap(musicID)))
        m.detectBeats()
        m.close()
        try await Task.sleep(nanoseconds: 3_000_000_000)
        XCTAssertEqual(m.project.audio.first?.beats, [], "no beats written after Close")
        let saved = try library.load(m.project.id)
        XCTAssertEqual(saved.audio.count, 1, "the music added before Close is saved")
    }

    /// A stalled speech service no longer leaves the captions panel on "Making captions" forever: recognition gives up
    /// after three times the sound's length (at least a minute) with a plain "try again" message.
    func testCaptionRecognitionHasAStallTimeout() {
        XCTAssertEqual(CaptionGenerator.stallTimeout(forAudioSeconds: 5), 60)
        XCTAssertEqual(CaptionGenerator.stallTimeout(forAudioSeconds: 120), 360)
        XCTAssertEqual(CaptionGenerator.stallTimeout(forAudioSeconds: .nan), 60)
        XCTAssertEqual(CaptionGenerator.stallTimeout(forAudioSeconds: -1), 60)
        XCTAssertEqual(MTEngineError.captionsUnavailableNow.errorDescription, "Speech recognition is not available right now. Try again in a moment.")
    }

    /// Reversing keeps every frame on the source's own timing (4K HEVC footage used to lose about one frame in nine,
    /// which made the reversed clip stutter and freeze for its last second).
    func testReverseKeepsEveryFrame() async throws {
        let src = TestMedia.tempDir().appendingPathComponent("ramp60.mov")
        try await TestMedia.makeVideo(at: src, fps: 60, seconds: 2)
        let out = TestMedia.tempDir().appendingPathComponent("reversed60.mov")
        try await ReverseRenderer.reverse(source: src, to: out) { _ in }
        let srcFrames = try Self.frameTimes(src), outFrames = try Self.frameTimes(out)
        XCTAssertEqual(outFrames.count, srcFrames.count, "one reversed frame for every source frame")
        XCTAssertEqual(outFrames.last ?? 0, srcFrames.last ?? 0, accuracy: 0.001, "the last frame keeps its time (no frozen ending)")
    }

    private static func frameTimes(_ url: URL) throws -> [Double] {
        let asset = AVURLAsset(url: url)
        let reader = try AVAssetReader(asset: asset)
        guard let track = asset.tracks(withMediaType: .video).first else { return [] }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        reader.startReading()
        var times: [Double] = []
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) > 0 { times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds) }
        }
        return times.sorted()
    }

    /// 4K at 60 fps used to come out at 30 fps in H.264: it is made in HEVC, or H.264 at 30 fps when H.264 is the
    /// person's latest choice or the device has no HEVC.
    /// A short title on a 4.7" iPhone (about 56 pt wide) could not be dragged: the two trim handles' touch areas
    /// covered the whole ribbon, so every drag trimmed it instead.
    /// QA run on a 4.7" iPhone: a tap on the middle of a 1 s clip (39 pt) opened the transition panel, because the
    /// 44 pt marks on both sides covered the whole clip.
    func testShortClipsKeepAMiddleToTapBetweenTransitionMarks() {
        XCTAssertEqual(TransitionMarkMetrics.hitWidth(before: 200, after: 120), 44, "normal clips keep a 44 pt mark")
        XCTAssertEqual(TransitionMarkMetrics.hitWidth(before: 4, after: 300), 22, "never smaller than the drawn mark")
        for w in stride(from: CGFloat(34), through: 400, by: 1) {
            // A clip with a mark on each side keeps at least 12 pt in the middle.
            let half = TransitionMarkMetrics.hitWidth(before: w, after: 300) / 2
            XCTAssertGreaterThanOrEqual(w - 2 * half, min(12, w), "a \(w) pt clip keeps a middle to tap")
        }
        let half = TransitionMarkMetrics.hitWidth(before: 39, after: 121) / 2
        XCTAssertLessThan(half, 39 / 2, "the middle of the 39 pt clip from the QA run is outside the mark")
    }

    func testShortRibbonsKeepAMiddleToDrag() {
        XCTAssertEqual(TrimHandleMetrics.trimHandleWidth(ribbonWidth: 200), 28, "normal ribbons keep the full handle")
        XCTAssertEqual(TrimHandleMetrics.trimHandleWidth(ribbonWidth: 96), 28)
        for w in stride(from: CGFloat(48), through: 400, by: 4) {
            XCTAssertGreaterThanOrEqual(TrimHandleMetrics.movableWidth(ribbonWidth: w), 8, "a \(w) pt ribbon keeps room to drag")
            XCTAssertGreaterThanOrEqual(TrimHandleMetrics.trimHandleWidth(ribbonWidth: w), 12, "the handle stays visible")
        }
        XCTAssertGreaterThanOrEqual(TrimHandleMetrics.movableWidth(ribbonWidth: 56), 16)
        // Where a drag starts decides what it does. The QA run on an iPhone Pro Max: a drag from the middle of a 67 pt
        // title made it longer instead of moving it.
        XCTAssertEqual(TrimHandleMetrics.zone(at: 33.5, ribbonWidth: 67), .move)
        XCTAssertEqual(TrimHandleMetrics.zone(at: 28, ribbonWidth: 56), .move)
        XCTAssertEqual(TrimHandleMetrics.zone(at: 4, ribbonWidth: 67), .trimStart)
        XCTAssertEqual(TrimHandleMetrics.zone(at: -6, ribbonWidth: 200), .trimStart, "8 pt outside the start still trims")
        XCTAssertEqual(TrimHandleMetrics.zone(at: 63, ribbonWidth: 67), .trimEnd)
        XCTAssertEqual(TrimHandleMetrics.zone(at: 205, ribbonWidth: 200), .trimEnd, "8 pt outside the end still trims")
        XCTAssertEqual(TrimHandleMetrics.zone(at: 100, ribbonWidth: 200), .move)
        XCTAssertEqual(TrimHandleMetrics.zone(at: 30, ribbonWidth: 200), .trimStart, "a full handle reaches 36 pt in")
        XCTAssertEqual(TrimHandleMetrics.zone(at: 10, ribbonWidth: 0), .move, "no size yet: never trims by accident")
        for w in stride(from: CGFloat(48), through: 400, by: 4) {
            XCTAssertEqual(TrimHandleMetrics.zone(at: w / 2, ribbonWidth: w), .move, "the middle of a \(w) pt ribbon moves it")
        }
    }

    func testFourK60IsNeverHalvedSilently() {
        let ask = ExportSettings(resolution: .p2160, fps: 60, codec: .h264)
        let byFps = ExportCapabilities.supported(ask, keep: .fps, hevc: true, uhd: true)
        XCTAssertEqual(byFps.codec, .hevc)
        XCTAssertEqual(byFps.fps, 60)
        let byCodec = ExportCapabilities.supported(ask, keep: .codec, hevc: true, uhd: true)
        XCTAssertEqual(byCodec.codec, .h264)
        XCTAssertEqual(byCodec.fps, 30)
        let noHEVC = ExportCapabilities.supported(ask, keep: .fps, hevc: false, uhd: true)
        XCTAssertEqual(noHEVC.codec, .h264)
        XCTAssertEqual(noHEVC.fps, 30)
        let hd = ExportCapabilities.supported(ExportSettings(resolution: .p1080, fps: 60, codec: .h264), keep: .fps, hevc: true, uhd: true)
        XCTAssertEqual(hd, ExportSettings(resolution: .p1080, fps: 60, codec: .h264), "1080p 60 fps H.264 is unchanged")
    }

    /// A variable-frame-rate clip (30 fps for its first second, 60 fps after) reverses with every frame mirrored in
    /// time: the reversed frame at R is the source frame at D - R. Spacing the output evenly put frames up to half a
    /// second away from where they belong.
    /// Regression: a clip whose reported duration ends at its last frame's time (edit lists, HDR clips made by other
    /// tools) made two reversed frames share a time, and Reverse failed with "The operation could not be completed".
    func testReverseWhenDurationEndsAtTheLastFrame() async throws {
        let times = (0..<45).map { Double($0) / 30 }
        let src = TestMedia.tempDir().appendingPathComponent("short-duration.mov")
        try await TestMedia.makeVideo(at: src, seconds: times.last!, frameTimes: times)
        let out = TestMedia.tempDir().appendingPathComponent("short-duration-reversed.mov")
        try await ReverseRenderer.reverse(source: src, to: out) { _ in }
        let source = try Self.frameTimes(src), reversed = try Self.frameTimes(out)
        XCTAssertEqual(reversed.count, source.count, "every frame is kept")
        XCTAssertEqual(Set(reversed).count, reversed.count, "no two reversed frames share a time")
        let first = TestMedia.meanColor(try await FrameGrabber.frame(at: 0.02, of: out))
        let last = TestMedia.meanColor(try await FrameGrabber.frame(at: times.last!, of: src))
        XCTAssertEqual(first.r, last.r, accuracy: 0.06, "the reversed copy starts on the source's last frame")
    }

    func testReverseMirrorsVariableFrameRateTiming() async throws {
        let times = (0..<30).map { Double($0) / 30 } + (0..<60).map { 1 + Double($0) / 60 }
        let src = TestMedia.tempDir().appendingPathComponent("vfr.mov")
        try await TestMedia.makeVideo(at: src, seconds: 2, frameTimes: times)
        let out = TestMedia.tempDir().appendingPathComponent("vfr-reversed.mov")
        try await ReverseRenderer.reverse(source: src, to: out) { _ in }
        for r in [0.3, 0.8, 1.4, 1.8] {
            let reversed = TestMedia.meanColor(try await FrameGrabber.frame(at: r, of: out))
            let source = TestMedia.meanColor(try await FrameGrabber.frame(at: 2 - r, of: src))
            XCTAssertEqual(reversed.r, source.r, accuracy: 0.06, "reversed frame at \(r) s matches the source at \(2 - r) s")
            XCTAssertEqual(reversed.b, source.b, accuracy: 0.06)
        }
    }
}
