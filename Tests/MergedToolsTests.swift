import XCTest
@testable import Montara

/// What joining the three tools added: shared temporary files, incoming files, history, licence texts and privacy.
final class ToolWorkspaceTests: XCTestCase {
    func testSlotsKeepTheNameAndNeverCollide() {
        let a = ToolWorkspace.importSlot(fileName: "Holiday.mkv")
        let b = ToolWorkspace.importSlot(fileName: "Holiday.mkv")
        XCTAssertEqual(a.lastPathComponent, "Holiday.mkv")
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(ToolWorkspace.safeName("a/b:c"), "a_b_c")
        XCTAssertEqual(ToolWorkspace.safeName("   "), "File")
    }

    func testClearingRemovesCopiesAndResultsButKeepsTheInbox() throws {
        let copy = ToolWorkspace.importSlot(fileName: "a.mp4")
        let result = ToolWorkspace.newOutputURL(fileName: "b.mp4")
        let waiting = ToolWorkspace.slot(fileName: "c.mp4", in: ToolWorkspace.inboxFolder)
        for url in [copy, result, waiting] { try Data(repeating: 1, count: 2048).write(to: url) }
        XCTAssertGreaterThanOrEqual(ToolWorkspace.usedBytes(), 4096)
        ToolWorkspace.clear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: result.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: waiting.path))
        XCTAssertEqual(ToolWorkspace.usedBytes(), 0)
        ToolWorkspace.clearAtLaunch()
        XCTAssertFalse(FileManager.default.fileExists(atPath: waiting.path))
    }

    @MainActor
    func testAFileFromAnotherAppIsCopiedAndHandedOverOnce() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("shared-\(UUID().uuidString).mp3")
        try Data(repeating: 7, count: 100).write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        _ = IncomingFiles.shared.take()
        XCTAssertFalse(IncomingFiles.shared.receive(URL(string: "https://example.com/a.mp4")!))
        XCTAssertTrue(IncomingFiles.shared.receive(source))
        let taken = IncomingFiles.shared.take()
        XCTAssertEqual(taken.map(\.lastPathComponent), [source.lastPathComponent])
        XCTAssertTrue(IncomingFiles.shared.take().isEmpty)
    }

    func testHistoryKeepsTheLastEntriesAndTheTotal() {
        let suite = "history-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = CompressHistory(defaults: defaults)
        for i in 0..<(CompressHistory.keptEntries + 5) {
            history.record(CompressionResult(id: UUID(), sourceName: "\(i).mov", outputURL: URL(fileURLWithPath: "/tmp/x.mp4"),
                                             originalBytes: 1000, outputBytes: 400, width: 2, height: 2, codec: .h264,
                                             passes: 1, targetBytes: nil))
        }
        let again = CompressHistory(defaults: defaults)
        XCTAssertEqual(again.entries.count, CompressHistory.keptEntries)
        XCTAssertEqual(again.entries.first?.name, "\(CompressHistory.keptEntries + 4).mov")
        XCTAssertEqual(again.totalSavedBytes, Int64(600 * (CompressHistory.keptEntries + 5)))
        again.reset()
        XCTAssertEqual(CompressHistory(defaults: defaults).totalSavedBytes, 0)
    }
}

final class BundleContentTests: XCTestCase {
    func testEveryLicenceTextIsInTheApp() {
        for file in LicenseTextsView.files {
            let text = LicenseTextsView.text(of: file.name)
            XCTAssertFalse((text ?? "").isEmpty, "\(file.name).txt is missing from the app bundle")
        }
        XCTAssertTrue(LicenseTextsView.text(of: "ffmpeg-7.1.1-COPYING.LGPLv2.1")?.contains("GNU LESSER GENERAL PUBLIC LICENSE") == true)
    }

    func testSampleVideosForCompressAreInTheApp() {
        XCTAssertGreaterThanOrEqual(CompressSamplesSheet.samples().count, 3)
    }

    /// The app's own manifest declares only what the app's own code does. The ad SDKs declare their data themselves.
    func testPrivacyManifestIsConsistent() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), options: [], format: nil)
        let manifest = try XCTUnwrap(plist as? [String: Any])
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        XCTAssertNil(manifest["NSPrivacyTrackingDomains"])
        let collected = manifest["NSPrivacyCollectedDataTypes"] as? [[String: Any]] ?? []
        XCTAssertFalse(collected.contains { $0["NSPrivacyCollectedDataTypeTracking"] as? Bool == true })
    }

    func testMontaraCanBeChosenToOpenVideoAndAudio() throws {
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]]
        let identifiers = (types ?? []).flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }
        XCTAssertTrue(identifiers.contains("public.movie"))
        XCTAssertTrue(identifiers.contains("public.audio"))
    }
}
