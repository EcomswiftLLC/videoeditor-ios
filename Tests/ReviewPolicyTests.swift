import XCTest
@testable import Montara

/// The rating rule, the write-review link and the ad setup (one banner unit, nothing before an export).
final class ReviewPolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func ago(days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

    private func eligible() -> ReviewPromptPolicy.State {
        ReviewPromptPolicy.State(successfulExports: 3, sessions: 1, installDate: ago(days: 2),
                                 lastPromptDate: nil, lastPromptVersion: nil)
    }

    private func asks(_ state: ReviewPromptPolicy.State, version: String = "1.0.0") -> Bool {
        ReviewPromptPolicy.shouldPrompt(state: state, now: now, currentVersion: version)
    }

    func testAsksFromTheThirdSavedExport() {
        XCTAssertTrue(asks(eligible()))
        var s = eligible(); s.successfulExports = 2
        XCTAssertFalse(asks(s))
    }

    func testNeedsTwoDaysOrThreeSessions() {
        var s = eligible(); s.installDate = ago(days: 1.9); s.sessions = 2
        XCTAssertFalse(asks(s))
        s.sessions = 3
        XCTAssertTrue(asks(s))
    }

    func testOncePerVersionAndOneHundredAndTwentyDaysApart() {
        var s = eligible(); s.lastPromptVersion = "1.0.0"; s.lastPromptDate = ago(days: 200)
        XCTAssertFalse(asks(s))
        XCTAssertTrue(asks(s, version: "1.1.0"))
        s.lastPromptDate = ago(days: 119)
        XCTAssertFalse(asks(s, version: "1.1.0"))
    }

    func testTrackerCountsSavesAndRemembersThePrompt() throws {
        let name = "mt.tests.review"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        var clock = now
        let tracker = ReviewPromptTracker(defaults: defaults, clock: { clock })
        for _ in 0..<3 { tracker.recordSession() }
        XCTAssertFalse(tracker.recordSavedExport(version: "1.0.0"))
        XCTAssertFalse(tracker.recordSavedExport(version: "1.0.0"))
        XCTAssertTrue(tracker.recordSavedExport(version: "1.0.0"))
        tracker.recordPromptShown(version: "1.0.0")
        clock = clock.addingTimeInterval(365 * 86_400)
        XCTAssertFalse(tracker.recordSavedExport(version: "1.0.0"))
        XCTAssertTrue(tracker.recordSavedExport(version: "1.1.0"))
    }

    func testRateRowOpensTheWriteReviewPage() {
        XCTAssertEqual(AppInfo.writeReviewURL.absoluteString, "https://apps.apple.com/app/id6840748277?action=write-review")
    }

    func testTheBannerIsTheOnlyAdUnit() {
        XCTAssertNotNil(AdsConfiguration.bannerUnitID)
        let keys = (Bundle.main.infoDictionary ?? [:]).keys.filter { $0.hasSuffix("AdUnitID") }
        XCTAssertEqual(keys.sorted(), [AdsConfiguration.bannerKey])
    }

    @MainActor
    func testLicencesScreenShowsPlainCredits() {
        let lines = LicensesView.sampleCredits()
        XCTAssertFalse(lines.isEmpty)
        XCTAssertFalse(lines.contains { $0.contains("|") || $0.contains("`") || $0.hasPrefix("#") })
    }
}
