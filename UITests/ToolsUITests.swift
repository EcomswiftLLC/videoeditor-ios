import XCTest

/// The Compress and Convert tools through the real screens: from Home, with a bundled sample, to a saved result.
/// Run by the `ipad-landscape` and `iphone-landscape` CI jobs (in portrait; the landscape pictures are
/// `LandscapeUITests`).
final class ToolsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        addUIInterruptionMonitor(withDescription: "System alert") { alert in
            for label in ["Ask App Not to Track", "Don’t Allow", "Don't Allow", "Not Now", "Allow", "OK"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
    }

    private func launchHome() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-mt.hasOnboarded", "YES", "-mtNoAds", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["tool.compress"].waitForExistence(timeout: 30), "Home has no Compress tool")
        XCTAssertTrue(app.buttons["tool.convert"].exists, "Home has no Convert tool")
        return app
    }

    /// Scrolls until the element can be tapped. `bar` is a button pinned to the bottom of the screen: an element can
    /// count as hittable while it is still behind that bar, and a tap there would press the pinned button instead.
    private func reach(_ element: XCUIElement, in app: XCUIApplication, above bar: XCUIElement? = nil,
                       file: StaticString = #filePath, line: UInt = #line) {
        _ = element.waitForExistence(timeout: 15)
        func covered() -> Bool {
            guard let bar, bar.exists else { return false }
            let a = element.frame, b = bar.frame
            return a.minX < b.maxX && b.minX < a.maxX && a.maxY > b.minY
        }
        // A row right at the bottom edge is hittable but sits in the home indicator zone, where a tap can be swallowed.
        func lowest() -> Bool {
            let window = app.windows.element(boundBy: 0).frame
            return element.exists && element.frame.maxY > window.maxY - 60
        }
        for _ in 0..<8 where !(element.exists && element.isHittable) || covered() || lowest() { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.exists && element.isHittable && !covered(), "cannot reach \(element)", file: file, line: line)
    }

    private func screenshot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Waits for the "Saved to Photos" message, answering the permission prompt if it appears. The prompt shows only the
    /// first time (some runners grant access beforehand) and the message goes away by itself, so both are watched at once.
    private func confirmSavedToPhotos(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let saved = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Saved to Photos'")).firstMatch
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            if saved.exists { return }
            for label in ["Allow", "OK", "Allow Access"] where springboard.alerts.buttons[label].exists {
                springboard.alerts.buttons[label].tap()
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTFail("Save to Photos did not finish with its message", file: file, line: line)
    }

    /// Every tool screen at the largest text size, captured for review (top and two scrolled positions).
    func testLargestTextSizeOnTheTools() {
        for screen in ["compress", "compress-setup", "compress-results", "convert", "convert-setup", "convert-results", "formats", "license-texts"] {
            let app = XCUIApplication()
            app.launchArguments = ["-mt.hasOnboarded", "YES", "-mtNoAds", "YES", "-mtScreen", screen,
                                   "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
            app.launch()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "\(screen) did not open")
            RunLoop.current.run(until: Date().addingTimeInterval(screen.hasSuffix("results") ? 25 : 8))
            screenshot(app, "xxxl-tools-\(screen)")
            for page in 2...3 {
                app.swipeUp(velocity: .slow)
                screenshot(app, "xxxl-tools-\(screen)-\(page)")
            }
            app.terminate()
        }
    }

    func testToolsOpenFromHomeAndClose() {
        let app = launchHome()
        screenshot(app, "tools-home")

        app.buttons["tool.compress"].tap()
        XCTAssertTrue(app.buttons["chooseVideos"].waitForExistence(timeout: 15), "Compress has no Choose videos")
        XCTAssertTrue(app.buttons["importFiles"].exists, "Compress has no Import from Files")
        XCTAssertTrue(app.buttons["trySample"].exists, "Compress has no sample")
        app.buttons["toolClose"].tap()

        XCTAssertTrue(app.buttons["tool.convert"].waitForExistence(timeout: 15), "closing Compress did not return to Home")
        app.buttons["tool.convert"].tap()
        XCTAssertTrue(app.buttons["chooseFiles"].waitForExistence(timeout: 15), "Convert has no Choose files")
        XCTAssertTrue(app.buttons["choosePhotos"].exists, "Convert has no Choose from Photos")
        reach(app.buttons["formatsRow"], in: app)
        app.buttons["formatsRow"].tap()
        XCTAssertTrue(app.staticTexts["Formats guide"].waitForExistence(timeout: 10), "the formats guide did not open")
        screenshot(app, "tools-formats")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["toolClose"].waitForExistence(timeout: 10))
        app.buttons["toolClose"].tap()
        XCTAssertTrue(app.buttons["tool.compress"].waitForExistence(timeout: 15))
    }

    func testCompressASampleCompareAndSave() {
        let app = launchHome()
        app.buttons["tool.compress"].tap()
        XCTAssertTrue(app.buttons["trySample"].waitForExistence(timeout: 15))
        app.buttons["trySample"].tap()
        let sample = app.buttons["sample-city-night.mp4"]
        XCTAssertTrue(sample.waitForExistence(timeout: 15), "the sample list is empty")
        sample.tap()

        let compress = app.buttons["compressButton"]
        XCTAssertTrue(compress.waitForExistence(timeout: 60), "the settings did not open")
        XCTAssertTrue(app.staticTexts["estimateText"].waitForExistence(timeout: 10), "no size estimate")
        reach(app.buttons["preset-whatsapp"], in: app, above: compress)
        app.buttons["preset-whatsapp"].tap()
        reach(app.buttons["advancedToggle"], in: app, above: compress)
        app.buttons["advancedToggle"].tap()
        reach(app.sliders["Trim end"], in: app)
        screenshot(app, "tools-compress-advanced")
        compress.tap()

        XCTAssertTrue(app.staticTexts["savedText"].waitForExistence(timeout: 240), "compression did not finish with a result")
        screenshot(app, "tools-compress-result")

        let compare = app.buttons["compare-city-night.mp4"]
        reach(compare, in: app)
        compare.tap()
        XCTAssertTrue(app.buttons["playCompressed"].waitForExistence(timeout: 30), "the comparison did not open")
        screenshot(app, "tools-compare")
        app.navigationBars.buttons["Done"].tap()

        let save = app.buttons["saveToPhotos"]
        reach(save, in: app)
        save.tap()
        confirmSavedToPhotos(app)
        reach(app.buttons["share"], in: app)
        reach(app.buttons["saveToFiles"], in: app)
    }

    func testConvertASampleToSoundAndTryAnotherFormat() {
        let app = launchHome()
        app.buttons["tool.convert"].tap()
        let sample = app.buttons["sample-sweep"]
        reach(sample, in: app)
        sample.tap()

        let convert = app.buttons["convertButton"]
        XCTAssertTrue(convert.waitForExistence(timeout: 30), "the settings did not open")
        let audio = app.buttons["Audio"]
        reach(audio, in: app, above: convert)
        audio.tap()
        let mp3 = app.buttons["format-mp3"]
        reach(mp3, in: app, above: convert)
        mp3.tap()
        reach(app.buttons["advancedToggle"], in: app, above: convert)
        app.buttons["advancedToggle"].tap()
        screenshot(app, "tools-convert-settings")
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: convert)
        waitForExpectations(timeout: 30)
        convert.tap()

        XCTAssertTrue(app.buttons["shareAll"].waitForExistence(timeout: 240), "the conversion did not finish with a result")
        screenshot(app, "tools-convert-result")
        XCTAssertTrue(app.buttons["saveFiles"].exists, "no Save to Files")
        XCTAssertFalse(app.buttons["savePhotos"].exists, "Photos does not take sound files")

        let another = app.buttons["another"]
        reach(another, in: app)
        another.tap()
        XCTAssertTrue(convert.waitForExistence(timeout: 15), "Convert to another format did not return to the settings")
    }

    /// A sample can be tried without scrolling: on the smallest supported iPhone, on the standard ones and on iPads
    /// (the QA matrix runs this on iphone-small, ipad-mini and ipad-pro). The element must be hittable on first
    /// sight, with no swipe, and clear of the home indicator zone at the bottom edge.
    private func assertOnFirstScreen(_ element: XCUIElement, _ what: String, in app: XCUIApplication,
                                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 20), "\(what) is not on the screen", file: file, line: line)
        XCTAssertTrue(element.isHittable, "\(what) is not hittable without scrolling", file: file, line: line)
        let window = app.windows.element(boundBy: 0).frame
        XCTAssertLessThan(element.frame.maxY, window.maxY - 34, "\(what) is in the home indicator zone without scrolling", file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.minY, 0, "\(what) starts above the screen", file: file, line: line)
    }

    func testSamplesAreInReachWithoutScrolling() {
        let app = launchHome()
        assertOnFirstScreen(app.buttons["Try the sample project"], "Home: Try the sample project", in: app)
        screenshot(app, "first-screen-home")

        app.buttons["tool.compress"].tap()
        assertOnFirstScreen(app.buttons["trySample"], "Compress: Try a sample video", in: app)
        screenshot(app, "first-screen-compress")
        app.buttons["toolClose"].tap()

        XCTAssertTrue(app.buttons["tool.convert"].waitForExistence(timeout: 15))
        app.buttons["tool.convert"].tap()
        XCTAssertTrue(app.buttons["chooseFiles"].waitForExistence(timeout: 15), "Convert has no Choose files")
        assertOnFirstScreen(app.buttons["sample-sweep"], "Convert: the Color sweep sample", in: app)
        screenshot(app, "first-screen-convert")
    }

    /// The Ad privacy choices row is listed in every region. Which state it shows (a button, or a plain line that says
    /// the choices are not required here or not available right now) depends only on what Google reports.
    func testAdPrivacyChoicesRowIsAlwaysListed() {
        let app = launchHome()
        app.buttons["Settings"].tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Ad privacy choices'")).firstMatch
        reach(row, in: app)
        XCTAssertTrue(row.exists, "Settings has no Ad privacy choices row")
        XCTAssertTrue(row.label.contains("Not required in your region") || row.label.contains("Not available right now")
                      || row.label == "Ad privacy choices", "unexpected row state: \(row.label)")
        screenshot(app, "settings-ad-privacy-choices")
    }

    func testSettingsAndLicensesCoverTheTools() {
        let app = launchHome()
        app.buttons["Settings"].tap()
        let clear = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Clear temporary files'")).firstMatch
        reach(clear, in: app)
        let licenses = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Open-source and font licenses'")).firstMatch
        reach(licenses, in: app)
        licenses.tap()
        XCTAssertTrue(app.staticTexts["FFmpeg"].waitForExistence(timeout: 10), "Licenses has no FFmpeg notice")
        let texts = app.buttons["licenseTexts"]
        reach(texts, in: app)
        texts.tap()
        XCTAssertTrue(app.staticTexts["FFmpeg: GNU Lesser General Public License 2.1"].waitForExistence(timeout: 10))
        screenshot(app, "tools-license-texts")
    }
}
