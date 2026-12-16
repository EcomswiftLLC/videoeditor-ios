import XCTest
import UIKit

/// Opens each debug screen on a device rotated to landscape and saves a screenshot of it. Each test fails when the
/// window does not end up wider than it is tall, so a rotation that silently did not happen never passes.
/// Run by the `ipad-landscape` and `iphone-landscape` CI jobs.
final class LandscapeUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
    }

    /// The simulator hands back its portrait frame buffer with a landscape picture lying on its side, so turn it upright.
    private func uprightScreenshot() -> UIImage {
        let source: UIImage = XCUIScreen.main.screenshot().image
        let sourceFormat = UIGraphicsImageRendererFormat()
        sourceFormat.scale = source.scale
        let image: UIImage = UIGraphicsImageRenderer(size: source.size, format: sourceFormat).image { _ in source.draw(at: .zero) }
        guard image.size.height > image.size.width else { return image }
        let size = CGSize(width: image.size.height, height: image.size.width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.translateBy(x: 0, y: size.height)
            context.cgContext.rotate(by: -.pi / 2)
            image.draw(at: .zero)
        }
    }

    private func check(_ screen: String, settle: TimeInterval = 8, file: StaticString = #filePath, line: UInt = #line) {
        let app = XCUIApplication()
        app.launchArguments = ["-mtScreen", screen, "-mtNoAds", "YES"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft

        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 30), "No app window for \(screen)", file: file, line: line)
        let deadline = Date().addingTimeInterval(12)
        while Date() < deadline, window.frame.width <= window.frame.height {
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        RunLoop.current.run(until: Date().addingTimeInterval(settle))

        let frame = window.frame
        let shot = XCTAttachment(image: uprightScreenshot())
        shot.name = "landscape-\(screen)"
        shot.lifetime = .keepAlways
        add(shot)

        XCTAssertGreaterThan(frame.width, frame.height, "\(screen): window is \(Int(frame.width))x\(Int(frame.height)), not landscape", file: file, line: line)
        XCTAssertTrue(app.state == .runningForeground, "\(screen): app left the foreground", file: file, line: line)
        app.terminate()
    }

    func testOnboarding() { check("onboarding") }
    func testHome() { check("home") }
    func testNewProject() { check("new-project") }
    func testEditor() { check("editor", settle: 14) }
    func testEditorText() { check("editor-text", settle: 14) }
    func testEditorAudio() { check("editor-audio", settle: 14) }
    func testEditorColor() { check("editor-color", settle: 14) }
    func testEditorTransitions() { check("editor-transitions", settle: 14) }
    func testExport() { check("export", settle: 14) }
    func testSettings() { check("settings") }
    func testLicences() { check("licenses") }
    func testCompress() { check("compress") }
    func testCompressSettings() { check("compress-setup", settle: 14) }
    func testCompressResults() { check("compress-results", settle: 60) }
    func testConvert() { check("convert") }
    func testConvertSettings() { check("convert-setup", settle: 14) }
    func testConvertResults() { check("convert-results", settle: 30) }
    func testFormatsGuide() { check("formats") }
    func testLicenceTexts() { check("license-texts") }
}

/// Walks the real first-run path in portrait: welcome, Get started, Home, Settings and back, then the sample project
/// opens in the editor, plays and pauses, splits, undoes and closes.
final class FirstRunUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func screenshot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testWelcomeHomeSettingsAndEditor() {
        XCUIDevice.shared.orientation = .portrait
        addUIInterruptionMonitor(withDescription: "System alert") { alert in
            for label in ["Ask App Not to Track", "Don’t Allow", "Don't Allow", "Not Now", "OK"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
        let app = XCUIApplication()
        // The launch argument overrides the stored value, so every run starts on the welcome screen.
        app.launchArguments = ["-mt.hasOnboarded", "NO", "-mtNoAds", "YES"]
        app.launch()

        let getStarted = app.buttons["Get started"]
        XCTAssertTrue(getStarted.waitForExistence(timeout: 30), "Welcome screen has no Get started button")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'stay on your device'")).firstMatch.exists,
                      "the privacy line is missing")
        getStarted.tap()

        let newProject = app.buttons["New project"]
        XCTAssertTrue(newProject.waitForExistence(timeout: 20), "Home has no New project button")
        XCTAssertTrue(app.buttons["Settings"].exists, "Home has no Settings button")

        app.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 10), "Settings has no Done button")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'Rate Montara'")).firstMatch.exists,
                       "Settings must not link to an App Store page that does not exist yet")
        XCTAssertTrue(app.buttons["settings.reportAd"].exists, "Settings has no Report an ad row")
        app.buttons["Done"].tap()
        XCTAssertTrue(newProject.waitForExistence(timeout: 10))

        let sample = app.buttons["Try the sample project"]
        XCTAssertTrue(sample.waitForExistence(timeout: 10), "Home has no sample project button")
        sample.tap()

        let play = app.buttons["Play"]
        XCTAssertTrue(play.waitForExistence(timeout: 90), "the editor did not open")
        XCTAssertTrue(app.buttons["Export"].exists, "the editor has no Export button")
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        screenshot(app, "first-run-editor")

        // Play for a moment, then pause with the playhead inside the first clip.
        let spot = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: play.frame.midX, dy: play.frame.midY))
        play.tap()
        let pause = app.buttons["Pause"]
        XCTAssertTrue(pause.waitForExistence(timeout: 10), "Play did not start playback")
        // Wait until the playhead has really moved (the first preview can take a moment on a simulator).
        let time = app.staticTexts["Time"]
        if time.waitForExistence(timeout: 5) {
            expectation(for: NSPredicate(format: "NOT (value BEGINSWITH '0.0 seconds')"), evaluatedWith: time)
            waitForExpectations(timeout: 30)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        // Playback may already have reached the end on a slow simulator; then it has stopped by itself.
        // Tapped by position: the Pause button turns back into Play the moment playback ends.
        if pause.exists { spot.tap() }
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 20), "playback did not pause")

        // Scrub to a known spot whatever playback left behind (it may have run to the very end, where Split has
        // nothing to cut): drag right until the playhead is at the start, then a little left into the first clip.
        let timeline = app.otherElements["timeline"]
        if timeline.waitForExistence(timeout: 5) {
            for _ in 0..<3 {
                let from = timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.97))
                let to = timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.97))
                from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0.3)
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.6))
            let from = timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.97))
            let to = timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97))
            from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.4)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        screenshot(app, "first-run-before-split")

        // Split at the playhead, then undo it.
        let split = app.buttons["Split"]
        XCTAssertTrue(split.waitForExistence(timeout: 10), "the tool bar has no Split")
        split.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        screenshot(app, "first-run-after-split")
        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: undo)
        waitForExpectations(timeout: 10)
        undo.tap()
        screenshot(app, "first-run-after-undo")

        // The banner never shows inside the editor.
        XCTAssertFalse(app.descendants(matching: .any)["Advertisement"].exists, "an ad element is inside the editor")

        app.buttons["Close"].tap()
        XCTAssertTrue(newProject.waitForExistence(timeout: 15), "closing the editor did not return to Home")
    }

    /// A short sideways drag that starts on a clip moves through the video; only a tap selects the clip.
    func testShortDragOnAClipScrubs() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-mtScreen", "editor", "-mtNoAds", "YES"]
        app.launch()
        let clip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Clip 1,'")).firstMatch
        XCTAssertTrue(clip.waitForExistence(timeout: 90), "the editor did not open")
        let time = app.staticTexts["Time"]
        XCTAssertTrue(time.waitForExistence(timeout: 10), "the editor has no time readout")
        RunLoop.current.run(until: Date().addingTimeInterval(5))

        let before = "\(time.value ?? "")"
        let from = clip.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: min(40, clip.frame.width / 2), dy: clip.frame.height / 2))
        from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: -30, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.4)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertNotEqual("\(time.value ?? "")", before, "a short drag on a clip did not move the playhead")
        XCTAssertFalse(clip.isSelected, "a short drag on a clip selected it")

        clip.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: min(40, clip.frame.width / 2), dy: clip.frame.height / 2)).tap()
        expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: clip)
        waitForExpectations(timeout: 10)
    }

    /// The editor never contains an ad.
    func testNoBannerInEditor() {
        let app = XCUIApplication()
        app.launchArguments = ["-mtScreen", "editor", "-mtNoAds", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Export"].waitForExistence(timeout: 90), "the editor did not open")
        XCTAssertFalse(app.descendants(matching: .any)["Advertisement"].exists, "an ad element is inside the editor")
    }

    /// Settings has a Report an ad row (Guideline 2.5.18), and tapping it does something: Mail opens, or the app shows
    /// the support address with a Copy address button (a simulator has no Mail app).
    func testSettingsHasReportAnAdRow() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-mtScreen", "settings", "-mtNoAds", "YES"]
        app.launch()

        let row = app.buttons["settings.reportAd"]
        if !row.waitForExistence(timeout: 30) {
            for _ in 0..<4 where !row.exists { app.swipeUp() }
        }
        XCTAssertTrue(row.exists, "Settings has no Report an ad row")
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.isHittable, "the Report an ad row cannot be tapped")
        XCTAssertTrue(row.label.contains("Report an ad"), "the row reads \(row.label)")

        row.tap()
        let copy = app.alerts.buttons["Copy address"]
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deadline = Date().addingTimeInterval(10)
        var outcome = false
        while Date() < deadline, !outcome {
            outcome = copy.exists || app.state != .runningForeground || springboard.alerts.firstMatch.exists
            if !outcome { RunLoop.current.run(until: Date().addingTimeInterval(0.5)) }
        }
        XCTAssertTrue(outcome, "tapping Report an ad did nothing")
        if copy.exists {
            XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS 'support@ecomswiftllc.com'")).firstMatch.exists,
                          "the alert does not give the support address")
            copy.tap()
        }
    }
}
