import XCTest

/// Tabs, the way to the library and back, and what is there again after a restart.
final class TapsTabs: TapCase {
    // MARK: Helpers

    /// Makes one more notebook, starting with an open one, and ends in it.
    private func addNotebook(_ name: String) {
        tap("Open another notebook")
        tap("New")
        tap("Notebook")
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the sheet asks for a name")
        field.tap()
        field.typeText(name)
        tap("Create")
        expect("\(name) opens as a tab", within: 15) { $0.tabs.contains(name) }
    }

    private func waitUntil(_ what: String, within seconds: Double = 5, line: UInt = #line,
                           _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < end
        XCTFail(what, line: line)
    }

    private func expectActive(_ name: String, line: UInt = #line) {
        let tab = app.buttons[name].firstMatch
        waitUntil("\u{201C}\(name)\u{201D} is the chosen tab", line: line) { tab.exists && tab.isSelected }
    }

    private func expectLibrary(line: UInt = #line) {
        waitUntil("the library is on screen", line: line) {
            app.buttons["New"].firstMatch.exists && !probe.exists
        }
    }

    /// The cover of a notebook in the library.
    private func cover(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(name), notebook")).firstMatch
    }

    /// Opens the rename question from the chosen tab and types `name` in place of the old one.
    private func startRenaming(_ old: String, to name: String) {
        tap(old)
        tap("Rename")
        let field = app.alerts.textFields.firstMatch
        guard field.waitForExistence(timeout: 5) else { return XCTFail("the question for the name does not open") }
        XCTAssertEqual(field.value as? String, old, "the old name is filled in")
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count) + name)
    }

    // MARK: Tests

    /// Every tab has its own page and undo steps, and the one looked at last is in front after a restart.
    func testSwitchingAndRestart() throws {
        startInNotebook(named: "Alpha")
        draw(from: (0.2, 0.3), to: (0.7, 0.32))
        expect("Alpha has a stroke") { $0.strokes == 1 }
        addNotebook("Beta")
        expect("Beta comes second and is blank") { $0.tabs == ["Alpha", "Beta"] && $0.strokes == 0 && !$0.canUndo }
        expectActive("Beta")
        shoot("two-tabs")
        tap("Alpha")
        expectActive("Alpha")
        expect("Alpha still has its stroke and undo step") { $0.strokes == 1 && $0.canUndo }
        tap("Undo")
        expect("undo belongs to Alpha") { $0.strokes == 0 && $0.canRedo }
        tap("Redo")
        expect("redo works too") { $0.strokes == 1 }
        restart()
        waitForEditor()
        expect("both tabs are back in order") { $0.tabs == ["Alpha", "Beta"] }
        expectActive("Alpha")
        expect("Alpha is on screen, not Beta") { $0.strokes == 1 }
        shoot("restarted")
    }

    /// Home, continue, plus, opening what is open already, and the order of the tabs after a restart.
    func testLibraryAndBack() throws {
        startInNotebook(named: "Alpha")
        addNotebook("Beta")
        tap("Alpha")
        expectActive("Alpha")
        tap("Library")
        expectLibrary()
        shoot("library-with-continue")
        tap("Continue with Alpha")
        waitForEditor()
        expectActive("Alpha")
        tap("Open another notebook")
        expectLibrary()
        cover("Beta").tap()
        waitForEditor()
        expectActive("Beta")
        expect("an open notebook gets no second tab") { $0.tabs == ["Alpha", "Beta"] }
        tap("Alpha")
        expectActive("Alpha")
        tap("Library")
        expectLibrary()
        restart()
        XCTAssertTrue(app.buttons["Continue with Alpha"].waitForExistence(timeout: 20),
                      "the library is on screen again, with the way back to Alpha")
        XCTAssertFalse(probe.exists, "the editor stays behind the library")
        tap("Continue with Alpha")
        waitForEditor()
        expect("the tabs keep their order") { $0.tabs == ["Alpha", "Beta"] }
    }

    /// The way back answers soon after leaving.
    func testGoingBackAtOnce() throws {
        startInNotebook(named: "Alpha")
        for _ in 0..<3 {
            tap("Library")
            let back = app.buttons["Continue with Alpha"].firstMatch
            XCTAssertTrue(back.waitForExistence(timeout: 5))
            back.tap()
            waitForEditor()
        }
    }

    /// The second tap must not land on something in the library that has just appeared.
    func testTappingPlusTwice() throws {
        startInNotebook(named: "Alpha")
        app.buttons["Open another notebook"].firstMatch.doubleTap()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        expectLibrary()
        shoot("plus-twice")
    }

    /// Closing beside, closing the chosen one, and putting an open notebook in the trash.
    func testClosing() throws {
        startInNotebook(named: "Alpha")
        addNotebook("Beta")
        addNotebook("Gamma")
        expect("three tabs are open") { $0.tabs == ["Alpha", "Beta", "Gamma"] }
        tap("Close Alpha")
        expect("only Alpha closes") { $0.tabs == ["Beta", "Gamma"] }
        expectActive("Gamma")
        tap("Beta")
        expectActive("Beta")
        tap("Beta")
        tap("Close tab")
        expect("the menu closes Beta") { $0.tabs == ["Gamma"] }
        expectActive("Gamma")
        tap("Library")
        expectLibrary()
        XCTAssertTrue(cover("Alpha").exists && cover("Beta").exists, "closed notebooks stay in the library")
        tap("Menu for Gamma")
        tap("Move to trash")
        waitUntil("the trash closes the tab, so there is nothing to continue with") {
            !app.buttons["Continue with Gamma"].exists
        }
        expectLibrary()
    }

    /// A tab that slides away must take no second tap. The last tab leads to the library.
    func testClosingTwiceFastAndTheLast() throws {
        startInNotebook(named: "Alpha")
        draw(from: (0.2, 0.3), to: (0.7, 0.32))
        expect("Alpha has a stroke") { $0.strokes == 1 }
        addNotebook("Beta")
        app.buttons["Close Beta"].firstMatch.doubleTap()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        expect("two quick taps close Beta only") { $0.tabs == ["Alpha"] }
        shoot("closed-twice")
        if probe.exists { tap("Close Alpha") }
        expectLibrary()
        XCTAssertFalse(app.buttons["Continue with Alpha"].exists, "nothing is open any more")
        cover("Alpha").tap()
        waitForEditor()
        expect("Alpha was saved when it closed") { $0.tabs == ["Alpha"] && $0.strokes == 1 }
    }

    func testClosingTheOthers() throws {
        startInNotebook(named: "Alpha")
        tap("Alpha")
        XCTAssertTrue(app.buttons["Close tab"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Close other tabs"].exists, "there are no others")
        tap("Rename")
        app.alerts.buttons["Cancel"].tap()
        addNotebook("Beta")
        addNotebook("Gamma")
        tap("Beta")
        expectActive("Beta")
        tap("Beta")
        tap("Close other tabs")
        expect("only Beta is left") { $0.tabs == ["Beta"] }
        expectActive("Beta")
    }

    // MARK: Toolbar

    func testReadingAddsNoPages() throws {
        startInNotebook(named: "Alpha")
        tap("Read only")
        waitUntil("no pages are added while reading") { !shown("Add page").isEnabled }
        tap("More")
        let duplicate = app.buttons["Duplicate page"].firstMatch
        XCTAssertTrue(duplicate.waitForExistence(timeout: 5))
        XCTAssertFalse(duplicate.isEnabled)
        tap("Go to page")
        app.alerts.buttons["Cancel"].tap()
        tap("Read only")
        waitUntil("they can be added again") { shown("Add page").isEnabled }
    }

    /// From the toolbar as a PDF, and from the More menu as pictures.
    func testSharing() throws {
        startInNotebook(named: "Alpha")
        draw(from: (0.2, 0.3), to: (0.7, 0.32))
        expect("there is something to share") { $0.strokes == 1 }
        XCTAssertFalse(app.buttons["Search"].exists, "no button without a use")
        tap("Share")
        tap("Share PDF")
        expectSystemSheet("PDF")
        leaveSharing()
        tap("More")
        XCTAssertTrue(app.buttons["Duplicate page"].waitForExistence(timeout: 5), "the menu opens")
        button("Share", lowest: true)?.hit()
        tap("Whole notebook")
        tap("Pictures")
        tap("Share pictures")
        expectSystemSheet("pictures")
        leaveSharing()
        expect("the page is as before") { $0.strokes == 1 && $0.pages == 1 }
    }

    private func expectSystemSheet(_ what: String, line: UInt = #line) {
        let parts = NSPredicate(format: "identifier == 'ActivityListView' OR label IN {'Save to Files', 'AirDrop'}")
        XCTAssertTrue(app.descendants(matching: .any).matching(parts).firstMatch.waitForExistence(timeout: 30),
                      "the system offers what to do with the \(what)", line: line)
        shoot("share-\(what)")
    }

    /// Closes the system's sheet and then ours.
    private func leaveSharing(line: UInt = #line) {
        let ours = app.navigationBars["Share"].firstMatch
        for _ in 0..<5 where ours.exists {
            let cancel = ours.buttons["Cancel"].firstMatch
            if cancel.exists, cancel.isHittable {
                cancel.tap()
            } else {
                app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5)).tap()
            }
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        XCTAssertTrue(ours.waitForNonExistence(timeout: 5), "sharing can be left", line: line)
    }

    func testRenaming() throws {
        startInNotebook(named: "Alpha")
        startRenaming("Alpha", to: "Nope")
        app.alerts.buttons["Cancel"].tap()
        expect("cancel keeps the name") { $0.tabs == ["Alpha"] }
        startRenaming("Alpha", to: "   ")
        app.alerts.buttons["Rename"].tap()
        expect("a blank name changes nothing") { $0.tabs == ["Alpha"] }
        let long = "A very long name for a notebook that goes on and on until the end"
        startRenaming("Alpha", to: long)
        shoot("rename")
        app.alerts.buttons["Rename"].tap()
        expect("the new name is taken whole") { $0.tabs == [long] }
        let close = app.buttons["Close \(long)"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5) && close.isHittable, "a long name leaves room to close")
        XCTAssertGreaterThanOrEqual(close.frame.width, 43.5)
        XCTAssertGreaterThanOrEqual(close.frame.height, 43.5)
        shoot("long-name")
        restart()
        waitForEditor()
        expect("the name was saved") { $0.tabs == [long] }
        tap("Library")
        XCTAssertTrue(cover(long).waitForExistence(timeout: 5), "the library has the new name")
    }

    /// More tabs than fit. The chosen one has to be in sight, also after the iPad is turned.
    func testManyTabs() throws {
        startInNotebook(named: "A first notebook with a name")
        for count in 2...5 {
            tap("Open another notebook")
            tap("New")
            tap("QuickNote")
            expect("tab \(count) opens", within: 15) { $0.tabs.count == count }
        }
        shoot("many-tabs")
        expectChosenTabInSight("after opening")
        XCUIDevice.shared.orientation = .landscapeLeft
        expectChosenTabInSight("lying")
        XCUIDevice.shared.orientation = .portrait
        expectChosenTabInSight("upright again")
        shoot("many-tabs-turned")
    }

    private func expectChosenTabInSight(_ when: String, line: UInt = #line) {
        let tabs = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'QuickNote'"))
        let home = app.buttons["Library"].firstMatch, plus = app.buttons["Open another notebook"].firstMatch
        waitUntil("the chosen tab and its close button are in sight \(when)", line: line) {
            guard let tab = tabs.allElementsBoundByIndex.first(where: { $0.isSelected }) else { return false }
            return tab.frame.minX >= home.frame.maxX - 1 && tab.frame.maxX + 43 <= plus.frame.minX + 1
        }
    }

    /// The pen, its colour and thickness, and the page come back. The tool in hand is the pen again.
    func testSettingsAfterRestart() throws {
        startInNotebook(named: "Alpha")
        tap("Ball pen")
        tap("dark red")
        let thick = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Thickness 3,'")).firstMatch
        XCTAssertTrue(thick.waitForExistence(timeout: 5))
        thick.tap()
        expect("the ball pen is thick") { $0.pen == "ballPen" && abs($0.width - 2) < 0.01 }
        guard let before = try? state else { return XCTFail("no page is open") }
        addNotebook("Beta")
        expect("the tools are the same in every tab") {
            $0.pen == before.pen && $0.color == before.color && $0.width == before.width
        }
        tap("Add page")
        tap("Add page: Like this page")
        expect("Beta is on its second page") { $0.pages == 2 && $0.page == 1 }
        draw(from: (0.2, 0.3), to: (0.7, 0.32))
        expect("the second page has a stroke") { $0.strokes == 1 }
        tap("Eraser")
        expect("the eraser is in hand") { $0.tool == "eraser" }
        restart()
        waitForEditor()
        expect("pen, colour and thickness are back") {
            $0.tool == "pen" && $0.pen == before.pen && $0.color == before.color && $0.width == before.width
        }
        expect("the second page of Beta is on screen") { $0.pages == 2 && $0.page == 1 && $0.strokes == 1 }
        shoot("settings-back")
    }
}
