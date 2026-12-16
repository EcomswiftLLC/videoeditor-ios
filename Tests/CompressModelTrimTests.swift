import XCTest
@testable import Montara

/// A trim belongs to one video: it must never carry over to a different video.
@MainActor
final class CompressModelTrimTests: XCTestCase {
    private func clip(_ name: String, duration: Double = 4) async throws -> URL {
        try await SyntheticVideo.make(.init(duration: duration, width: 320, height: 180, fps: 15, audio: false, bitrate: 500_000, name: name))
    }

    private func trim(_ model: CompressModel, _ start: Double, _ end: Double) {
        model.settings.trimStart = start
        model.settings.trimEnd = end
    }

    private func assertNoTrim(_ model: CompressModel, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(model.settings.trimStart, message, file: file, line: line)
        XCTAssertNil(model.settings.trimEnd, message, file: file, line: line)
    }

    func testTrimIsKeptWhileTheSameSingleVideoStays() async throws {
        let model = CompressModel()
        await model.add(urls: [try await clip("keep")])
        XCTAssertEqual(model.items.count, 1)
        trim(model, 1, 3)
        // Adding nothing new (an empty pick) leaves the trim alone.
        await model.add(urls: [])
        XCTAssertEqual(model.settings.trimStart, 1)
        XCTAssertEqual(model.settings.trimEnd, 3)
    }

    func testCompressMoreVideosClearsTheTrim() async throws {
        let model = CompressModel()
        await model.add(urls: [try await clip("first", duration: 6)])
        trim(model, 2, 5)
        model.finish()
        assertNoTrim(model, "finish() must clear the trim")
        await model.add(urls: [try await clip("second", duration: 3)])
        assertNoTrim(model, "a new video must not inherit the old trim")
    }

    func testRemovingTheVideoAndAddingAnotherClearsTheTrim() async throws {
        let model = CompressModel()
        await model.add(urls: [try await clip("a")])
        trim(model, 1, 3)
        let id = try XCTUnwrap(model.items.first?.id)
        model.remove(id)
        assertNoTrim(model, "removing the only video clears its trim")
        await model.add(urls: [try await clip("b")])
        assertNoTrim(model, "the replacement video starts untrimmed")
    }

    func testTrimSetAfterEmptyingIsClearedForTheNextVideo() async throws {
        // Defensive: even if a trim value is left in the settings while the list is empty,
        // the next video added to the empty list starts untrimmed.
        let model = CompressModel()
        trim(model, 1, 2)
        await model.add(urls: [try await clip("fresh")])
        assertNoTrim(model, "adding to an empty list clears the trim")
    }

    func testAddingASecondVideoClearsTheTrimAndItDoesNotComeBack() async throws {
        let model = CompressModel()
        await model.add(urls: [try await clip("one")])
        trim(model, 1, 3)
        await model.add(urls: [try await clip("two")])
        XCTAssertEqual(model.items.count, 2)
        assertNoTrim(model, "a batch has no trim")
        let second = try XCTUnwrap(model.items.last?.id)
        model.remove(second)
        XCTAssertEqual(model.items.count, 1)
        assertNoTrim(model, "the trim does not return when the batch shrinks back to one")
    }
}
