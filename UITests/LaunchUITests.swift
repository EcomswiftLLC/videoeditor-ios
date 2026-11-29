import XCTest

/// Placeholder until the full landscape and first-run suites land: the app launches and shows a window.
final class LaunchUITests: XCTestCase {
    func testLaunches() {
        let app = XCUIApplication()
        app.launchArguments = ["-mtNoAds", "YES"]
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30))
    }
}
