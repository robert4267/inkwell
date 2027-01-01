import XCTest

/// Ruler, timer, laser pointer, performance display, reference overlay and the switches of the More menu.
final class TapsRulerTimer: TapCase {
    // MARK: Ruler

    func testRulerButtonsAndAngles() throws {
        startInNotebook()
        choose("Ruler", from: "Accessories")
        let angle = app.buttons["Ruler angle"].firstMatch, unit = app.buttons["Ruler unit"].firstMatch
        XCTAssertTrue(angle.waitForExistence(timeout: 5), "the ruler shows")
        waitFor("the ruler starts level") { self.value(of: angle) == "0°" }

        setAngle("30")
        waitFor("a typed angle is used") { self.value(of: angle) == "30°" }
        shoot("ruler-30")
        setAngle("-30")
        waitFor("a negative angle turns the other way") { self.value(of: angle) == "150°" }
        setAngle("22,5")
        waitFor("a comma is understood") { self.value(of: angle) == "22.5°" }
        setAngle("70", button: "Cancel")
        waitFor("cancelling keeps the angle") { self.value(of: angle) == "22.5°" }
        setAngle("")
        waitFor("an empty angle changes nothing") { self.value(of: angle) == "22.5°" }

        let before = value(of: unit)
        unit.hit()
        waitFor("the unit changes") { self.value(of: unit) != before }
        shoot("ruler-unit")

        XCUIDevice.shared.orientation = .landscapeLeft
        waitFor("the ruler can be used after turning the iPad") { angle.exists && self.app.windows.firstMatch.frame.contains(angle.frame) }
        shoot("ruler-landscape")
        XCUIDevice.shared.orientation = .portrait
        waitFor("the ruler is still there") { angle.exists && self.app.windows.firstMatch.frame.contains(angle.frame) }
        tap("Close ruler")
        waitFor("the ruler is gone") { !angle.exists }

        choose("Ruler", from: "Accessories")
        waitFor("the unit is remembered and the ruler is level again") {
            angle.exists && self.value(of: angle) == "0°" && self.value(of: unit) != before
        }
        choose("Ruler", from: "Accessories")
        waitFor("the menu also hides the ruler") { !angle.exists }
    }

    /// Someone who types right away, without deleting the old angle first.
    func testRulerAngleReplacesTheOldOne() throws {
        startDemo("writing", ["-reset", "YES"])
        choose("Ruler", from: "Accessories")
        setAngle("45")
        setAngle("30", clearing: false)
        let angle = app.buttons["Ruler angle"].firstMatch
        waitFor("typing 30 over 45 sets 30") { self.value(of: angle) == "30°" }
    }

    func testRulerMovesAndGuidesInk() throws {
        startInNotebook()
        choose("Ruler", from: "Accessories")
        let unit = app.buttons["Ruler unit"].firstMatch
        XCTAssertTrue(unit.waitForExistence(timeout: 5))

        let start = rulerCentre
        drag(from: CGPoint(x: start.x + 200, y: start.y), to: CGPoint(x: start.x + 200, y: start.y + 120))
        waitFor("one finger moves the ruler") { abs(self.rulerCentre.y - start.y - 120) < 25 }
        expect("moving the ruler leaves no ink") { $0.strokes == 0 }

        // Starts just outside the upper edge and drifts away from it.
        let centre = rulerCentre, edge = centre.y - 44
        drag(from: CGPoint(x: centre.x - 200, y: edge - 6), to: CGPoint(x: centre.x + 150, y: edge - 110))
        expect("the line is drawn") { $0.strokes == 1 }
        shoot("ruler-line")
        tap("Close ruler")
        tap("Lasso")
        tap("Rectangle")
        drag(from: CGPoint(x: centre.x - 260, y: edge - 150), to: CGPoint(x: centre.x + 210, y: edge - 20))
        expect("no ink left the edge") { $0.selectedStrokes == 0 }
        drag(from: CGPoint(x: centre.x - 260, y: edge - 16), to: CGPoint(x: centre.x + 210, y: edge + 16))
        expect("the ink lies along the edge") { $0.selectedStrokes == 1 }
    }

    func testRulerTapAndBringBack() throws {
        startInNotebook()
        choose("Ruler", from: "Accessories")
        XCTAssertTrue(app.buttons["Ruler unit"].firstMatch.waitForExistence(timeout: 5))
        var centre = rulerCentre
        at(CGPoint(x: centre.x + 200, y: centre.y)).tap()
        expectNever("a tap on the ruler leaves no dot") { $0.strokes > 0 }

        centre = rulerCentre
        drag(from: CGPoint(x: centre.x + 200, y: centre.y + 30), to: CGPoint(x: centre.x + 200, y: 50))
        let back = app.buttons["Bring ruler here"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), "a ruler outside the view can be fetched")
        shoot("ruler-away")
        if back.exists { back.tap() }
        waitFor("the ruler is back in the middle") {
            self.app.buttons["Close ruler"].firstMatch.exists && abs(self.rulerCentre.y - centre.y) < 40
        }
    }

    // MARK: Timer

    func testTimerModesAndButtons() throws {
        startDemo("writing", ["-reset", "YES"])
        choose("Timer", from: "Accessories")
        waitFor("the timer starts at five minutes") { self.time == "05:00" }
        XCTAssertFalse(app.buttons["Reset"].firstMatch.isEnabled, "nothing to reset yet")
        XCTAssertTrue(app.buttons["1 minute"].exists, "the first length is read as \u{201C}1 minute\u{201D}")
        for minutes in [10, 25, 45] {
            tap("\(minutes) minutes")
            waitFor("\(minutes) minutes are set") { self.time == "\(minutes):00" }
            XCTAssertTrue(app.buttons["\(minutes) minutes"].firstMatch.isSelected)
        }
        tap("Start")
        sleep(1)
        tap("Pause")
        let left = seconds(time)
        XCTAssertTrue(left < 45 * 60 && left > 44 * 60, "the time ran: \(time)")
        shoot("timer-paused")
        tap("Start")
        tap("5 minutes")
        waitFor("a new length stops the time") { self.time == "05:00" && self.app.buttons["Start"].exists }

        app.segmentedControls.buttons["Stopwatch"].firstMatch.tap()
        waitFor("the stopwatch starts at zero") { self.time == "00:00.0" }
        XCTAssertFalse(app.buttons["5 minutes"].exists, "the stopwatch has no lengths")
        tap("Start")
        sleep(1)
        tap("Pause")
        XCTAssertGreaterThanOrEqual(seconds(time), 1, "the stopwatch ran: \(time)")
        shoot("stopwatch")
        tap("Reset")
        waitFor("reset goes to zero") { self.time == "00:00.0" }

        app.segmentedControls.buttons["Timer"].firstMatch.tap()
        waitFor("the length is kept") { self.time == "05:00" }
        let old = face.frame
        drag(from: CGPoint(x: old.midX, y: old.midY), to: CGPoint(x: old.midX + 250, y: old.midY + 200))
        waitFor("the timer can be moved") { self.face.frame.midX > old.midX + 150 }
        tap("Close timer")
        waitFor("the timer is gone") { !self.app.buttons["Close timer"].exists }
        choose("Timer", from: "Accessories")
        waitFor("it opens again") { self.app.buttons["Close timer"].exists && self.time == "05:00" }
    }

    func testTimerGoesOnWhileItIsClosed() throws {
        startDemo("writing", ["-reset", "YES"])
        choose("Timer", from: "Accessories")
        waitFor("the timer is at five minutes") { self.time == "05:00" }
        tap("Start")
        tap("Close timer")
        waitFor("the timer is gone") { !self.app.buttons["Close timer"].exists }
        sleep(2)
        choose("Timer", from: "Accessories")
        waitFor("it is still running") { self.app.buttons["Pause"].exists }
        XCTAssertLessThan(seconds(time), 5 * 60 - 1, "the time went on: \(time)")
        tap("Pause")
        let left = time
        tap("Close timer")
        waitFor("the timer is gone again") { !self.app.buttons["Close timer"].exists }
        choose("Timer", from: "Accessories")
        waitFor("a paused time is kept") { self.app.buttons["Start"].exists && self.time == left }
    }

    /// Takes over a minute, because the shortest length is one minute.
    func testTimerRunsInBackgroundAndEnds() throws {
        startDemo("writing", ["-reset", "YES"])
        choose("Timer", from: "Accessories")
        let minute = app.buttons.matching(NSPredicate(format: "label IN {'1 minute', '1 minutes'}")).firstMatch
        XCTAssertTrue(minute.waitForExistence(timeout: 5))
        minute.tap()
        let began = Date()
        tap("Start")
        XCUIDevice.shared.press(.home)
        sleep(8)
        app.activate()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 10), "it still runs")
        XCTAssertNotEqual(time, "01:00", "VoiceOver hears the time that is left, not the time at the start")
        tap("Pause")
        XCTAssertLessThanOrEqual(seconds(time), 52, "the time went on in the background: \(time)")
        tap("Start")
        let over = app.descendants(matching: .any)["Time is up"].firstMatch
        XCTAssertTrue(over.waitForExistence(timeout: 75), "the end is announced")
        XCTAssertGreaterThan(Date().timeIntervalSince(began), 55, "not too early")
        shoot("time-is-up")
        XCTAssertEqual(over.value as? String, "00:00")
        tap("Start")
        tap("Pause")
        XCTAssertGreaterThan(seconds(time), 40, "it starts from the full minute again: \(time)")
        tap("Reset")
        waitFor("reset goes back to one minute") { self.time == "01:00" }
    }

    // MARK: Laser

    func testLaserLeavesNothingAndRemembers() throws {
        startInNotebook()
        tap("Laser pointer")
        expect("the laser is in hand") { $0.tool == "laser" }
        XCTAssertTrue(app.buttons["Line"].firstMatch.isSelected, "a line is usual")
        draw(from: (0.2, 0.3), to: (0.8, 0.4))
        shoot("laser-line")
        for number in [2, 3] {
            tap("Colour \(number)")
            waitFor("colour \(number) is chosen") { self.app.buttons["Colour \(number)"].firstMatch.isSelected }
        }
        tap("Dot")
        waitFor("the dot is chosen") { self.app.buttons["Dot"].firstMatch.isSelected }
        draw(from: (0.2, 0.5), to: (0.8, 0.6))
        shoot("laser-dot")
        expect("the laser leaves nothing on the page") { $0.strokes == 0 && $0.items == 0 && !$0.canUndo }
        restart()
        waitForEditor()
        tap("Laser pointer")
        waitFor("dot and colour are remembered") {
            self.app.buttons["Dot"].firstMatch.isSelected && self.app.buttons["Colour 3"].firstMatch.isSelected
        }
    }

    // MARK: Four fingers

    func testFourFingerDisplays() throws {
        startInNotebook()
        let display = app.staticTexts["Frames per second"].firstMatch
        XCTAssertFalse(display.exists)
        choose("Performance display", from: "More")
        waitFor("the switch shows the measurements") { display.exists }
        for name in ["GPU time", "Texture memory", "Pencil sample rate"] {
            XCTAssertTrue(app.staticTexts[name].firstMatch.exists, name)
        }
        shoot("performance")
        choose("Performance display", from: "More")
        waitFor("the switch hides them") { !display.exists }

        middle.tap(withNumberOfTaps: 2, numberOfTouches: 4)
        waitFor("four fingers twice show the measurements") { display.exists }
        middle.tap(withNumberOfTaps: 2, numberOfTouches: 4)
        waitFor("and hide them") { !display.exists }

        middle.tap(withNumberOfTaps: 3, numberOfTouches: 4)
        let choosePicture = app.buttons["Choose reference picture"].firstMatch
        XCTAssertTrue(choosePicture.waitForExistence(timeout: 5), "four fingers three times open the overlay")
        shoot("reference")
        XCTAssertFalse(display.exists, "three taps are not also two")
        if choosePicture.exists {
            choosePicture.tap()
            // A cross since iPadOS 26.
            let cancel = app.buttons.matching(NSPredicate(format: "label IN {'Cancel', 'Close'}")).firstMatch
            if cancel.waitForExistence(timeout: 10) {
                cancel.tap()
            } else {
                // The picker of iPadOS 27 belongs to another app and hides its cross from tests.
                at(CGPoint(x: 31, y: 83)).tap()
            }
            tap("Remove reference picture")
        }
        waitFor("the overlay is gone") { !choosePicture.exists }
        expect("the gestures leave no ink") { $0.strokes == 0 }
    }

    // MARK: Switches

    func testFingerAndPageTurning() throws {
        startInNotebook()
        choose("Draw with finger", from: "More")
        draw(from: (0.2, 0.3), to: (0.6, 0.35))
        expectNever("a finger no longer draws") { $0.strokes > 0 }
        choose("Duplicate page", from: "More")
        expect("there are two pages") { $0.page == 1 && $0.pages == 2 }
        turn(from: (0.2, 0.5), to: (0.9, 0.5))
        expect("a sideways swipe turns the page") { $0.page == 0 }

        chooseTurning("Vertical")
        turn(from: (0.9, 0.5), to: (0.1, 0.5))
        expectNever("sideways no longer turns") { $0.page != 0 }
        turn(from: (0.5, 0.8), to: (0.5, 0.15))
        if (try? state.page) == 0 { turn(from: (0.5, 0.8), to: (0.5, 0.15)) }
        expect("an upward swipe turns the page") { $0.page == 1 }
        chooseTurning("Horizontal")
        choose("Draw with finger", from: "More")
        draw(from: (0.2, 0.3), to: (0.6, 0.35))
        expect("a finger draws again") { $0.strokes == 1 }
    }

    func testUndoSideAndOptionPill() throws {
        startInNotebook()
        let undo = shown("Undo"), middle = app.windows.firstMatch.frame.midX
        XCTAssertLessThan(undo.frame.midX, middle)
        choose("Undo buttons on the right", from: "More")
        waitFor("undo is on the right") { undo.frame.midX > middle }
        shoot("undo-right")

        let pen = app.buttons["Fountain pen"].firstMatch
        let home = pen.frame
        drag(from: CGPoint(x: home.midX, y: home.midY), to: CGPoint(x: home.midX, y: home.midY + 300))
        waitFor("the options can be moved") { pen.frame.midY > home.midY + 200 }
        restart()
        waitForEditor()
        waitFor("both places are remembered") { undo.frame.midX > middle && pen.frame.midY > home.midY + 200 }
        choose("Put tool options back", from: "More")
        waitFor("the options are back") { abs(pen.frame.midY - home.midY) < 5 }
        tap("More")
        XCTAssertTrue(menuItem("Performance display").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Put tool options back"].exists, "it goes once it has nothing to do")
        XCTAssertEqual(app.keyboards.count, 0, "no keyboard opens beside the menu")
        shoot("more-menu")
        menuItem("Undo buttons on the right").tap()
        waitFor("undo is on the left") { undo.frame.midX < middle }
    }

    func testCustomiseToolbar() throws {
        startDemo("writing", ["-reset", "YES"])
        choose("Customise toolbar", from: "Accessories")
        bring("Hide Elements", in: "Customise toolbar")
        bring("Hide Laser pointer", in: "Customise toolbar")
        XCTAssertTrue(app.buttons["Show Laser pointer"].waitForExistence(timeout: 5))
        shoot("customise")
        tap("Done")
        waitFor("hidden tools leave the toolbar") {
            !self.app.buttons["Laser pointer"].exists && !self.app.buttons["Elements"].exists
                && self.app.buttons["Lasso"].exists
        }
        choose("Customise toolbar", from: "Accessories")
        bring("Show Laser pointer", in: "Customise toolbar")
        bring("Reset toolbar", in: "Customise toolbar")
        tap("Done")
        waitFor("all tools are back") {
            self.app.buttons["Laser pointer"].exists && self.app.buttons["Elements"].exists
        }
    }

    // MARK: Helpers

    private var face: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label IN {'Time', 'Time is up'}")).firstMatch
    }

    private var time: String { value(of: face) }

    /// The unit button sits 12 points right of the ruler's middle.
    private var rulerCentre: CGPoint {
        let frame = app.buttons["Ruler unit"].firstMatch.frame
        return CGPoint(x: frame.midX - 12, y: frame.midY)
    }

    private func value(of element: XCUIElement) -> String {
        element.exists ? element.value as? String ?? "" : ""
    }

    /// "1:02:03" or "02:03.4" in whole seconds. -1 when it is not a time.
    private func seconds(_ text: String) -> Int {
        let parts = text.prefix { $0 != "." }.split(separator: ":").map { Int($0) }
        guard parts.count > 1 else { return -1 }
        return parts.reduce(0) { $0 * 60 + ($1 ?? 0) }
    }

    private func at(_ point: CGPoint) -> XCUICoordinate {
        app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: point.x, dy: point.y))
    }

    private func drag(from start: CGPoint, to end: CGPoint) {
        at(start).press(forDuration: 0.05, thenDragTo: at(end))
    }

    private func turn(from start: (Double, Double), to end: (Double, Double)) {
        onPage(start.0, start.1).press(forDuration: 0.02, thenDragTo: onPage(end.0, end.1),
                                       withVelocity: .fast, thenHoldForDuration: 0)
    }

    /// The timer panel has a "Timer" button of its own, so the menu is searched first.
    private func menuItem(_ label: String) -> XCUIElement {
        let inMenu = app.collectionViews.buttons[label].firstMatch
        return inMenu.waitForExistence(timeout: 3) ? inMenu : app.buttons[label].firstMatch
    }

    private func choose(_ label: String, from menu: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(menu, file: file, line: line)
        let item = menuItem(label)
        guard item.waitForExistence(timeout: 3) else {
            return XCTFail("\(menu) has no \u{201C}\(label)\u{201D}", file: file, line: line)
        }
        item.tap()
    }

    private func chooseTurning(_ direction: String) {
        tap("More")
        let turning = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Page turning'")).firstMatch
        guard turning.waitForExistence(timeout: 5) else { return XCTFail("there is no choice of page turning") }
        turning.tap()
        tap(direction)
    }

    private func setAngle(_ text: String, clearing: Bool = true, button: String = "Set") {
        tap("Ruler angle")
        let alert = app.alerts["Ruler angle"]
        let field = alert.textFields.firstMatch
        guard field.waitForExistence(timeout: 5) else { return XCTFail("no field for the angle") }
        if clearing { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6)) }
        if !text.isEmpty { field.typeText(text) }
        alert.buttons[button].tap()
        waitFor("the question closes") { !alert.exists }
    }

    private func waitFor(_ what: String, file: StaticString = #filePath, line: UInt = #line,
                         _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(6)
        repeat {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < end
        shoot("missed")
        XCTFail(what, file: file, line: line)
    }

    /// Watches for a second that something does not happen.
    private func expectNever(_ what: String, file: StaticString = #filePath, line: UInt = #line,
                             _ condition: (AppState) -> Bool) {
        let end = Date().addingTimeInterval(1)
        repeat {
            if let state = try? state, condition(state) { return XCTFail(what, file: file, line: line) }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < end
    }
}
