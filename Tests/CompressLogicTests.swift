import XCTest
@testable import Montara

final class SizeEstimatorTests: XCTestCase {
    func testVideoBitrateForTarget() {
        // 10 MB over 60 s with 64 kbps audio.
        let v = SizeEstimator.videoBitrate(forTargetBytes: 10_000_000, duration: 60, audioBitrate: 64_000)
        let predicted = SizeEstimator.estimatedBytes(videoBitrate: v, audioBitrate: 64_000, duration: 60)
        XCTAssertLessThanOrEqual(predicted, 10_000_000)
        XCTAssertGreaterThan(predicted, 9_000_000)
    }

    func testBitrateFloor() {
        let v = SizeEstimator.videoBitrate(forTargetBytes: 10_000, duration: 600, audioBitrate: 128_000)
        XCTAssertEqual(v, SizeEstimator.minVideoBitrate)
    }

    func testZeroDurationDoesNotCrash() {
        XCTAssertEqual(SizeEstimator.videoBitrate(forTargetBytes: 1_000_000, duration: 0, audioBitrate: 0), SizeEstimator.minVideoBitrate)
        XCTAssertEqual(SizeEstimator.estimatedBytes(videoBitrate: 1_000_000, audioBitrate: 0, duration: 0), 0)
    }

    func testQualityMonotonic() {
        var last = 0
        for q in stride(from: 0.0, through: 1.0, by: 0.1) {
            let b = SizeEstimator.qualityBitrate(width: 1920, height: 1080, fps: 30, codec: .h264, quality: q)
            XCTAssertGreaterThanOrEqual(b, last)
            last = b
        }
    }

    func testHEVCUsesFewerBits() {
        let h264 = SizeEstimator.qualityBitrate(width: 1920, height: 1080, fps: 30, codec: .h264, quality: 0.6)
        let hevc = SizeEstimator.qualityBitrate(width: 1920, height: 1080, fps: 30, codec: .hevc, quality: 0.6)
        XCTAssertLessThan(hevc, h264)
    }

    func testScaledSizeIsEvenAndNeverUpscales() {
        let a = SizeEstimator.scaledSize(width: 3840, height: 2160, maxLongSide: 1280)
        XCTAssertEqual(a.width, 1280); XCTAssertEqual(a.height, 720)
        let b = SizeEstimator.scaledSize(width: 1080, height: 1920, maxLongSide: 1280)
        XCTAssertEqual(b.height, 1280); XCTAssertEqual(b.width % 2, 0)
        let c = SizeEstimator.scaledSize(width: 640, height: 360, maxLongSide: 1920)
        XCTAssertEqual(c.width, 640); XCTAssertEqual(c.height, 360)
        let d = SizeEstimator.scaledSize(width: 1001, height: 563, maxLongSide: nil)
        XCTAssertEqual(d.width % 2, 0); XCTAssertEqual(d.height % 2, 0)
    }

    func testOutputFPS() {
        XCTAssertEqual(SizeEstimator.outputFPS(sourceFPS: 60, cap: 30), 30)
        XCTAssertEqual(SizeEstimator.outputFPS(sourceFPS: 24, cap: 30), 24)
        XCTAssertEqual(SizeEstimator.outputFPS(sourceFPS: 29.97, cap: 30), 29.97)
        XCTAssertEqual(SizeEstimator.outputFPS(sourceFPS: 0, cap: nil), 30)
    }

    func testCorrectedBitrateShrinksWhenOvershooting() {
        let corrected = SizeEstimator.correctedBitrate(current: 2_000_000, actualBytes: 12_000_000, targetBytes: 10_000_000)
        XCTAssertLessThan(corrected, 2_000_000)
        XCTAssertGreaterThan(corrected, 1_500_000)
    }

    func testSavedPercent() {
        XCTAssertEqual(SizeEstimator.savedPercent(original: 100, now: 13), 87)
        XCTAssertEqual(SizeEstimator.savedPercent(original: 100, now: 200), 0)
        XCTAssertEqual(SizeEstimator.savedPercent(original: 0, now: 0), 0)
    }

    func testTargetRangeIsOrdered() {
        let r = SizeEstimator.targetRange(duration: 30, sourceBytes: 100_000_000, audioBitrate: 64_000)
        XCTAssertLessThan(r.lowerBound, r.upperBound)
        XCTAssertEqual(r.upperBound, 100_000_000)
    }
}

final class ResolverTests: XCTestCase {
    private func info(duration: Double = 60, width: Int = 1920, height: Int = 1080, bytes: Int64 = 200_000_000, bitrate: Int = 8_000_000, hasAudio: Bool = true) -> CompressSource {
        CompressSource(id: UUID(), url: URL(fileURLWithPath: "/tmp/a.mp4"), displayName: "a.mp4", fileSize: bytes, duration: duration, width: width, height: height,
                  fps: 30, codecName: "avc1", hasAudio: hasAudio, videoBitrate: bitrate, audioBitrate: 128_000, isHDR: false, route: .native)
    }

    func testTargetSizeEstimateIsNearTarget() {
        var s = CompressionSettings()
        s.mode = .targetSize(bytes: 16_000_000)
        s.audio = .reduced
        let r = SettingsResolver.resolve(info: info(), settings: s)
        XCTAssertLessThanOrEqual(r.estimatedBytes, 16_000_000)
        XCTAssertGreaterThan(r.estimatedBytes, 14_000_000)
        XCTAssertFalse(r.alreadySmaller)
    }

    func testAlreadySmallerFlagWhenSourceBitrateIsLow() {
        var s = CompressionSettings()
        s.mode = .targetSize(bytes: 150_000_000)
        let r = SettingsResolver.resolve(info: info(bitrate: 1_000_000), settings: s)
        XCTAssertTrue(r.alreadySmaller)
        XCTAssertLessThan(r.spec.videoBitrate, 1_000_000)
    }

    func testTooSmallTargetIsFlagged() {
        var s = CompressionSettings()
        s.mode = .targetSize(bytes: 200_000)
        let r = SettingsResolver.resolve(info: info(duration: 300), settings: s)
        XCTAssertTrue(r.targetTooSmall)
        XCTAssertEqual(r.spec.videoBitrate, SizeEstimator.minVideoBitrate)
    }

    func testMuteRemovesAudio() {
        var s = CompressionSettings()
        s.audio = .mute
        let r = SettingsResolver.resolve(info: info(), settings: s)
        XCTAssertEqual(r.spec.audio, .mute)
    }

    func testNoAudioTrackMeansMute() {
        let r = SettingsResolver.resolve(info: info(hasAudio: false), settings: CompressionSettings())
        XCTAssertEqual(r.spec.audio, .mute)
    }

    func testTrimIsAppliedOnlyWhenItShortensTheClip() {
        var s = CompressionSettings()
        s.trimStart = 10; s.trimEnd = 20
        XCTAssertEqual(SettingsResolver.resolve(info: info(), settings: s).spec.trim, 10...20)
        s.trimStart = 0; s.trimEnd = 60
        XCTAssertNil(SettingsResolver.resolve(info: info(), settings: s).spec.trim)
    }

    func testTrimOutsideTheClipIsIgnored() {
        var s = CompressionSettings()
        // Made for a 60 s clip, applied to a 12 s clip: the end is past the clip, so no trim.
        s.trimStart = 30; s.trimEnd = 45
        XCTAssertNil(SettingsResolver.resolve(info: info(duration: 12), settings: s).spec.trim)
        s.trimStart = 5; s.trimEnd = 12.5
        XCTAssertNil(SettingsResolver.resolve(info: info(duration: 12), settings: s).spec.trim)
        s.trimStart = -1; s.trimEnd = 5
        XCTAssertNil(SettingsResolver.resolve(info: info(duration: 12), settings: s).spec.trim)
        // Within the small allowance for rounding at the end it still applies.
        s.trimStart = 5; s.trimEnd = 12.04
        XCTAssertEqual(SettingsResolver.resolve(info: info(duration: 12), settings: s).spec.trim, 5...12.04)
        s.trimStart = 2; s.trimEnd = 8
        let r = SettingsResolver.resolve(info: info(duration: 12), settings: s)
        XCTAssertEqual(r.spec.trim, 2...8)
    }

    func testIgnoredTrimDoesNotShortenTheEstimate() {
        var s = CompressionSettings()
        s.trimStart = 30; s.trimEnd = 45
        let trimmedAway = SettingsResolver.resolve(info: info(duration: 12), settings: s)
        let untrimmed = SettingsResolver.resolve(info: info(duration: 12), settings: CompressionSettings())
        XCTAssertEqual(trimmedAway.estimatedBytes, untrimmed.estimatedBytes)
    }

    func testResolutionAndFPSCaps() {
        var s = CompressionSettings()
        s.maxLongSide = 1280
        s.fps = .fps24
        var i = info(); i.fps = 60
        let r = SettingsResolver.resolve(info: i, settings: s)
        XCTAssertEqual(r.spec.width, 1280); XCTAssertEqual(r.spec.height, 720); XCTAssertEqual(r.spec.fps, 24)
    }
}

final class CompressPresetTests: XCTestCase {
    func testPresetIDsAreUnique() {
        XCTAssertEqual(Set(CompressPresets.all.map(\.id)).count, CompressPresets.all.count)
    }

    func testRequiredPresetsExist() {
        for id in ["whatsapp", "telegram", "discord", "email", "instagram", "tiktok", "x", "shorts", "messages"] {
            XCTAssertNotNil(CompressPresets.preset(id: id), id)
        }
    }

    func testSizePresetsStayUnderPlatformLimits() {
        func mb(_ id: String) -> Double {
            guard case .targetSize(let b) = CompressPresets.preset(id: id)!.mode else { return .infinity }
            return Double(b) / 1_000_000
        }
        XCTAssertLessThan(mb("whatsapp"), 16)
        XCTAssertLessThan(mb("discord"), 10)
        XCTAssertLessThan(mb("email"), 25)
    }

    func testApplyPresetSetsEverything() {
        let p = CompressPresets.preset(id: "whatsapp")!
        let s = p.apply(to: CompressionSettings())
        XCTAssertEqual(s.presetID, "whatsapp")
        XCTAssertEqual(s.maxLongSide, 1280)
        XCTAssertEqual(s.mode, p.mode)
    }
}

final class CompressFormatsTests: XCTestCase {
    func testEveryPromisedExtensionHasARoute() {
        for ext in CompressFormats.allExtensions {
            XCTAssertNotEqual(CompressFormats.route(forExtension: ext), .unsupported, ext)
        }
    }

    func testRoutes() {
        XCTAssertEqual(CompressFormats.route(forExtension: "MP4"), .native)
        XCTAssertEqual(CompressFormats.route(forExtension: "mov"), .native)
        XCTAssertEqual(CompressFormats.route(forExtension: "mkv"), .ffmpeg)
        XCTAssertEqual(CompressFormats.route(forExtension: "avi"), .ffmpeg)
        XCTAssertEqual(CompressFormats.route(forExtension: "webm"), .ffmpeg)
        XCTAssertEqual(CompressFormats.route(forExtension: "wmv"), .ffmpeg)
        XCTAssertEqual(CompressFormats.route(forExtension: "flv"), .ffmpeg)
        XCTAssertEqual(CompressFormats.route(forExtension: "ts"), .ffmpeg)
        XCTAssertEqual(CompressFormats.route(forExtension: "pdf"), .unsupported)
    }

    /// A HEIC file is a still image and the picker only offers videos.
    func testStillImagesAreNotRouted() {
        XCTAssertEqual(CompressFormats.route(forExtension: "heic"), .unsupported)
    }

    func testNativeAndFFmpegSetsDoNotOverlap() {
        XCTAssertTrue(CompressFormats.nativeExtensions.isDisjoint(with: CompressFormats.ffmpegExtensions))
    }

    func testUniqueOutputNames() throws {
        let dir = outputDir()
        let a = CompressNaming.outputURL(for: "Holiday.mkv", in: dir)
        XCTAssertEqual(a.lastPathComponent, "Holiday-compressed.mp4")
        try Data().write(to: a)
        let b = CompressNaming.outputURL(for: "Holiday.mkv", in: dir)
        XCTAssertEqual(b.lastPathComponent, "Holiday-compressed-2.mp4")
    }

    func testNamesAreSanitised() {
        XCTAssertEqual(CompressNaming.sanitized("a/b:c*d"), "a_b_c_d")
        XCTAssertEqual(CompressNaming.sanitized("   "), "Video")
    }

    func testErrorMapping() {
        XCTAssertEqual(CompressError.map(CancellationError()), .cancelled)
        XCTAssertEqual(CompressError.map(CompressError.diskFull), .diskFull)
        let disk = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        XCTAssertEqual(CompressError.map(disk), .diskFull)
        XCTAssertNotNil(CompressError.protectedContent.errorDescription)
        XCTAssertTrue(CompressError.map(NSError(domain: "x", code: 1)).errorDescription?.contains("couldn't be compressed") == true)
    }

    func testByteFormatting() {
        XCTAssertFalse(ToolFormat.bytes(1_500_000).isEmpty)
        XCTAssertEqual(ToolFormat.megabytes(2_500_000), 2.5, accuracy: 0.001)
    }
}

/// Stops that come before a pump exists must still reach it, or the pump waits for ever (cancel / writer-failure race).
final class PumpSetTests: XCTestCase {
    private final class FakePump: Stoppable {
        private let lock = NSLock()
        private var count = 0
        var stops: Int { lock.lock(); defer { lock.unlock() }; return count }
        func stop() { lock.lock(); count += 1; lock.unlock() }
    }

    func testStopReachesPumpsAlreadyAdded() {
        let set = PumpSet()
        let a = FakePump(), b = FakePump()
        set.add(a); set.add(b)
        set.stopAll()
        XCTAssertGreaterThanOrEqual(a.stops, 1)
        XCTAssertGreaterThanOrEqual(b.stops, 1)
    }

    func testStopBeforeAddStopsTheLatePump() {
        let set = PumpSet()
        let first = FakePump(), late = FakePump()
        set.add(first)
        set.stopAll()          // the first pump failed while the second was still being set up
        set.add(late)
        XCTAssertGreaterThanOrEqual(first.stops, 1)
        XCTAssertEqual(late.stops, 1, "a pump added after the stop must be stopped as it arrives")
    }

    func testStopWithNothingAddedYetStillLatches() {
        let set = PumpSet()
        set.stopAll()
        let late = FakePump()
        set.add(late)
        XCTAssertEqual(late.stops, 1)
    }

    func testClearAfterStopKeepsTheLatch() {
        let set = PumpSet()
        set.stopAll()
        set.clear()
        let late = FakePump()
        set.add(late)
        XCTAssertEqual(late.stops, 1)
    }

    func testConcurrentAddAndStopNeverMissesAPump() {
        for _ in 0..<200 {
            let set = PumpSet()
            let pumps = (0..<4).map { _ in FakePump() }
            let done = expectation(description: "added")
            done.expectedFulfillmentCount = 2
            DispatchQueue.global().async { pumps.forEach { set.add($0) }; done.fulfill() }
            DispatchQueue.global().async { set.stopAll(); done.fulfill() }
            wait(for: [done], timeout: 5)
            pumps.forEach { XCTAssertGreaterThanOrEqual($0.stops, 1) }
        }
    }
}
