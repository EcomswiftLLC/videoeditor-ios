import XCTest
@testable import Montara

final class ModelTests: XCTestCase {
    private func project(clips durations: [Double]) -> Project {
        var p = Project(name: "Test")
        for d in durations {
            let asset = MediaAsset(kind: .video, fileName: "\(UUID()).mov", displayName: "clip", duration: d, pixelWidth: 1920, pixelHeight: 1080, hasAudio: true)
            p.media.append(asset)
            p.mainTrack.append(p.makeClip(for: asset))
        }
        return p
    }

    func testMainLayoutWithoutTransitions() {
        let p = project(clips: [2, 3, 1.5])
        let slots = Timeline.mainLayout(p.mainTrack)
        XCTAssertEqual(slots.map(\.start), [0, 2, 5])
        XCTAssertEqual(p.duration, 6.5, accuracy: 1e-9)
    }

    func testTransitionOverlapsAndIsCappedAtHalfAClip() {
        var p = project(clips: [2, 3, 1])
        p.mainTrack[1].transitionIn = Transition(kind: .crossDissolve, duration: 0.5)
        p.mainTrack[2].transitionIn = Transition(kind: .slideLeft, duration: 2)
        let slots = Timeline.mainLayout(p.mainTrack)
        XCTAssertEqual(slots[1].start, 1.5, accuracy: 1e-9)
        XCTAssertEqual(slots[1].overlapIn, 0.5, accuracy: 1e-9)
        // Capped at half of the 1 s clip.
        XCTAssertEqual(slots[2].overlapIn, 0.5, accuracy: 1e-9)
        XCTAssertEqual(slots[2].start, 4.0, accuracy: 1e-9)
        XCTAssertEqual(p.duration, 5.0, accuracy: 1e-9)
    }

    func testFirstClipNeverHasATransition() {
        var p = project(clips: [2, 2])
        p.mainTrack[1].transitionIn = Transition(kind: .fadeBlack)
        XCTAssertTrue(p.deleteMain(p.mainTrack[0].id))
        XCTAssertNil(p.mainTrack[0].transitionIn)
    }

    func testSpeedChangesTimelineDuration() {
        var clip = Clip(mediaID: UUID(), sourceDuration: 4)
        clip.setSpeed(rate: 2)
        XCTAssertEqual(clip.timelineDuration, 2, accuracy: 1e-9)
        clip.setSpeed(rate: 0.25)
        XCTAssertEqual(clip.timelineDuration, 16, accuracy: 1e-9)
        clip.setSpeed(rate: 10)
        XCTAssertEqual(clip.speed.rate, SpeedSetting.maxRate)
    }

    func testSpeedCurveDurationAndSourceMapping() {
        var clip = Clip(mediaID: UUID(), sourceDuration: 2)
        clip.speed.curve = SpeedCurve(id: "t", title: "t", rates: [2, 0.5])
        // 1 s of source at 2x = 0.5 s, 1 s at 0.5x = 2 s.
        XCTAssertEqual(clip.timelineDuration, 2.5, accuracy: 1e-9)
        XCTAssertEqual(clip.sourceOffset(forTimelineOffset: 0.5), 1, accuracy: 1e-9)
        XCTAssertEqual(clip.sourceOffset(forTimelineOffset: 1.5), 1.5, accuracy: 1e-9)
    }

    func testSplitKeepsTotalDurationAndSourceContinuity() {
        var p = project(clips: [4])
        p.mainTrack[0].sourceStart = 1
        p.mainTrack[0].sourceDuration = 3
        p.mainTrack[0].setSpeed(rate: 1.5)
        let total = p.duration
        XCTAssertNotNil(p.splitMain(at: 1))
        XCTAssertEqual(p.mainTrack.count, 2)
        XCTAssertEqual(p.duration, total, accuracy: 0.002)
        let a = p.mainTrack[0], b = p.mainTrack[1]
        XCTAssertEqual(a.sourceStart, 1, accuracy: 1e-9)
        XCTAssertEqual(a.sourceDuration, 1.5, accuracy: 0.002)
        XCTAssertEqual(b.sourceStart, a.sourceStart + a.sourceDuration, accuracy: 0.002)
        XCTAssertNotEqual(a.id, b.id)
    }

    func testSplitReversedClipMirrorsSource() {
        var clip = Clip(mediaID: UUID(), sourceStart: 2, sourceDuration: 4)
        clip.reversed = true
        clip.reversedMediaID = UUID()
        let parts = clip.split(atTimelineOffset: 1)
        XCTAssertNotNil(parts)
        // The first second of reversed playback shows source 5...6.
        XCTAssertEqual(parts?.0.sourceStart ?? 0, 5, accuracy: 1e-9)
        XCTAssertEqual(parts?.0.sourceDuration ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(parts?.1.sourceStart ?? 0, 2, accuracy: 1e-9)
        XCTAssertEqual(parts?.1.sourceDuration ?? 0, 3, accuracy: 1e-9)
        // Reversed copy of a 10 s file: source 2...6 is read from 4...8.
        let range = clip.playbackSourceRange(mediaDuration: 10)
        XCTAssertEqual(range.start, 4, accuracy: 1e-9)
    }

    func testSplitTooCloseToAnEdgeDoesNothing() {
        var p = project(clips: [2])
        XCTAssertNil(p.splitMain(at: 0.05))
        XCTAssertEqual(p.mainTrack.count, 1)
    }

    func testTrimStaysInsideMedia() {
        var p = project(clips: [5])
        let id = p.mainTrack[0].id
        XCTAssertTrue(p.trimMain(id, startDelta: 1, endDelta: 0))
        XCTAssertEqual(p.mainTrack[0].sourceStart, 1, accuracy: 1e-9)
        XCTAssertEqual(p.mainTrack[0].sourceDuration, 4, accuracy: 1e-9)
        _ = p.trimMain(id, startDelta: 0, endDelta: 10)
        XCTAssertEqual(p.mainTrack[0].sourceStart + p.mainTrack[0].sourceDuration, 5, accuracy: 1e-9)
        _ = p.trimMain(id, startDelta: -10, endDelta: 0)
        XCTAssertEqual(p.mainTrack[0].sourceStart, 0, accuracy: 1e-9)
        _ = p.trimMain(id, startDelta: 100, endDelta: 0)
        XCTAssertGreaterThanOrEqual(p.mainTrack[0].sourceDuration, TimeMath.minimumDuration - 1e-9)
    }

    func testKeyframeInterpolationWithEasing() {
        var placement = Placement()
        placement.keyframes = [
            TransformKeyframe(time: 0, value: Transform2D(x: 0, scale: 1), easing: .linear),
            TransformKeyframe(time: 2, value: Transform2D(x: 1, scale: 3), easing: .linear),
        ]
        XCTAssertEqual(placement.transform(at: -1).x, 0, accuracy: 1e-9)
        XCTAssertEqual(placement.transform(at: 1).x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(placement.transform(at: 1).scale, 2, accuracy: 1e-9)
        XCTAssertEqual(placement.transform(at: 5).x, 1, accuracy: 1e-9)
        placement.keyframes[0].easing = .easeIn
        XCTAssertLessThan(placement.transform(at: 1).x, 0.5)
        placement.keyframes[0].easing = .hold
        XCTAssertEqual(placement.transform(at: 1.99).x, 0, accuracy: 1e-9)
    }

    func testFirstKeyframeKeepsTheStartLook() {
        var placement = Placement(base: Transform2D(x: 0.3))
        placement.setKeyframe(at: 1, value: Transform2D(x: 0.8))
        XCTAssertEqual(placement.keyframes.count, 2)
        XCTAssertEqual(placement.transform(at: 0).x, 0.3, accuracy: 1e-9)
        placement.removeKeyframe(near: 1)
        XCTAssertTrue(placement.keyframes.isEmpty)
        XCTAssertEqual(placement.base.x, 0.3, accuracy: 1e-9)
    }

    func testVolumeEnvelope() {
        let level = { (t: Double) in
            VolumeEnvelope.level(at: t, duration: 10, volume: 1, muted: false, fadeIn: 2, fadeOut: 2, keyframes: [])
        }
        XCTAssertEqual(level(0), 0, accuracy: 1e-9)
        XCTAssertEqual(level(1), 0.5, accuracy: 1e-9)
        XCTAssertEqual(level(5), 1, accuracy: 1e-9)
        XCTAssertEqual(level(9), 0.5, accuracy: 1e-9)
        XCTAssertEqual(VolumeEnvelope.level(at: 5, duration: 10, volume: 1, muted: true, fadeIn: 0, fadeOut: 0, keyframes: []), 0)
        let keys = [VolumeKeyframe(time: 0, level: 1), VolumeKeyframe(time: 4, level: 0)]
        XCTAssertEqual(VolumeEnvelope.keyframeLevel(at: 2, keys), 0.5, accuracy: 1e-9)
    }

    func testOverlayLanesDoNotCollide() {
        var p = project(clips: [10])
        let a = p.addOverlay(.text(TextContent(text: "A")), at: 0, duration: 3)
        let b = p.addOverlay(.text(TextContent(text: "B")), at: 1, duration: 3)
        let c = p.addOverlay(.text(TextContent(text: "C")), at: 5, duration: 1)
        let lanes = Dictionary(uniqueKeysWithValues: p.overlays.map { ($0.id, $0.lane) })
        XCTAssertEqual(lanes[a], 0)
        XCTAssertEqual(lanes[b], 1)
        XCTAssertEqual(lanes[c], 0)
        XCTAssertTrue(p.moveOverlay(c, start: 1.5, lane: 0))
        XCTAssertEqual(p.overlays.first { $0.id == c }?.lane, 2)
    }

    func testUndoRedoRoundTrip() {
        var history = EditHistory()
        var p = project(clips: [2, 2])
        let original = p
        history.record(p, label: "Split")
        _ = p.splitMain(at: 1)
        XCTAssertEqual(p.mainTrack.count, 3)
        let undone = history.undo(current: p)
        XCTAssertEqual(undone, original)
        let redone = history.redo(current: undone!)
        XCTAssertEqual(redone, p)
    }

    func testHistoryCoalescesSliderDrags() {
        var history = EditHistory()
        let p = project(clips: [2])
        let now = Date()
        history.record(p, label: "Volume", coalesceKey: "volume", now: now)
        history.record(p, label: "Volume", coalesceKey: "volume", now: now.addingTimeInterval(0.2))
        history.record(p, label: "Volume", coalesceKey: "volume", now: now.addingTimeInterval(0.4))
        XCTAssertEqual(history.past.count, 1)
        history.record(p, label: "Volume", coalesceKey: "volume", now: now.addingTimeInterval(3))
        XCTAssertEqual(history.past.count, 2)
    }

    func testProjectJSONRoundTrip() throws {
        var p = project(clips: [3, 2])
        p.mainTrack[1].transitionIn = Transition(kind: .wipeLeft, duration: 0.4)
        p.mainTrack[0].visual.chromaKey = ChromaKey()
        p.mainTrack[0].placement.setKeyframe(at: 1, value: Transform2D(scale: 1.4))
        p.addOverlay(.sticker(StickerContent(shape: .heart)), at: 1, duration: 2)
        p.addOverlay(.text(TextContent(text: "Hello", style: TextStyle(fontID: "system-bold"))), at: 0, duration: 2)
        p.canvas.background = .color(RGBA(hex: 0x123456))
        let data = try JSONEncoder().encode(p)
        let back = try JSONDecoder().decode(Project.self, from: data)
        XCTAssertEqual(back, p)
    }

    func testRenderSizesAreEvenAndRatioCorrect() {
        for aspect in AspectRatio.allCases {
            for short in [720, 1080, 2160] {
                let size = aspect.renderSize(shortSide: short)
                XCTAssertEqual(Int(size.width) % 2, 0)
                XCTAssertEqual(Int(size.height) % 2, 0)
                XCTAssertLessThanOrEqual(max(size.width, size.height), 4096)
                XCTAssertEqual(size.width / size.height, aspect.ratio, accuracy: 0.01)
            }
        }
        XCTAssertEqual(AspectRatio.portrait9x16.renderSize(shortSide: 1080), CGSize(width: 1080, height: 1920))
    }

    func testDetachAudioMutesClipAndCreatesAudio() {
        var p = project(clips: [3])
        let id = p.mainTrack[0].id
        XCTAssertNotNil(p.detachAudio(id))
        XCTAssertTrue(p.mainTrack[0].audio.muted)
        XCTAssertEqual(p.audio.count, 1)
        XCTAssertEqual(p.audio[0].sourceDuration, 3, accuracy: 1e-9)
        XCTAssertNil(p.detachAudio(id), "a muted clip has no sound left to detach")
    }

    func testNormalizeDropsClipsWhoseMediaIsGone() {
        var p = project(clips: [2, 2])
        p.media.removeFirst()
        p.normalize()
        XCTAssertEqual(p.mainTrack.count, 1)
        XCTAssertNil(p.mainTrack[0].transitionIn)
    }

    func testSnapping() {
        let r = Timeline.snap(2.04, to: [0, 2, 5], tolerance: 0.1)
        XCTAssertTrue(r.snapped)
        XCTAssertEqual(r.value, 2)
        XCTAssertFalse(Timeline.snap(3, to: [0, 2, 5], tolerance: 0.1).snapped)
    }
}
