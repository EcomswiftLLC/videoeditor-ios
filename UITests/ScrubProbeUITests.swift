import XCTest

/// PROBE ONLY (branch scrub-probe): short sideways drags that start on timeline items.
final class ScrubProbeUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    private enum Case { case drag(String, CGFloat), tap(String), move, trim, mark(CGFloat) }

    private func run(_ variant: Int, _ c: Case) {
        let app = XCUIApplication()
        app.launchArguments = ["-mtScreen", "editor", "-mtNoAds", "YES", "-mtProbe", "\(variant)"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        let timeline = app.otherElements["timeline"]
        guard timeline.waitForExistence(timeout: 90) else { print("PROBE v=\(variant): no timeline"); return }
        RunLoop.current.run(until: Date().addingTimeInterval(6))
        let t = timeline.frame
        let time = app.staticTexts["Time"]
        func now() -> String { time.exists ? "\(time.value ?? "?")".components(separatedBy: " seconds").first! : "?" }
        func ribbon(_ prefix: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch }
        let origin = app.coordinate(withNormalizedOffset: .zero)
        func at(_ p: CGPoint) -> XCUICoordinate { origin.withOffset(CGVector(dx: p.x, dy: p.y)) }
        func grab(_ r: XCUIElement) -> CGPoint { CGPoint(x: r.frame.minX + min(40, r.frame.width / 2), y: min(r.frame.midY, t.maxY - 6)) }
        func drag(_ p: CGPoint, _ dx: CGFloat) {
            at(p).press(forDuration: 0.1, thenDragTo: at(CGPoint(x: p.x + dx, y: p.y)), withVelocity: .slow, thenHoldForDuration: 0.4)
        }
        var name = ""
        var r: XCUIElement
        var before = "", extra = ""
        switch c {
        case .drag(let prefix, let d):
            r = ribbon(prefix); name = "drag-\(prefix)-\(Int(d))"; before = now()
            drag(grab(r), -d)
        case .tap(let prefix):
            r = ribbon(prefix); name = "tap-\(prefix)"; before = now()
            at(grab(r)).tap()
        case .move:
            r = ribbon("Text, "); name = "move-selected-title"
            at(grab(r)).tap(); RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            before = now(); let x0 = r.frame.minX
            drag(CGPoint(x: r.frame.midX, y: r.frame.midY), 60)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            extra = "x \(Int(x0))->\(Int(r.frame.minX))"
        case .trim:
            r = ribbon("Clip 1"); name = "trim-selected-clip"
            at(grab(r)).tap(); RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            before = now(); let w0 = r.frame.width
            drag(CGPoint(x: r.frame.maxX - 5, y: r.frame.midY + 14), -30)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            extra = "width \(Int(w0))->\(Int(r.frame.width))"
        case .mark(let d):
            r = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'transition before clip 2'")).firstMatch
            name = "drag-mark-\(Int(d))"; before = now()
            drag(CGPoint(x: r.frame.midX, y: r.frame.midY), -d)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        let selected = app.buttons.matching(NSPredicate(format: "selected == true AND (label BEGINSWITH 'Clip' OR label BEGINSWITH 'Text, ' OR label BEGINSWITH 'Music')")).firstMatch
        print("PROBE v=\(variant) \(name) time \(before)->\(now()) selected=\(selected.exists ? String(selected.label.prefix(12)) : "none") back=\(app.buttons["Back"].exists) \(extra)")
        app.terminate()
    }

    private func all(_ v: Int) {
        let cases: [Case] = [.drag("Clip 1", 15), .drag("Clip 1", 39), .drag("Music", 15), .drag("Music", 39), .tap("Clip 1"), .tap("Music"), .move, .trim, .mark(39)]
        for c in cases { run(v, c) }
    }

    func testVariant0Current() { all(0) }
    func testVariant4HighPriority() { all(4) }
    func testVariant5Simultaneous() { all(5) }
    func testVariant6HighWhenNothingSelected() { all(6) }
}
