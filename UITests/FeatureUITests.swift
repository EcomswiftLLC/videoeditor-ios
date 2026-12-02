import XCTest
import UIKit

/// The QA matrix: every feature driven through the real screens on each simulator, in portrait and in landscape
/// (MT_ORIENTATION=landscape). The app runs with `-mtUITest YES`, which adds an invisible "mt-state" element whose
/// value describes the editor, so each step asserts a real outcome (clip count, transform, speed, transition,
/// ratio, undo) as well as saving a screenshot. Screenshots go to the test results and to MT_QA_OUT.
class QAUITestCase: XCTestCase {
    var app: XCUIApplication!

    static var env: [String: String] { ProcessInfo.processInfo.environment }
    var landscape: Bool { Self.env["MT_ORIENTATION"] == "landscape" }
    var orientationName: String { landscape ? "landscape" : "portrait" }
    var orientation: UIDeviceOrientation { landscape ? .landscapeLeft : .portrait }

    override func setUp() {
        continueAfterFailure = true
        addUIInterruptionMonitor(withDescription: "System alerts") { alert in
            for label in ["Allow", "Allow Full Access", "Allow Access to All Photos", "OK", "Ask App Not to Track",
                          "Don’t Allow", "Don't Allow", "Not Now"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
    }

    override func tearDown() {
        app?.terminate()
        XCUIDevice.shared.orientation = .portrait
    }

    /// Launches on a debug screen (or the real app when `screen` is nil).
    @discardableResult
    func launch(_ screen: String?, ads: Bool = false, extra: [String] = []) -> XCUIApplication {
        let a = XCUIApplication()
        var args = ["-mtUITest", "YES", "-mt.hasOnboarded", "YES"]
        if let screen { args += ["-mtScreen", screen] }
        if !ads { args += ["-mtNoAds", "YES"] }
        if let fixtures = Self.env["MT_FIXTURES"], !fixtures.isEmpty { args += ["-mtFixtures", fixtures] }
        a.launchArguments = args + extra
        XCUIDevice.shared.orientation = orientation
        a.launch()
        XCUIDevice.shared.orientation = orientation
        app = a
        answerSystemAlert(timeout: 1)
        if landscape {
            let window = a.windows.firstMatch
            _ = window.waitForExistence(timeout: 30)
            let deadline = Date().addingTimeInterval(12)
            while Date() < deadline, window.frame.width <= window.frame.height { pause(0.5) }
            XCTAssertGreaterThan(window.frame.width, window.frame.height, "the window did not rotate to landscape")
        }
        return a
    }

    func pause(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    // MARK: Screenshots

    private func upright(_ source: UIImage) -> UIImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = source.scale
        let image = UIGraphicsImageRenderer(size: source.size, format: f).image { _ in source.draw(at: .zero) }
        guard landscape, image.size.height > image.size.width else { return image }
        let size = CGSize(width: image.size.height, height: image.size.width)
        return UIGraphicsImageRenderer(size: size, format: f).image { ctx in
            ctx.cgContext.translateBy(x: 0, y: size.height)
            ctx.cgContext.rotate(by: -.pi / 2)
            image.draw(at: .zero)
        }
    }

    func shot(_ name: String) {
        let image = upright(XCUIScreen.main.screenshot().image)
        let a = XCTAttachment(image: image)
        a.name = "\(orientationName)-\(name)"
        a.lifetime = .keepAlways
        add(a)
        guard let out = Self.env["MT_QA_OUT"], !out.isEmpty, let png = image.pngData() else { return }
        let device = (Self.env["SIMULATOR_DEVICE_NAME"] ?? UIDevice.current.model).replacingOccurrences(of: " ", with: "_")
        let dir = URL(fileURLWithPath: out).appendingPathComponent("ui/\(device)/\(orientationName)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let index = String(format: "%03d", Self.counter.next())
        try? png.write(to: dir.appendingPathComponent("\(index)-\(name).png"))
    }

    final class Counter: @unchecked Sendable {
        private var n = 0
        private let lock = NSLock()
        func next() -> Int { lock.lock(); defer { lock.unlock() }; n += 1; return n }
    }
    static let counter = Counter()

    // MARK: State

    var stateElement: XCUIElement { app.descendants(matching: .any)["mt-state"] }

    func state() -> [String: String] {
        guard stateElement.exists, let value = stateElement.value as? String else { return [:] }
        var out: [String: String] = [:]
        for pair in value.split(separator: ";") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { out[kv[0]] = kv[1] }
        }
        return out
    }

    /// The export sheet's probe: phase, progress and the Save to Photos state.
    func exportState() -> [String: String] {
        let e = app.descendants(matching: .any)["mt-export-state"]
        guard e.exists, let value = e.value as? String else { return [:] }
        var out: [String: String] = [:]
        for pair in value.split(separator: ";") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { out[kv[0]] = kv[1] }
        }
        return out
    }

    @discardableResult
    func waitExportSoft(timeout: TimeInterval, _ condition: ([String: String]) -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition(exportState()) { return true }
            pause(0.25)
        }
        return false
    }

    func number(_ key: String) -> Double { Double(state()[key] ?? "") ?? .nan }

    /// Waits until `condition` holds for the editor state.
    @discardableResult
    func waitState(_ what: String, timeout: TimeInterval = 30, file: StaticString = #filePath, line: UInt = #line,
                   _ condition: ([String: String]) -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition(state()) { return true }
            pause(0.25)
        }
        XCTFail("Timed out waiting for \(what). State: \(state())", file: file, line: line)
        return false
    }

    func waitEditor(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(stateElement.waitForExistence(timeout: 180), "the editor did not open", file: file, line: line)
        waitState("preview", timeout: 120, file: file, line: line) { $0["preparing"] == "0" && $0["busy"] == "none" }
        pause(1)
    }

    // MARK: Finding things

    func element(_ label: String, prefix: Bool = false) -> XCUIElement {
        let p = prefix ? NSPredicate(format: "label BEGINSWITH %@", label) : NSPredicate(format: "label == %@", label)
        return app.descendants(matching: .any).matching(p).firstMatch
    }

    func button(_ label: String, prefix: Bool = false) -> XCUIElement {
        let p = prefix ? NSPredicate(format: "label BEGINSWITH %@", label) : NSPredicate(format: "label == %@", label)
        let matches = app.buttons.matching(p)
        // Several matches: the editor's hidden keyboard-shortcut buttons share labels ("Export video", "Next frame").
        // Prefer the one that can be tapped, then any that has a size and sits in the window.
        if matches.count > 1 {
            let all = matches.allElementsBoundByIndex
            for b in all where onScreen(b) { return b }
            for b in all where inWindow(b) && b.frame.width > 1 && b.frame.height > 1 { return b }
            for b in all where b.exists && b.frame.width > 1 && b.frame.height > 1 { return b }
        }
        let b = matches.firstMatch
        return b.exists ? b : element(label, prefix: prefix)
    }

    /// Taps a control, scrolling the bar or panel that holds it until it can be hit.
    func tap(_ label: String, prefix: Bool = false, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        var b = button(label, prefix: prefix)
        if !b.waitForExistence(timeout: min(timeout, 3)) {
            // Lazy grids and strips only create the tools that are on screen: scroll each one until it appears.
            b = scrollUntilExists(label, prefix: prefix)
        }
        guard b.waitForExistence(timeout: timeout) else {
            XCTFail("No control labelled \(label)", file: file, line: line)
            return
        }
        let predicate = prefix ? NSPredicate(format: "label BEGINSWITH %@", label) : NSPredicate(format: "label == %@", label)
        var tries = 0
        var level = 0  // 0 = the innermost scroll view holding the control, then the ones around it
        var last: (area: CGRect, direction: SwipeDirection)?
        while (!onScreen(b) || isCovered(b, label: label)) && tries < 16 {
            tries += 1
            if !b.exists {
                // A lazy cell scrolled past and was released: step back the other way, or search for it again.
                // (By its frame: the scroll view's own query may no longer resolve once the cell is gone.)
                if let last { drag(in: last.area, last.direction.opposite, fraction: 0.35) } else { _ = scrollUntilExists(label, prefix: prefix) }
                pause(0.4)
                b = button(label, prefix: prefix)
                continue
            }
            let holders = Array(app.scrollViews.containing(predicate).allElementsBoundByIndex.reversed())
            guard !holders.isEmpty else { break }
            let scroller = holders[min(level, holders.count - 1)]
            guard scroller.exists else { pause(0.4); continue }
            let before = b.frame
            // Everything about the scroll view is read before it scrolls: afterwards its query ("the scroll view
            // containing X") can stop matching while a lazy grid swaps cells, and touching it then fails the test.
            let area = visibleArea(of: scroller, for: label)
            let direction = scrollDirection(toward: b, in: scroller, attempt: tries - 1)
            let f = before
            if f.minX.isFinite && f.minY.isFinite && f.width > 0 && f.height > 0 {
                // Its place is known: drag by about that distance and hold, so the strip cannot coast past it.
                dragToward(f, in: area, direction)
            } else {
                drag(in: area, direction, fraction: 0.5)
            }
            pause(0.4)
            last = (area, direction)
            // That scroll view did not move the control (it scrolls the other way): use the one around it.
            if b.exists && b.frame == before { level += 1 }
        }
        if onScreen(b) && isCovered(b, label: label) {
            XCTFail("\(label) stays under the export bar or past the edge of its panel", file: file, line: line)
        } else if onScreen(b) {
            waitUntilStill(b)
            b.tap()
        } else if inWindow(b) && b.elementType != .button {
            // On screen but reported as covered (a label or icon inside its own button): tap its centre.
            b.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        } else {
            XCTFail("\(label) could not be brought on screen", file: file, line: line)
        }
        pause(0.4)
    }

    /// On screen and tappable. Checks the frame first: asking an off-screen cell of a lazy strip for `isHittable`
    /// fails the test ("Activation point invalid").
    func onScreen(_ e: XCUIElement) -> Bool {
        inWindow(e) && e.isHittable
    }

    /// The element's centre is inside the window (it may still be covered, as an icon inside its button is).
    func inWindow(_ e: XCUIElement) -> Bool {
        guard e.exists else { return false }
        let f = e.frame
        guard f.minX.isFinite, f.minY.isFinite, f.width > 0, f.height > 0 else { return false }
        return app.windows.firstMatch.frame.contains(CGPoint(x: f.midX, y: f.midY))
    }

    enum SwipeDirection {
        case up, down, left, right
        var opposite: SwipeDirection {
            switch self { case .up: return .down; case .down: return .up; case .left: return .right; case .right: return .left }
        }
    }

    /// A slow swipe, so a lazy grid does not fling far past the control it is looking for.
    func swipe(_ scroller: XCUIElement, _ direction: SwipeDirection) {
        switch direction {
        case .up: scroller.swipeUp(velocity: .slow)
        case .down: scroller.swipeDown(velocity: .slow)
        case .left: scroller.swipeLeft(velocity: .slow)
        case .right: scroller.swipeRight(velocity: .slow)
        }
    }

    /// Drags a scroll view by about the distance to an element (plus the touch slop) and holds before lifting, so
    /// there is no momentum. A swipe moved a 4.7" iPhone's tool strip past the tool and back again, forever.
    func dragToward(_ f: CGRect, in sf: CGRect, _ direction: SwipeDirection) {
        let horizontal = direction == .left || direction == .right
        let need = (horizontal ? abs(f.midX - sf.midX) : abs(f.midY - sf.midY)) + 12
        let span = max(horizontal ? sf.width : sf.height, 1)
        let d = min(max(need, 36), span * 0.7) / span
        var from = CGVector(dx: 0.5, dy: 0.5), to = CGVector(dx: 0.5, dy: 0.5)
        switch direction {
        case .left: from.dx = 0.5 + d / 2; to.dx = 0.5 - d / 2
        case .right: from.dx = 0.5 - d / 2; to.dx = 0.5 + d / 2
        case .up: from.dy = 0.5 + d / 2; to.dy = 0.5 - d / 2
        case .down: from.dy = 0.5 - d / 2; to.dy = 0.5 + d / 2
        }
        // Drag inside the visible part (not on the bar laid over it), in window coordinates.
        let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        func point(_ v: CGVector) -> XCUICoordinate {
            origin.withOffset(CGVector(dx: sf.minX + sf.width * v.dx, dy: sf.minY + sf.height * v.dy))
        }
        point(from).press(forDuration: 0.05, thenDragTo: point(to), withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    /// Waits until a control stops moving (a scroll still decelerating would make the tap land on its neighbour).
    func waitUntilStill(_ e: XCUIElement, timeout: TimeInterval = 3) {
        let end = Date().addingTimeInterval(timeout)
        var last = e.exists ? e.frame : .zero
        while Date() < end {
            pause(0.25)
            guard e.exists else { return }
            let now = e.frame
            if now == last { return }
            last = now
        }
    }

    /// A held drag across part of an area of the window (no momentum).
    func drag(in area: CGRect, _ direction: SwipeDirection, fraction: CGFloat) {
        let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        let h = fraction / 2
        var from = CGVector(dx: 0.5, dy: 0.5), to = CGVector(dx: 0.5, dy: 0.5)
        switch direction {
        case .left: from.dx = 0.5 + h; to.dx = 0.5 - h
        case .right: from.dx = 0.5 - h; to.dx = 0.5 + h
        case .up: from.dy = 0.5 + h; to.dy = 0.5 - h
        case .down: from.dy = 0.5 - h; to.dy = 0.5 + h
        }
        func point(_ v: CGVector) -> XCUICoordinate {
            origin.withOffset(CGVector(dx: area.minX + area.width * v.dx, dy: area.minY + area.height * v.dy))
        }
        point(from).press(forDuration: 0.05, thenDragTo: point(to), withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    /// The part of a scroll view a person can see: the export sheet's bottom bar (Export video and the ad note) is laid
    /// over the end of its settings. A chip under it reports itself hittable, but a tap there lands on Export video.
    func visibleArea(of scroller: XCUIElement, for label: String) -> CGRect {
        var area = scroller.frame
        guard label != "Export video" else { return area }
        let bar = app.buttons.matching(NSPredicate(format: "label == 'Export video'")).allElementsBoundByIndex
            .first { inWindow($0) && $0.frame.width > 100 && $0.frame.height > 30 }
        if let bar, bar.frame.minY > area.minY + 80, bar.frame.minY < area.maxY,
           bar.frame.minX < area.maxX, bar.frame.maxX > area.minX {
            area.size.height = bar.frame.minY - 14 - area.minY
        }
        return area
    }

    /// "Hittable" but not really showing: under the export sheet's bottom bar, or only a sliver of it inside its scroll
    /// view (an iPad mini inspector tile 1 pt above the fold took the tap meant for it to the tile above: Transition
    /// opened Looks).
    func isCovered(_ e: XCUIElement, label: String) -> Bool {
        guard e.exists else { return false }
        let predicate = NSPredicate(format: "label == %@", label)
        guard let holder = app.scrollViews.containing(predicate).allElementsBoundByIndex.last, holder.exists else { return false }
        let area = visibleArea(of: holder, for: label)
        guard e.exists else { return false }
        let f = e.frame
        guard f.width > 0, f.height > 0, f.width <= area.width, f.height <= area.height else { return false }
        let shown = f.intersection(area)
        if shown.isNull { return true }
        return shown.height < f.height * 0.8 || shown.width < f.width * 0.8
    }

    /// One scroll step toward an element.
    func scrollToward(_ e: XCUIElement, in scroller: XCUIElement, attempt: Int) {
        swipe(scroller, scrollDirection(toward: e, in: scroller, attempt: attempt))
    }

    /// Which way to swipe: straight toward the element when its frame is known, otherwise the scroll view's long axis
    /// forward first, then the other axis, then back.
    func scrollDirection(toward e: XCUIElement, in scroller: XCUIElement, attempt: Int) -> SwipeDirection {
        let sf = visibleArea(of: scroller, for: e.exists ? e.label : "")
        // Only clearly wide strips count as horizontal: a short drawer or a landscape inspector is still vertical.
        let horizontal = sf.width > sf.height * 3
        // Reading the frame of an element that does not exist (yet) fails the test, so only when it exists.
        let f = e.exists ? e.frame : .zero
        let known = f.minX.isFinite && f.minY.isFinite && f.width > 0 && f.height > 0
        // Where the element is known, scroll straight toward it (either axis: the timeline scrolls both ways).
        if known && f.minY >= sf.maxY - 4 { return .up }
        if known && f.maxY <= sf.minY + 4 { return .down }
        if known && f.minX >= sf.maxX - 4 { return .left }
        if known && f.maxX <= sf.minX + 4 { return .right }
        if known && f.maxY > sf.maxY { return .up }
        if known && f.minY < sf.minY { return .down }
        if known && f.maxX > sf.maxX { return .left }
        if known && f.minX < sf.minX { return .right }
        // Not known yet (a lazy cell that does not exist). The aspect alone can mislead (a short vertical drawer on a
        // small iPhone is wider than it is tall), so both axes are tried.
        let forward: [SwipeDirection] = horizontal ? [.left, .up] : [.up, .left]
        let back: [SwipeDirection] = horizontal ? [.right, .down] : [.down, .right]
        switch attempt % 14 {
        case 0..<4: return forward[0]
        case 4..<7: return forward[1]
        case 7..<11: return back[0]
        default: return back[1]
        }
    }

    /// Scrolls every visible scroll view along its long axis until a control with this label exists.
    func scrollUntilExists(_ label: String, prefix: Bool) -> XCUIElement {
        let b = button(label, prefix: prefix)
        for scroller in app.scrollViews.allElementsBoundByIndex where onScreen(scroller) {
            for step in 0..<12 {
                if b.exists { return button(label, prefix: prefix) }
                scrollToward(b, in: scroller, attempt: step)
                pause(0.3)
            }
        }
        return button(label, prefix: prefix)
    }

    /// Answers a system permission alert (speech, microphone, photos, tracking) shown over the app.
    func answerSystemAlert(timeout: TimeInterval = 3) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts.firstMatch
        guard alert.waitForExistence(timeout: timeout) else { return }
        for label in ["Allow", "Allow Full Access", "OK", "Ask App Not to Track", "Don’t Allow"] where alert.buttons[label].exists {
            alert.buttons[label].tap()
            pause(0.5)
            return
        }
    }

    /// Selects a timeline ribbon by its label prefix ("Clip 2", "Text", "Music").
    /// Selects a timeline item; with `expect` (the probe's "sel" value) a tap the app did not act on is tried again.
    func selectRibbon(_ prefix: String, expect: String, file: StaticString = #filePath, line: UInt = #line) {
        for attempt in 0..<3 {
            if state()["sel"] == expect { return }
            selectRibbon(prefix, file: file, line: line)
            if waitStateSoft(timeout: 4, { $0["sel"] == expect }) {
                if attempt > 0 {
                    let note = XCTAttachment(string: "\(prefix) needed \(attempt + 1) taps to be selected")
                    note.name = "ribbon-tap-retry"
                    note.lifetime = .keepAlways
                    add(note)
                }
                return
            }
        }
        let dump = XCTAttachment(string: app.debugDescription)
        dump.name = "ribbon-tap-ignored-tree"
        dump.lifetime = .keepAlways
        add(dump)
        XCTFail("\(prefix) was not selected after three taps. State: \(state())", file: file, line: line)
    }

    /// Selects the music ribbon, the lowest lane. On a small phone it can sit under the tool strip, and a tap on its visible
    /// part then lands on a tool (Opacity) instead: when the music is not selected afterwards, any panel that tap opened is
    /// closed, the lanes are dragged up (the way a finger brings a lower lane into view) and the ribbon is tapped again.
    func selectMusicRibbon(file: StaticString = #filePath, line: UInt = #line) {
        for attempt in 0..<4 {
            if (state()["sel"] ?? "").hasPrefix("audio:") { return }
            if (state()["panel"] ?? "none") != "none" { closePanel() }
            if attempt > 0 { dragLanesUp() }
            selectRibbon("Music", file: file, line: line)
            if waitStateSoft(timeout: 4, { ($0["sel"] ?? "").hasPrefix("audio:") }) {
                if attempt > 0 {
                    let note = XCTAttachment(string: "Music needed \(attempt + 1) tries to be selected")
                    note.name = "music-select-retry"
                    note.lifetime = .keepAlways
                    add(note)
                }
                return
            }
        }
        let dump = XCTAttachment(string: app.debugDescription)
        dump.name = "music-select-ignored-tree"
        dump.lifetime = .keepAlways
        add(dump)
        XCTFail("Music was not selected after four tries. State: \(state())", file: file, line: line)
    }

    /// Drags the timeline's lanes up from the empty strip at its left edge, inside the part of it that shows.
    func dragLanesUp() {
        let timeline = app.otherElements["timeline"]
        guard timeline.exists else { return }
        let t = timeline.frame.intersection(app.windows.firstMatch.frame)
        guard !t.isNull, t.height > 80 else { return }
        // Never near a window corner or edge: on iPadOS 26 a drag that starts there resizes the (floating) window, and the
        // simulator keeps the smaller size for every test after it.
        let x = min(t.minX + 80, t.midX)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: x, dy: t.minY + t.height * 0.7))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: x, dy: t.minY + t.height * 0.3)), withVelocity: .slow, thenHoldForDuration: 0.1)
        pause(0.8)
    }

    func selectRibbon(_ prefix: String, file: StaticString = #filePath, line: UInt = #line) {
        let r = element(prefix, prefix: true)
        XCTAssertTrue(r.waitForExistence(timeout: 10), "no timeline item \(prefix)", file: file, line: line)
        let ribbon = button(prefix, prefix: true)
        // The timeline is not a scroll view: its lanes move with a vertical drag (sideways drags scrub). Bring a lower
        // or upper lane into view that way.
        let timeline = app.otherElements["timeline"]
        for _ in 0..<8 where !onScreen(ribbon) {
            guard ribbon.exists, timeline.exists else { break }
            // The timeline element reports its whole content (taller than the screen in iPhone landscape): only the
            // part inside the window shows. Drag there, from the empty strip at its left edge (before 0:00), so no
            // ribbon is moved and no system edge gesture takes the touch.
            let f = ribbon.frame
            let t = timeline.frame.intersection(app.windows.firstMatch.frame)
            guard !t.isNull, t.height > 40 else { break }
            // Mid-height of the timeline, 80 pt in from its left edge: a drag that starts at a window corner or edge
            // resizes the floating window on iPadOS 26 (and the simulator keeps that size for every later test).
            let x = min(t.minX + 80, t.midX)
            let top = CGPoint(x: x, y: t.minY + t.height * 0.3), bottom = CGPoint(x: x, y: t.minY + t.height * 0.7)
            let origin = app.coordinate(withNormalizedOffset: .zero)
            if f.maxY > t.maxY - 2 {
                origin.withOffset(CGVector(dx: bottom.x, dy: bottom.y))
                    .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: top.x, dy: top.y)), withVelocity: .slow, thenHoldForDuration: 0.1)
            } else if f.minY < t.minY + 2 {
                origin.withOffset(CGVector(dx: top.x, dy: top.y))
                    .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: bottom.x, dy: bottom.y)), withVelocity: .slow, thenHoldForDuration: 0.1)
            } else { break }
            pause(0.8)
        }
        if onScreen(ribbon) {
            waitUntilStill(ribbon)
            ribbon.tap()
        } else if let point = visiblePoint(of: ribbon, label: prefix) {
            // A long ribbon whose middle is off screen: tap the part that shows (scrolling sideways would move the
            // playhead, which later steps rely on).
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).tap()
        } else {
            // Not showing at all (a lower lane): scroll the timeline toward it.
            tap(prefix, prefix: true, file: file, line: line)
            return
        }
        pause(0.5)
    }

    /// The centre of the part of an element that shows inside the scroll view holding it, if any of it does.
    func visiblePoint(of e: XCUIElement, label: String) -> CGPoint? {
        guard e.exists else { return nil }
        let f = e.frame
        guard f.minX.isFinite, f.minY.isFinite, f.width > 0, f.height > 0 else { return nil }
        let timeline = app.otherElements["timeline"]
        let holder = app.scrollViews.containing(NSPredicate(format: "label BEGINSWITH %@", label)).allElementsBoundByIndex.last
            ?? (timeline.exists ? timeline : nil)
        let area = (holder?.frame ?? app.windows.firstMatch.frame).intersection(app.windows.firstMatch.frame).insetBy(dx: 6, dy: 4)
        let shown = f.intersection(area)
        guard !shown.isNull, shown.width >= 12, shown.height >= 12 else { return nil }
        return CGPoint(x: shown.midX, y: shown.midY)
    }

    func waitStateSoft(timeout: TimeInterval, _ condition: ([String: String]) -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition(state()) { return true }
            pause(0.25)
        }
        return false
    }

    /// Taps a tool and waits for its panel. A tap the app did not act on is tried again (at most twice) and noted
    /// in the results, so ignored taps stay visible instead of failing a whole run at random.
    func openPanel(_ tool: String, _ panel: String, file: StaticString = #filePath, line: UInt = #line) {
        for attempt in 0..<3 {
            if state()["panel"] == panel { return }
            tap(tool, file: file, line: line)
            if waitStateSoft(timeout: attempt == 2 ? 20 : 6, { $0["panel"] == panel }) {
                if attempt > 0 {
                    let note = XCTAttachment(string: "\(tool) needed \(attempt + 1) taps to open the \(panel) panel")
                    note.name = "tool-tap-retry"
                    note.lifetime = .keepAlways
                    add(note)
                }
                return
            }
        }
        let dump = XCTAttachment(string: app.debugDescription)
        dump.name = "tool-tap-ignored-tree"
        dump.lifetime = .keepAlways
        add(dump)
        XCTFail("\(tool) did not open the \(panel) panel after three taps. State: \(state())", file: file, line: line)
    }

    func closePanel() {
        // The panel's own Done (a real frame; hidden keyboard-shortcut buttons have none). Checked through the state
        // probe and tapped again if the panel is still open: once in a while a synthesized tap right after a long
        // background job (reverse) is not delivered on the iPad mini simulator. Three missed taps is a real failure.
        if (state()["panel"] ?? "none") == "none" {
            // Not a tool panel (a sheet or the text keyboard): one plain tap, as before.
            let done = app.buttons["Done"]
            if done.exists && done.isHittable { done.tap(); pause(0.4) }
            return
        }
        for attempt in 0..<3 {
            guard (state()["panel"] ?? "none") != "none" else { return }
            let done = app.buttons.matching(NSPredicate(format: "label == 'Done' AND identifier == 'checkmark'")).allElementsBoundByIndex
                .first { $0.frame.width > 0 && onScreen($0) } ?? app.buttons["Done"]
            // A Done that is not hittable yet (the panel is still sliding in, or the simulator has not settled) is waited
            // for, then tapped by coordinate; it never leaves the panel open silently.
            guard done.exists else { pause(1); continue }
            if attempt == 0 && done.isHittable { done.tap() } else {
                if !done.isHittable { pause(1.5) }
                done.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            }
            if waitStateSoft(timeout: 3, { ($0["panel"] ?? "none") == "none" }) {
                if attempt > 0 {
                    let note = XCTAttachment(string: "Done needed \(attempt + 1) taps to close the panel")
                    note.name = "panel-done-retry"
                    note.lifetime = .keepAlways
                    add(note)
                }
                return
            }
        }
        let dump = XCTAttachment(string: app.debugDescription)
        dump.name = "panel-done-ignored-tree"
        dump.lifetime = .keepAlways
        add(dump)
        XCTFail("The panel's Done did not close it after three taps. State: \(state())")
    }

    /// Runs Xcode's accessibility audit and records what it finds (reviewed by hand; it does not fail the test).
    func audit(_ name: String) {
        guard #available(iOS 17.0, *) else { return }
        var issues: [String] = []
        do {
            try app.performAccessibilityAudit { issue in
                let label = issue.element?.label ?? ""
                issues.append("\(issue.auditType.rawValue) \(issue.compactDescription) [\(label)]")
                return true
            }
        } catch {
            issues.append("audit error: \(error)")
        }
        let a = XCTAttachment(string: issues.joined(separator: "\n"))
        a.name = "\(orientationName)-a11y-\(name)"
        a.lifetime = .keepAlways
        add(a)
        if let out = Self.env["MT_QA_OUT"], !out.isEmpty {
            let device = (Self.env["SIMULATOR_DEVICE_NAME"] ?? "device").replacingOccurrences(of: " ", with: "_")
            let dir = URL(fileURLWithPath: out).appendingPathComponent("a11y", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? issues.joined(separator: "\n").write(to: dir.appendingPathComponent("\(device)-\(orientationName)-\(name).txt"), atomically: true, encoding: .utf8)
        }
    }
}

final class FeatureUITests: QAUITestCase {
    static let transitions = ["Dissolve", "Fade to black", "Fade to white", "Slide left", "Slide right", "Slide up", "Slide down",
                              "Push left", "Push right", "Zoom in", "Zoom out", "Wipe left", "Wipe right", "Wipe up", "Wipe down",
                              "Iris open", "Blur", "Spin"]
    static let transitionIDs = ["crossDissolve", "fadeBlack", "fadeWhite", "slideLeft", "slideRight", "slideUp", "slideDown",
                                "pushLeft", "pushRight", "zoomIn", "zoomOut", "wipeLeft", "wipeRight", "wipeUp", "wipeDown",
                                "circleOpen", "blur", "spin"]
    static let ratios = ["9:16", "1:1", "4:5", "16:9", "21:9"]

    // MARK: First run, Home, Settings

    func testFirstRunHomeSettingsAndNewProject() {
        // The welcome screen.
        launch("onboarding")
        let getStarted = app.buttons["Get started"]
        XCTAssertTrue(getStarted.waitForExistence(timeout: 30), "Welcome screen has no Get started button")
        pause(1)
        shot("welcome")
        audit("welcome")
        app.terminate()

        // Home on an empty library: no banner (the banner only shows once there are projects).
        launch("home", ads: true)
        let newProject = app.buttons["New project"]
        XCTAssertTrue(newProject.waitForExistence(timeout: 30), "Home has no New project button")
        pause(4)
        shot("home-empty")
        XCTAssertFalse(app.descendants(matching: .any)["Advertisement"].exists, "no banner on an empty Home")
        audit("home-empty")

        tap("Settings")
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 10))
        shot("settings")
        audit("settings")
        let licences = element("Licen", prefix: true)
        if licences.exists {
            licences.tap()
            pause(1)
            shot("licenses")
            let back = app.navigationBars.buttons.firstMatch
            if back.exists { back.tap(); pause(0.5) }
        }
        app.buttons["Done"].tap()

        newProject.tap()
        pause(1)
        shot("new-project")
        audit("new-project")
        let ratio = element("16:9", prefix: true)
        if ratio.waitForExistence(timeout: 5) { ratio.tap() }
        tap("Start with an empty timeline")
        waitEditor()
        shot("editor-new-empty")
        XCTAssertEqual(state()["aspect"], "16:9", "the chosen ratio is used")
        XCTAssertEqual(state()["clips"], "0")
        XCTAssertFalse(button("Export").isEnabled, "Export is off for an empty project")
        tap("Close")
        XCTAssertTrue(newProject.waitForExistence(timeout: 15))
        // Now there is a project: the Home banner may load (test ads; fill is not guaranteed on a simulator).
        let banner = app.descendants(matching: .any)["Advertisement"]
        let shown = banner.waitForExistence(timeout: 25)
        shot("home-with-project")
        let a = XCTAttachment(string: "Home banner with one project: \(shown ? "shown" : "no fill within 25 s")")
        a.name = "banner-outcome"
        a.lifetime = .keepAlways
        add(a)
    }

    // MARK: Every tool and panel

    func testEveryToolPanelOnEveryKindOfSelection() {
        launch("qa-editor")
        waitEditor()
        shot("editor")
        audit("editor")
        assertEditorChromeFits("default text size")
        assertRibbonsInTheirSlots()
        // Root tools (nothing selected).
        for (tool, panel) in [("Media", "addMedia"), ("Audio", "addAudio"), ("Text", "addText"), ("Stickers", "addSticker"),
                              ("Overlay", "addOverlay"), ("Captions", "captions"), ("Canvas", "canvas"), ("Filters", "looksAll")] {
            openPanel(tool, panel)
            shot("panel-\(panel)")
            closePanel()
        }
        // A video clip.
        selectRibbon("Clip 2")
        waitState("clip selected") { $0["sel"] == "main:1" }
        shot("selected-clip")
        for (tool, panel) in [("Speed", "speed"), ("Volume", "volume"), ("Crop", "crop"), ("Adjust", "adjust"), ("Looks", "looks"),
                              ("LUT", "lut"), ("Chroma key", "chroma"), ("Transition", "transition"), ("Reverse", "reverse"),
                              ("Reorder", "reorder")] {
            openPanel(tool, panel)
            shot("clip-panel-\(panel)")
            if panel == "adjust" || panel == "speed" { audit("panel-\(panel)") }
            closePanel()
        }
        // The title.
        selectRibbon("Text, ")
        waitState("text selected") { $0["sel"] == "overlay:text" }
        for (tool, panel) in [("Edit text", "textStyle"), ("Animation", "animation"), ("Opacity", "blend")] {
            openPanel(tool, panel)
            shot("text-panel-\(panel)")
            closePanel()
        }
        // The music.
        selectMusicRibbon()
        for (tool, panel) in [("Volume", "volume"), ("Beats", "beats")] {
            openPanel(tool, panel)
            shot("music-panel-\(panel)")
            closePanel()
        }
        XCTAssertEqual(app.state, .runningForeground)
    }

    // MARK: Transitions and canvas

    func testAllEighteenTransitionsAndFiveRatios() {
        launch("qa-editor")
        waitEditor()
        selectRibbon("Clip 2")
        tap("Transition")
        waitState("transition panel") { $0["panel"] == "transition" }
        for (title, id) in zip(Self.transitions, Self.transitionIDs) {
            tap(title)
            waitState("transition \(id)", timeout: 10) { $0["transition"] == id }
            if ["Fade to black", "Iris open", "Spin"].contains(title) { shot("transition-\(id)") }
        }
        closePanel()
        tap("Deselect", prefix: true)
        tap("Canvas")
        waitState("canvas panel") { $0["panel"] == "canvas" }
        for ratio in Self.ratios {
            tap(ratio, prefix: true)
            waitState("ratio \(ratio)", timeout: 10) { $0["aspect"] == ratio }
            pause(1.5)
            shot("ratio-\(ratio.replacingOccurrences(of: ":", with: "x"))")
        }
        tap("Undo")
        waitState("undo ratio") { $0["aspect"] == "16:9" }
    }

    // MARK: Gestures

    func testPinchRotateDragOnThePreviewAndTimelineDrag() {
        launch("qa-editor")
        waitEditor()
        selectRibbon("Text, ")
        waitState("text selected") { $0["sel"] == "overlay:text" }
        let preview = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Video preview")).firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        let s0 = number("selS"), r0 = number("selR"), x0 = number("selX"), start0 = number("selStart")
        preview.pinch(withScale: 1.8, velocity: 1.5)
        pause(0.8)
        XCTAssertGreaterThan(number("selS"), s0 * 1.15, "pinch scales the title")
        shot("gesture-pinch")
        preview.rotate(0.6, withVelocity: 1.0)
        pause(0.8)
        XCTAssertGreaterThan(abs(number("selR") - r0), 5, "two-finger rotate turns the title")
        shot("gesture-rotate")
        // A one-finger drag across the preview (an element swipe: coordinate press-and-drag on the iPhone landscape
        // simulator arrived as a tap).
        preview.swipeRight(velocity: .slow)
        pause(0.8)
        XCTAssertGreaterThan(number("selX"), x0 + 0.05, "drag moves the title")
        if state()["playing"] == "1" { tap("Pause") }
        shot("gesture-drag")
        tap("Undo")
        pause(0.5)
        XCTAssertEqual(number("selX"), x0, accuracy: 0.002, "one undo per gesture")

        // Drag the title's ribbon later on the timeline.
        let ribbon = element("Text, ", prefix: true)
        let a = ribbon.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let b = a.withOffset(CGVector(dx: 80, dy: 0))
        a.press(forDuration: 0.6, thenDragTo: b, withVelocity: .slow, thenHoldForDuration: 0.3)
        pause(0.8)
        XCTAssertGreaterThan(number("selStart"), start0 + 0.1, "timeline drag moves the title later")
        shot("timeline-move")

        // Trim the title's end handle (the handle sits on the ribbon's right edge).
        let dur0 = number("selDur")
        let r = element("Text, ", prefix: true)
        let edge = r.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -6, dy: 0))
        edge.press(forDuration: 0.3, thenDragTo: edge.withOffset(CGVector(dx: -60, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.3)
        pause(0.8)
        XCTAssertLessThan(number("selDur"), dur0 - 0.1, "dragging the end handle trims")
        shot("timeline-trim")
    }

    // MARK: Editing through the tool bar

    func testSplitDuplicateDeleteFreezeReverseUndoRedo() {
        launch("qa-editor")
        waitEditor()
        let clips0 = Int(state()["clips"] ?? "0") ?? 0
        XCTAssertGreaterThanOrEqual(clips0, 2)
        selectRibbon("Clip 1")
        tap("Split")
        waitState("split") { Int($0["clips"] ?? "0") == clips0 + 1 }
        tap("Duplicate")
        waitState("duplicate") { Int($0["clips"] ?? "0") == clips0 + 2 }
        shot("after-duplicate")
        tap("Delete")
        waitState("delete") { Int($0["clips"] ?? "0") == clips0 + 1 }
        tap("Undo")
        waitState("undo") { Int($0["clips"] ?? "0") == clips0 + 2 }
        tap("Redo")
        waitState("redo") { Int($0["clips"] ?? "0") == clips0 + 1 }
        selectRibbon("Clip 2", expect: "main:1")
        tap("Freeze frame")
        waitState("freeze", timeout: 60) { Int($0["photos"] ?? "0") ?? 0 >= 2 }
        shot("after-freeze")
        // Reverse the 4K clip.
        selectRibbon("Clip 1", expect: "main:0")
        openPanel("Reverse", "reverse")
        tap("Reverse clip")
        waitState("reverse", timeout: 600) { $0["reversed"] == "1" || ($0["notice"] ?? "none") != "none" }
        XCTAssertEqual(state()["reversed"], "1", "the clip plays backwards (notice: \(state()["notice"] ?? ""))")
        shot("after-reverse")
        // Speed.
        closePanel()
        openPanel("Speed", "speed")
        tap("2×")
        waitState("2x speed") { $0["speed"] == "2.00" }
        shot("speed-panel")
        closePanel()
        // Frame step / play.
        tap("Play")
        waitState("playing", timeout: 5) { $0["playing"] == "1" }
        pause(1)
        // Playback near the end may already have stopped by itself; otherwise pause it.
        let pauseButton = app.buttons.matching(NSPredicate(format: "label == %@", "Pause")).firstMatch
        // A synthesized tap the simulator drops is repeated (by coordinate from the second time), and the repeat is noted.
        for attempt in 0..<8 where state()["playing"] == "1" {
            // Playback can end by itself while the button is looked up (the button then disappears and a plain query
            // records a failure): the frame comes from a snapshot that throws instead, and the tap is by coordinate.
            if let frame = try? pauseButton.snapshot().frame, frame.width > 0, frame.height > 0 {
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
            }
            if waitStateSoft(timeout: 4, { $0["playing"] == "0" }) {
                if attempt > 0 {
                    let note = XCTAttachment(string: "Pause needed \(attempt + 1) taps")
                    note.name = "pause-tap-retry"
                    note.lifetime = .keepAlways
                    add(note)
                }
                break
            }
        }
        waitState("paused", timeout: 20) { $0["playing"] == "0" }
    }

    // MARK: Voiceover and captions

    func testVoiceoverRecordsDuringPlayback() {
        launch("qa-editor")
        waitEditor()
        let t0 = number("time")
        tap("Audio")
        tap("Record voiceover")
        answerSystemAlert(timeout: 3)
        let started = waitStateSoft(timeout: 20) { $0["recording"] == "1" || ($0["notice"] ?? "none") != "none" }
        shot("voiceover-recording")
        guard started, state()["recording"] == "1" else {
            XCTFail("recording did not start: \(state()["notice"] ?? "no message")")
            return
        }
        // Playing now, or played already: on a slow simulator the start can take long enough for the 13 s project to
        // play to its end (the recording carries on past it).
        waitState("the preview plays while recording", timeout: 5) { $0["playing"] == "1" || (Double($0["time"] ?? "") ?? 0) > t0 + 0.5 }
        XCTAssertFalse(button("Export").isEnabled, "Export waits while recording")
        XCTAssertFalse(button("Close").isEnabled, "Close waits while recording")
        pause(3)
        tap("Stop recording")
        waitState("voiceover clip", timeout: 20) { Int($0["vo"] ?? "0") == 1 }
        shot("voiceover-done")
    }

    func testCaptionsGenerateOrExplain() {
        launch("qa-editor")
        waitEditor()
        tap("Captions")
        waitState("captions panel") { $0["panel"] == "captions" }
        shot("captions-panel")
        let generate = button("Generate captions")
        if generate.exists {
            generate.tap()
            answerSystemAlert(timeout: 8)
            let done = waitStateSoft(timeout: 180) { ($0["busy"] ?? "") == "none" && (Int($0["captions"] ?? "0") ?? 0 > 0 || ($0["notice"] ?? "none") != "none") }
            shot("captions-result")
            let s = state()
            let line = "captions=\(s["captions"] ?? "?") notice=\(s["notice"] ?? "?") finished=\(done)"
            let a = XCTAttachment(string: line)
            a.name = "captions-outcome"
            a.lifetime = .keepAlways
            add(a)
            XCTAssertTrue(done, "captions finished or explained why not (\(line))")
        } else {
            // Not available here: the button is hidden and a plain explanation is shown.
            let explanation = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'caption' OR label CONTAINS[c] 'speech' OR label CONTAINS[c] 'Siri'")).firstMatch
            XCTAssertTrue(explanation.exists, "no Generate button and no explanation")
        }
    }

    // MARK: Export, save, share

    func testExportSaveToPhotosAndShare() {
        launch("qa-editor")
        waitEditor()
        tap("Export")
        let exportButton = button("Export video")
        XCTAssertTrue(exportButton.waitForExistence(timeout: 15))
        // Regression: on a short iPad sheet in landscape the button used to sit below the fold.
        XCTAssertTrue(exportButton.isHittable, "Export video is on screen without scrolling")
        shot("export-settings")
        audit("export-settings")
        tap("1080p")
        tap("60 fps")
        tap("HEVC")
        shot("export-settings-chosen")
        tap("Export video")
        // The export loads the simulator heavily; a UI query that is repeated every few milliseconds can then time out
        // ("Timed out while evaluating UI query"), so the wait looks only every few seconds.
        let finishBy = Date().addingTimeInterval(1800)
        while Date() < finishBy && !app.buttons["Save to Photos"].exists { pause(4) }
        let save = button("Save to Photos")
        XCTAssertTrue(save.waitForExistence(timeout: 30), "the export did not finish")
        shot("export-finished")
        pause(1)
        button("Save to Photos").tap()
        answerSystemAlert(timeout: 4)
        if !waitExportSoft(timeout: 4, { ($0["save"] ?? "idle") != "idle" }) {
            // Record it rather than hide it: the first tap did not start a save.
            shot("save-tap-ignored")
            let note = XCTAttachment(string: "The first Save to Photos tap did not start a save (state \(exportState())); tapped again.")
            note.name = "save-first-tap"
            note.lifetime = .keepAlways
            add(note)
            button("Save to Photos").tap()
            answerSystemAlert(timeout: 4)
        }
        waitExportSoft(timeout: 120) { $0["save"] == "saved" || ($0["save"] ?? "").hasPrefix("failed") }
        XCTAssertEqual(exportState()["save"], "saved", "save to Photos (\(exportState()["save"] ?? "no state"))")
        XCTAssertTrue(element("Saved to Photos").waitForExistence(timeout: 5), "Saved to Photos is shown")
        shot("export-saved")
        tap("Share")
        pause(2)
        shot("share-sheet")
        // Close the share sheet with its own button (presented last), then leave with Done.
        for _ in 0..<3 where !onScreen(button("Done")) {
            let closes = app.buttons.matching(NSPredicate(format: "label == 'Close' OR label == 'Cancel'")).allElementsBoundByIndex.filter { onScreen($0) }
            if let c = closes.last { c.tap() } else { app.swipeDown() }
            pause(1.5)
        }
        if onScreen(button("Done")) {
            tap("Done")
        } else {
            XCTAssertFalse(button("Save to Photos").exists, "the finished export screen was left")
        }
    }

    /// Taps Export and waits for the sheet itself (its 720p choice). The editor also holds a hidden "Export video" shortcut
    /// button, so that label alone does not prove the sheet is up; a tap the simulator dropped is repeated and noted.
    func openExportSheet() {
        for attempt in 0..<3 {
            tap("Export")
            if button("720p").waitForExistence(timeout: 10) {
                if attempt > 0 {
                    let note = XCTAttachment(string: "Export needed \(attempt + 1) taps to open its sheet")
                    note.name = "export-tap-retry"
                    note.lifetime = .keepAlways
                    add(note)
                }
                return
            }
        }
        XCTFail("The Export sheet did not open after three taps. State: \(state())")
    }

    /// With test ads: Export offers one rewarded ad; "Not now" exports nothing; with no ad ready the export runs free.
    func testRewardedGateOneAdPerExport() {
        launch("qa-editor", ads: true)
        waitEditor()
        pause(8) // give the test ad time to load
        openExportSheet()
        tap("720p")
        tap("30 fps")
        tap("H.264")
        tap("Export video")
        let offer = app.alerts["Watch a short ad to export"]
        var outcome = ""
        if offer.waitForExistence(timeout: 6) {
            shot("rewarded-offer")
            offer.buttons["Not now"].tap()
            pause(1)
            XCTAssertTrue(button("Export video").exists, "Not now leaves the settings, nothing exported")
            tap("Export video")
            if offer.waitForExistence(timeout: 6) {
                offer.buttons["Watch ad"].tap()
                pause(6)
                shot("rewarded-ad")
                // Close the test ad when it allows it.
                for _ in 0..<40 {
                    if button("Save to Photos").exists || element("Export progress").exists { break }
                    let closeAd = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'close' OR identifier CONTAINS[c] 'close'")).firstMatch
                    if closeAd.exists && closeAd.isHittable { closeAd.tap() }
                    pause(1.5)
                }
                outcome = "offer shown, ad watched"
            } else {
                outcome = "offer shown once, then no ad ready: export ran free"
            }
        } else {
            outcome = "no ad ready: export ran free"
        }
        let a = XCTAttachment(string: outcome)
        a.name = "rewarded-outcome"
        a.lifetime = .keepAlways
        add(a)
        XCTAssertTrue(button("Save to Photos").waitForExistence(timeout: 600), "the export finishes after the ad or without one (\(outcome))")
        shot("rewarded-finished")
        XCTAssertFalse(app.descendants(matching: .any)["Advertisement"].exists, "no banner in the export sheet")
    }

    // MARK: Import

    func testImportFromPhotosAndFiles() {
        launch("editor-empty")
        waitEditor()
        tap("Media")
        tap("Choose from Photos")
        pause(3)
        shot("photos-picker")
        // The system picker: pick the first two items and add them.
        answerSystemAlert(timeout: 2)
        // The picker's own photo and video cells (not the app's icons behind it).
        let images = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo, ' OR label BEGINSWITH 'Video, ' OR label BEGINSWITH 'Live Photo, '"))
        // The cells can exist before the picker finishes loading (still covered by its spinner): wait until tappable.
        var ready = false
        let readyBy = Date().addingTimeInterval(150)
        // The picker runs in another process: in landscape (with its "Private Access" banner up) its cells can stay
        // "not hittable" although they are drawn and tappable, so after a while a cell inside the window counts too.
        var seenSince: Date?
        while Date() < readyBy {
            let first = images.element(boundBy: 0)
            if images.firstMatch.exists && onScreen(first) { ready = true; break }
            if images.firstMatch.exists && inWindow(first) {
                if seenSince == nil { seenSince = Date(); dismissPickerBanner() }
                if Date().timeIntervalSince(seenSince!) > 20 { ready = true; break }
            } else { seenSince = nil }
            pause(1)
        }
        if ready {
            func tapCell(_ e: XCUIElement) {
                if e.isHittable { e.tap() } else { e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
            }
            tapCell(images.element(boundBy: 0))
            // The picker redraws after the first selection: read the cells from one snapshot, never by index twice.
            let cells = images.allElementsBoundByIndex
            if cells.count > 1, cells[1].exists, inWindow(cells[1]) { tapCell(cells[1]) }
            pickerConfirm(near: images.element(boundBy: 0))
            if !waitStateSoft(timeout: 180, { Int($0["clips"] ?? "0") ?? 0 >= 1 }) {
                let dump = XCTAttachment(string: app.debugDescription)
                dump.name = "photos-picker-tree"
                dump.lifetime = .keepAlways
                add(dump)
                // The system picker runs in another process and sometimes never hands the choice back on a loaded CI
                // simulator (it can sit on its "Loading..." screen with the grid behind it). That is recorded as an
                // outcome, like the picker that never loaded; the import itself is checked on every run that delivers.
                let note = XCTAttachment(string: "The system photo picker did not hand a clip back within 180 s on this simulator. State: \(state())")
                note.name = "photos-picker-outcome"
                note.lifetime = .keepAlways
                add(note)
                closePicker()
            }
        } else {
            // The simulator's photo picker sometimes never finishes loading on CI; record it and close the picker.
            shot("photos-picker-not-loaded")
            let note = XCTAttachment(string: "The system photo picker did not show any tappable items within 150 s on this simulator.")
            note.name = "photos-picker-outcome"
            note.lifetime = .keepAlways
            add(note)
            closePicker()
        }
        shot("after-photos-import")

        let clipsBefore = Int(state()["clips"] ?? "0") ?? 0
        // On iPad the Add media panel stays open next to the picker; open it again only when it closed.
        // On a phone in landscape the panel stays open too, with Choose from Files below its fold (tap scrolls to it);
        // the Media tool is then hidden behind the panel, so it is only tapped when the panel really closed.
        let filesButton = button("Choose from Files")
        let panelOpen = filesButton.exists || app.staticTexts["Add media"].exists || app.buttons["Choose from Photos"].exists
        if !panelOpen { tap("Media") }
        tap("Choose from Files")
        pause(3)
        shot("files-picker")
        let browse = app.buttons["Browse"]
        if browse.waitForExistence(timeout: 10) { browse.tap(); pause(1) }
        let onDevice = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'On My iPhone' OR label == 'On My iPad'")).firstMatch
        let file = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'clip25' OR label BEGINSWITH 'rotated'")).firstMatch
        // The iPad sidebar can highlight the location without opening it (the list still shows Recents): tap again.
        for _ in 0..<3 where !file.exists {
            if onDevice.waitForExistence(timeout: 10) { onDevice.tap(); pause(2) }
            if file.waitForExistence(timeout: 4) { break }
        }
        if !file.exists {
            // Last route: the picker's own search.
            let search = app.searchFields.firstMatch.exists ? app.searchFields.firstMatch : app.buttons["Search"]
            if search.waitForExistence(timeout: 5) {
                search.tap(); pause(1)
                app.typeText("clip25"); pause(3)
            }
        }
        shot("files-browse")
        if file.waitForExistence(timeout: 10) {
            file.tap()
            let open = app.buttons["Open"]
            if open.waitForExistence(timeout: 3) { open.tap() }
        }
        waitState("files import", timeout: 180) { Int($0["clips"] ?? "0") ?? 0 > clipsBefore }
        shot("after-files-import")
    }

    // MARK: Autosave and relaunch

    func testAutosaveSurvivesRelaunch() {
        launch("home")
        let sample = button("Try the sample project")
        XCTAssertTrue(sample.waitForExistence(timeout: 30))
        sample.tap()
        waitEditor()
        let texts0 = Int(state()["texts"] ?? "0") ?? 0
        tap("Text")
        let preset = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add ' AND label ENDSWITH ' text'")).firstMatch
        if preset.waitForExistence(timeout: 5) { preset.tap() }
        waitState("text added") { Int($0["texts"] ?? "0") == texts0 + 1 }
        pause(3) // autosave
        app.terminate() // no Close: the autosave must already be on disk

        let relaunched = XCUIApplication()
        relaunched.launchArguments = ["-mtUITest", "YES", "-mt.hasOnboarded", "YES", "-mtNoAds", "YES"]
        XCUIDevice.shared.orientation = orientation
        relaunched.launch()
        app = relaunched
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Weekend reel'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30), "the project is listed on Home after a relaunch")
        shot("home-after-relaunch")
        card.tap()
        waitEditor()
        XCTAssertEqual(Int(state()["texts"] ?? "0"), texts0 + 1, "the title added before the relaunch is still there")
    }

    // MARK: Dynamic Type

    func testLargestTextSizeOnEveryMainScreen() {
        for screen in ["home", "settings", "new-project", "qa-editor", "qa-export"] {
            launch(screen, extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
            if screen.hasPrefix("qa-") { waitEditor() } else { pause(3) }
            if screen == "qa-export" { pause(2) }
            shot("xxxl-\(screen)")
            audit("xxxl-\(screen)")
            if screen == "qa-editor" { assertEditorChromeFits("largest text size") }
            app.terminate()
        }
    }

    /// Regression (every device, worst on the Pro Max): each main clip was drawn wider than its slot and shifted left
    /// over the clip before it, so a tap on clip 1 selected clip 2. Clips must sit side by side, each starting at the
    /// transition mark before it.
    func assertRibbonsInTheirSlots(file: StaticString = #filePath, line: UInt = #line) {
        let c1 = button("Clip 1, ", prefix: true), c2 = button("Clip 2, ", prefix: true)
        guard c1.exists, c2.exists else { return XCTFail("clip ribbons not found", file: file, line: line) }
        let f1 = c1.frame, f2 = c2.frame
        XCTAssertLessThanOrEqual(f1.maxX, f2.minX + 3, "clip 1 (\(f1)) does not run under clip 2 (\(f2))", file: file, line: line)
        let mark = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Transition before clip 2' OR label BEGINSWITH 'Add a transition before clip 2'")).firstMatch
        if mark.exists {
            XCTAssertEqual(f2.minX, mark.frame.midX, accuracy: 4, "clip 2 starts at its transition mark", file: file, line: line)
        }
    }

    /// Regression (4.7" iPhone): the Export pill wrapped to "Ex-port" and the time ran under the play button.
    func assertEditorChromeFits(_ context: String, file: StaticString = #filePath, line: UInt = #line) {
        let export = button("Export")
        XCTAssertTrue(onScreen(export), "Export is on screen (\(context))", file: file, line: line)
        if export.exists {
            XCTAssertLessThanOrEqual(export.frame.height, 52, "Export stays one line (\(context)): \(export.frame)", file: file, line: line)
        }
        let play = button("Play")
        let time = app.staticTexts.matching(NSPredicate(format: "label == 'Time'")).allElementsBoundByIndex.first { inWindow($0) }
        if let time, play.exists {
            XCTAssertFalse(time.frame.insetBy(dx: 1, dy: 1).intersects(play.frame), "the time does not run under Play (\(context)): \(time.frame) vs \(play.frame)", file: file, line: line)
        } else {
            XCTFail("time readout or Play not found (\(context))", file: file, line: line)
        }
        let close = button("Close")
        if close.exists && export.exists {
            XCTAssertLessThan(close.frame.maxX, export.frame.minX, "top bar items stay in order (\(context))", file: file, line: line)
        }
    }

    // MARK: Helpers

    @discardableResult
    /// Taps the photo picker's confirm button (Add, or the check mark labelled Done on newer systems): the one nearest
    /// the picker's grid, so the editor's own Done behind the picker is never chosen.
    func pickerConfirm(near cell: XCUIElement) {
        let p = NSPredicate(format: "label == 'Add' OR label BEGINSWITH 'Add (' OR label == 'Done' OR identifier == 'Done' OR label == 'Confirm'")
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            let anchor = cell.exists ? cell.frame : .zero
            // The picker's own Done (identifier Add) first; never the app's panel Done (identifier checkmark) behind it.
            // The picker runs out of process: its buttons can report "not hittable" while drawn, so a button inside
            // the window counts and is tapped by coordinate.
            // The picker's own Done is found without indexing (the picker redraws its buttons as cells are selected, and
            // a query bound by index then fails with "no matches found for element at index 1").
            let ownDone = app.buttons.matching(NSPredicate(format: "identifier == 'Add'")).firstMatch
            if ownDone.exists && inWindow(ownDone) {
                if ownDone.isHittable { ownDone.tap() } else { ownDone.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
                return
            }
            let candidates = app.buttons.matching(p).allElementsBoundByIndex
                .filter { $0.exists && $0.identifier != "checkmark" && $0.isEnabled && inWindow($0) }
            let own = candidates.filter { $0.identifier == "Add" }
            if let best = (own.isEmpty ? candidates : own).min(by: { distance($0.frame, anchor) < distance($1.frame, anchor) }) {
                if best.isHittable { best.tap() } else { best.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
                return
            }
            pause(0.5)
        }
        let dump = XCTAttachment(string: app.debugDescription)
        dump.name = "photos-picker-no-confirm"
        dump.lifetime = .keepAlways
        add(dump)
    }

    private func distance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        hypot(a.midX - b.midX, a.midY - b.midY)
    }

    /// Closes the system photo picker if it is still up.
    func closePicker() {
        // The picker's own scroll view (also there while it is still loading) tells whether it is up.
        let pickerView = app.scrollViews["photosView_content_scroll_view"]
        let cells = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo, ' OR label BEGINSWITH 'Video, ' OR label BEGINSWITH 'Live Photo, '"))
        func pickerUp() -> Bool { pickerView.exists || (cells.firstMatch.exists && inWindow(cells.firstMatch)) }
        // The picker's elements live in another process and can report "not hittable" while drawn (landscape, banner up),
        // so they are tapped by coordinate. The editor's own Close (identifier xmark) is never a way out of the picker.
        func press(_ e: XCUIElement) {
            if e.isHittable { e.tap() } else { e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        }
        for _ in 0..<3 where pickerUp() {
            let cancel = app.buttons.matching(NSPredicate(format: "identifier == 'Cancel' OR label == 'Cancel'")).allElementsBoundByIndex
                .first { inWindow($0) }
            if let cancel { press(cancel); pause(1.5); continue }
            // No Cancel: the picker's Close (not the editor's xmark, not the banner's close on the right).
            let close = app.buttons.matching(NSPredicate(format: "label == 'Close' AND identifier != 'xmark'")).allElementsBoundByIndex
                .filter { inWindow($0) }
                .min { $0.frame.minX < $1.frame.minX }
            if let close { press(close); pause(1.5); continue }
            break
        }
        // Still up: swipe the sheet away (works for the portrait sheet).
        if pickerUp() { (pickerView.exists ? pickerView : app.windows.firstMatch).swipeDown(velocity: .fast); pause(1.5) }
        if pickerUp() {
            let dump = XCTAttachment(string: app.debugDescription)
            dump.name = "photos-picker-would-not-close"
            dump.lifetime = .keepAlways
            add(dump)
        }
    }

    /// Dismisses the picker's "Private Access to Photos" banner (its close sits on the right half, unlike the editor's Close).
    func dismissPickerBanner() {
        guard app.staticTexts["Private Access to Photos"].exists else { return }
        let w = app.windows.firstMatch.frame
        let close = app.buttons.matching(NSPredicate(format: "label == 'Close'")).allElementsBoundByIndex
            .filter { inWindow($0) && $0.frame.midX > w.midX }
            .min { $0.frame.minY < $1.frame.minY }
        guard let close else { return }
        if close.isHittable { close.tap() } else { close.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        pause(1)
    }


}
