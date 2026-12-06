import XCTest

/// PROBE ONLY (branch scrub-probe): filter tiles, and the preview's messages on a narrow canvas.
final class ScrubProbeUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    private func launch(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-mtScreen", screen, "-mtNoAds", "YES"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        _ = app.otherElements["timeline"].waitForExistence(timeout: 90)
        pause(5)
        return app
    }

    private func pause(_ s: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
        print("PROBE shot \(name)")
    }

    private func toolbar(_ app: XCUIApplication, _ label: String) {
        let b = app.buttons[label].firstMatch
        if !b.waitForExistence(timeout: 10) { print("PROBE no button \(label)"); return }
        for _ in 0..<5 where !(b.isHittable && b.frame.maxX < app.frame.maxX) {
            let y = b.frame.midY
            let o = app.coordinate(withNormalizedOffset: .zero)
            o.withOffset(CGVector(dx: app.frame.width - 40, dy: y)).press(forDuration: 0.05, thenDragTo: o.withOffset(CGVector(dx: 80, dy: y)), withVelocity: .slow, thenHoldForDuration: 0.2)
            pause(0.8)
        }
        b.tap()
    }

    func testFilterTiles() {
        let app = launch("editor")
        toolbar(app, "Filters")
        pause(1); shot(app, "filters-1s")
        pause(12); shot(app, "filters-13s")
        pause(30); shot(app, "filters-43s")
        let note = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'probe '")).firstMatch
        print("PROBE filters note: \(note.exists ? note.label : "missing")")
    }

    func testEmptyEditorWithDrawer() {
        let app = launch("editor-empty")
        shot(app, "empty")
        toolbar(app, "Media")
        pause(2); shot(app, "empty-drawer")
    }

    func testRecordingBadge() {
        let app = launch("editor")
        toolbar(app, "Audio")
        pause(1)
        let record = app.buttons["Record voiceover"]
        for _ in 0..<5 where !(record.exists && record.isHittable) { app.swipeUp(velocity: .slow); pause(0.8) }
        if record.exists { record.tap() } else { print("PROBE no record button") }
        pause(2); shot(app, "countdown")
        pause(5); shot(app, "recording")
        if app.buttons["Stop recording"].exists { app.buttons["Stop recording"].tap() }
    }
}
