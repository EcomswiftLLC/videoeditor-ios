import XCTest

/// PROBE ONLY (branch scrub-probe): does a sideways drag that starts on a timeline item scrub, or select the item?
final class ScrubProbeUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    private func run(variant: Int, target: String, preselect: Bool = false) {
        let app = XCUIApplication()
        app.launchArguments = ["-mtScreen", "editor", "-mtNoAds", "YES", "-mtProbe", "\(variant)"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        let timeline = app.otherElements["timeline"]
        guard timeline.waitForExistence(timeout: 90) else { print("PROBE v=\(variant) \(target): no timeline"); return }
        RunLoop.current.run(until: Date().addingTimeInterval(8))
        let time = app.staticTexts["Time"]
        let t = timeline.frame
        var point: CGPoint
        var ribbon: XCUIElement?
        if target == "empty" {
            point = CGPoint(x: t.minX + 60, y: t.minY + t.height * 0.5)
        } else {
            let r = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", target)).firstMatch
            guard r.waitForExistence(timeout: 10) else { print("PROBE v=\(variant) \(target): no ribbon"); return }
            ribbon = r
            let f = r.frame
            point = CGPoint(x: f.minX + min(40, f.width / 2), y: min(f.midY, t.maxY - 6))
        }
        let origin = app.coordinate(withNormalizedOffset: .zero)
        if preselect { origin.withOffset(CGVector(dx: point.x, dy: point.y)).tap(); RunLoop.current.run(until: Date().addingTimeInterval(1.5)) }
        let before = time.exists ? "\(time.value ?? "?")" : "?"
        let beforeX = ribbon?.frame.minX ?? 0
        let wasSelected = ribbon?.isSelected ?? false
        // Pre-selected: grab the middle of the item (its ends are trim handles).
        if preselect, let r = ribbon { point = CGPoint(x: r.frame.minX + min(r.frame.width / 2, 60), y: point.y) }
        let from = origin.withOffset(CGVector(dx: point.x, dy: point.y))
        let dx: CGFloat = preselect ? 60 : -80
        from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: dx, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.4)
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        let after = time.exists ? "\(time.value ?? "?")" : "?"
        print("PROBE v=\(variant) target=\(target) preselect=\(preselect) point=\(Int(point.x)),\(Int(point.y)) timeline=\(Int(t.minY))-\(Int(t.maxY)) time[\(before)]->[\(after)] ribbonX \(Int(beforeX))->\(Int(ribbon?.frame.minX ?? 0)) selected \(wasSelected)->\(ribbon?.isSelected ?? false)")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "probe-\(variant)-\(target)-\(preselect)"
        shot.lifetime = .keepAlways
        add(shot)
        app.terminate()
    }

    private func all(_ variant: Int) {
        for target in ["empty", "Clip 1", "Text, ", "Music"] { run(variant: variant, target: target) }
        run(variant: variant, target: "Text, ", preselect: true)
    }

    func testVariant0Current() { all(0) }
    func testVariant1DragOnlyWhenSelected() { all(1) }
    func testVariant2NoTap() { all(2) }
    func testVariant3NoTapNoDrag() { all(3) }
}
