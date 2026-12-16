import XCTest
@testable import Montara

/// A trim belongs to one file: it must never carry over to a different file or to a batch.
@MainActor
final class ConvertQueueTrimTests: XCTestCase {
    private func fileURL(_ name: String) -> URL {
        // The queue only needs a URL here; reading the file is not part of what these tests check.
        FileManager.default.temporaryDirectory.appendingPathComponent("ConvertTrimTests/\(name).mp4")
    }

    func testTrimStaysWithTheSameSingleFile() {
        let queue = ConversionQueue()
        queue.addLocal(url: fileURL("a"), displayName: "a.mp4")
        queue.spec.trim = 2...5
        queue.add(urls: [], scoped: false)
        XCTAssertEqual(queue.spec.trim, 2...5)
    }

    func testRemovingTheFileAndAddingAnotherClearsTheTrim() throws {
        let queue = ConversionQueue()
        queue.addLocal(url: fileURL("a"), displayName: "a.mp4")
        queue.spec.trim = 2...5
        queue.remove(try XCTUnwrap(queue.items.first))
        XCTAssertNil(queue.spec.trim, "removing the only file clears its trim")
        queue.addLocal(url: fileURL("b"), displayName: "b.mp4")
        XCTAssertNil(queue.spec.trim, "the replacement file starts untrimmed")
    }

    func testAddingASecondFileClearsTheTrimAndItDoesNotComeBack() throws {
        let queue = ConversionQueue()
        queue.addLocal(url: fileURL("a"), displayName: "a.mp4")
        queue.spec.trim = 1...3
        queue.add(urls: [fileURL("b")], scoped: false)
        XCTAssertEqual(queue.items.count, 2)
        XCTAssertNil(queue.spec.trim, "a batch has no trim (the trim controls are hidden for it)")
        queue.remove(try XCTUnwrap(queue.items.last))
        XCTAssertEqual(queue.items.count, 1)
        XCTAssertNil(queue.spec.trim, "the trim does not return when the batch shrinks back to one")
    }

    func testStartingOverClearsTheTrim() {
        let queue = ConversionQueue()
        queue.addLocal(url: fileURL("a"), displayName: "a.mp4")
        queue.spec.trim = 1...3
        queue.removeAll()
        XCTAssertNil(queue.spec.trim)
        queue.addLocal(url: fileURL("b"), displayName: "b.mp4")
        XCTAssertNil(queue.spec.trim)
    }

    func testAddingToAnEmptyListClearsAStrayTrim() {
        let queue = ConversionQueue()
        queue.spec.trim = 1...2
        queue.addLocal(url: fileURL("a"), displayName: "a.mp4")
        XCTAssertNil(queue.spec.trim)
    }

    func testTrimOutsideTheFileIsIgnored() {
        var spec = ConvertSpec()
        let short = Samples.probe(video: .h264, audio: .aac, native: true, duration: 12)
        spec.trim = 30...45
        XCTAssertNil(spec.fitted(to: short).trim, "starts after the end of the file")
        spec.trim = 5...12.5
        XCTAssertNil(spec.fitted(to: short).trim, "ends past the end of the file")
        spec.trim = -1...5
        XCTAssertNil(spec.fitted(to: short).trim, "starts before the file")
        spec.trim = 5...12.04
        XCTAssertEqual(spec.fitted(to: short).trim, 5...12.04, "within the rounding allowance at the end")
        spec.trim = 2...8
        XCTAssertEqual(spec.fitted(to: short).trim, 2...8)
        // Nothing else changes.
        spec.trim = 30...45
        spec.mute = true
        XCTAssertEqual(spec.fitted(to: short).mute, true)
    }

    func testIgnoredTrimDoesNotForceAReencode() throws {
        var spec = ConvertSpec()
        spec.trim = 30...45
        let short = Samples.probe(video: .h264, audio: .aac, native: true, duration: 12)
        let fitted = spec.fitted(to: short)
        XCTAssertFalse(fitted.altersPicture)
        XCTAssertFalse(fitted.altersSound)
    }
}
