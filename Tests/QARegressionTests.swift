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
        XCTAssertGreaterThan(m.project.audio.first?.beats.count ?? 0, 10)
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
}
