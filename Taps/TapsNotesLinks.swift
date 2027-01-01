import XCTest

/// Sticky notes, links, and the menu that a held finger opens on the page.
final class TapsNotesLinks: TapCase {
    // MARK: Helpers

    /// The text being typed in.
    private var box: XCUIElement { app.textViews["Text"].firstMatch }
    private var address: XCUIElement { app.textFields.firstMatch }

    private func waitUntil(_ what: String, within seconds: Double = 5, line: UInt = #line, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < end
        XCTFail(what, line: line)
    }

    private func expectGone(_ label: String, _ what: String, line: UInt = #line) {
        waitUntil(what, line: line) { !app.buttons[label].exists }
    }

    private func write(_ text: String, line: UInt = #line) {
        guard box.waitForExistence(timeout: 5) else { return XCTFail("a new note is ready for typing", line: line) }
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 3)
        box.typeText(text)
    }

    /// Drags out a note over the upper left of the page and ends typing by taking the lasso.
    private func addNote(_ text: String = "", line: UInt = #line) {
        tap("Sticky note", line: line)
        draw(from: (0.2, 0.3), to: (0.55, 0.5))
        expect("there is a note, open for typing", line: line) { $0.items == 1 && $0.isEditingText }
        if !text.isEmpty { write(text, line: line) }
        tap("Lasso", line: line)
        expect("another tool ends typing", line: line) { !$0.isEditingText && $0.kinds == ["stickyNote"] }
    }

    /// With the lasso in hand.
    private func selectNote(line: UInt = #line) {
        onPage(0.5, 0.46).tap()
        expect("a tap selects the note", line: line) { $0.selectedItems == 1 }
    }

    private func clearSelection(line: UInt = #line) {
        onPage(0.85, 0.75).tap()
        expect("a tap on empty paper ends the selection", line: line) { $0.selectedItems == 0 }
    }

    /// For the selected item.
    private func openLink(line: UInt = #line) {
        tap("More for selection", line: line)
        tap("Link", line: line)
        XCTAssertTrue(address.waitForExistence(timeout: 5), "the link editor opens", line: line)
    }

    private func setAddress(line: UInt = #line) {
        tap("Set", line: line)
        waitUntil("the link editor closes", line: line) { !address.exists }
    }

    /// The small sheet that a folded note is drawn as.
    private var marker: XCUICoordinate { onPage(0.222, 0.316) }

    // MARK: Notes

    func testColoursAndTyping() throws {
        startInNotebook()
        tap("Sticky note")
        onPage(0.4, 0.3).tap()
        expect("a tap places a note and starts typing") { $0.items == 1 && $0.isEditingText }
        write("Milk")
        for number in 1...5 {
            let color = app.buttons["Note colour \(number)"].firstMatch
            tap("Note colour \(number)")
            waitUntil("colour \(number) is chosen") { color.isSelected }
        }
        XCTAssertEqual(box.value as? String, "Milk", "choosing a colour keeps the text")
        shoot("typing")
        XCUIDevice.shared.orientation = .landscapeLeft
        waitUntil("turning the iPad keeps the text open") { box.exists && box.value as? String == "Milk" }
        shoot("landscape")
        XCUIDevice.shared.orientation = .portrait
        tap("Lasso")
        expect("the note stays") { $0.items == 1 && !$0.isEditingText }

        for _ in 0..<8 where (try? state.canUndo) == true { tap("Undo") }
        expect("undo takes the note away") { $0.items == 0 && !$0.canUndo }
        for _ in 0..<8 where (try? state.canRedo) == true { tap("Redo") }
        expect("redo brings it back") { $0.items == 1 }

        restart()
        waitForEditor()
        expect("the note was saved") { $0.kinds == ["stickyNote"] }
        tap("Sticky note")
        waitUntil("the last colour is remembered") { app.buttons["Note colour 5"].firstMatch.isSelected }
        onPage(0.4, 0.3).tap()
        XCTAssertTrue(box.waitForExistence(timeout: 5), "a tap types into the note again")
        XCTAssertEqual(box.value as? String, "Milk", "the text was saved")
    }

    func testInkStaysWithItsNote() throws {
        startInNotebook()
        addNote()
        tap("Pen")
        draw(from: (0.27, 0.4), to: (0.47, 0.41))
        expect("ink lies on the note") { $0.strokes == 1 }
        tap("Lasso")
        selectNote()
        expect("the ink is selected with its note") { $0.selectedStrokes == 1 }

        tap("Collapse note")
        expect("folding takes the ink off the page") { $0.strokes == 0 && $0.items == 1 }
        XCTAssertFalse(app.buttons["Edit text"].exists, "a folded note shows no text to edit")
        shoot("folded")
        restart()
        waitForEditor()
        expect("it was saved folded") { $0.strokes == 0 && $0.items == 1 }
        tap("Lasso")
        marker.tap()
        expect("the folded note can be selected") { $0.selectedItems == 1 }
        tap("Open note")
        expect("opening puts the ink back") { $0.strokes == 1 }
        tap("Undo")
        expect("undo folds it again") { $0.strokes == 0 }
        tap("Redo")
        expect("redo opens it again") { $0.strokes == 1 }

        selectNote()
        draw(from: (0.4, 0.45), to: (0.6, 0.65))
        clearSelection()
        onPage(0.23, 0.32).tap()
        expect("nothing is left at the old place") { $0.selectedItems == 0 }
        onPage(0.7, 0.66).tap()
        expect("note and ink have moved together") { $0.selectedItems == 1 && $0.selectedStrokes == 1 }
        shoot("moved")
        tap("Duplicate")
        expect("a copy has its own ink") { $0.items == 2 && $0.strokes == 2 }
        tap("Delete")
        expect("deleting the copy takes its ink along") { $0.items == 1 && $0.strokes == 1 }
        tap("Undo")
        expect("undo brings both back") { $0.items == 2 && $0.strokes == 2 }
    }

    /// A folded note is a small sheet. The paper it covered before is free again.
    func testFoldedNoteTakesNoRoom() throws {
        startInNotebook()
        addNote("Secret")
        selectNote()
        tap("Collapse note")
        marker.tap()
        expect("a tap on the selected sheet opens the note") { $0.selectedItems == 1 }
        waitUntil("the menu offers to fold it") { app.buttons["Collapse note"].exists }
        tap("Collapse note")
        clearSelection()
        onPage(0.5, 0.46).tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        expect("empty paper beside the sheet selects nothing") { $0.selectedItems == 0 }
        shoot("beside-folded")
        clearSelection()
        tap("Sticky note")
        marker.tap()
        XCTAssertTrue(box.waitForExistence(timeout: 5), "the note tool opens a folded note for typing")
        XCTAssertEqual(box.value as? String, "Secret")
    }

    func testOddPlaces() throws {
        startInNotebook()
        tap("Sticky note")
        // Almost straight down.
        draw(from: (0.4, 0.25), to: (0.405, 0.4))
        expect("a narrow drag places a note or nothing") { $0.items <= 1 }
        if try state.items == 1 {
            XCTAssertTrue(box.waitForExistence(timeout: 5))
            XCTAssertGreaterThan(box.frame.width, 40, "a note is wide enough to type in")
            shoot("narrow")
        }
        tap("Lasso")
        let before = try state.items
        tap("Sticky note")
        onPage(0.02, 0.3).tap()
        expect("a tap at the edge places a note") { $0.items == before + 1 }
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(Double(box.frame.minX), try state.pageFrame[0] - 1, "the note lies on the page")
        shoot("edge")
    }

    // MARK: Links

    func testWebLink() throws {
        startInNotebook()
        addNote("Site")
        selectNote()
        openLink()
        let set = app.buttons["Set"].firstMatch
        XCTAssertFalse(set.isEnabled, "nothing to set yet")
        address.tap()
        address.typeText("my page")
        XCTAssertFalse(set.isEnabled, "words are no address")
        // Leaving without Set changes nothing.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.6)).tap()
        waitUntil("a tap outside closes the link editor") { !address.exists }
        if try state.selectedItems == 0 { selectNote() }
        openLink()
        XCTAssertFalse(app.buttons["Remove link"].exists, "leaving set no link")
        address.tap()
        address.typeText("example.com")
        XCTAssertTrue(set.isEnabled, "an address without https is fine")
        shoot("link")
        setAddress()
        if try state.selectedItems == 0 { selectNote() }
        openLink()
        XCTAssertEqual(address.value as? String, "https://example.com", "the link is remembered")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.6)).tap()
        waitUntil("the link editor closes") { !address.exists }

        tap("Read only")
        onPage(0.5, 0.46).tap()
        waitUntil("the link opens the browser", within: 40) { app.state != .runningForeground }
        app.activate()
        waitForEditor()
        expect("the page is as it was") { $0.items == 1 }
    }

    func testMailLinkAndRemoving() throws {
        startInNotebook()
        addNote("Mail")
        selectNote()
        openLink()
        address.tap()
        address.typeText("me@example.com")
        setAddress()
        if try state.selectedItems == 0 { selectNote() }
        openLink()
        XCTAssertEqual(address.value as? String, "mailto:me@example.com", "a mail address becomes a mail link")
        tap("Remove link")
        waitUntil("the link editor closes") { !address.exists }
        if try state.selectedItems == 0 { selectNote() }
        openLink()
        XCTAssertFalse(app.buttons["Remove link"].exists, "the link is gone")
    }

    func testPageLink() throws {
        startInNotebook()
        tap("Add page")
        tap("Add page: Like this page")
        expect("the second page is open") { $0.pages == 2 && $0.page == 1 }
        goToPage(1)
        addNote("Go")
        selectNote()
        openLink()
        tap("Link to a page")
        tap("Page 2")
        waitUntil("the link editor closes") { !address.exists }
        if try state.selectedItems == 0 { selectNote() }
        openLink()
        XCTAssertTrue(app.buttons["Page 2"].firstMatch.waitForExistence(timeout: 3), "the link names its page")
        shoot("page-link")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.6)).tap()
        waitUntil("the link editor closes") { !address.exists }

        // A page in between moves the target.
        tap("Add page")
        tap("Add page: Like this page")
        expect("there are three pages") { $0.pages == 3 && $0.page == 1 }
        goToPage(1)
        tap("Read only")
        onPage(0.5, 0.46).tap()
        expect("the link follows its page to its new place") { $0.page == 2 }
        tap("Read only")

        tap("More")
        tap("Delete page")
        let confirm = app.alerts.buttons["Delete page"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        expect("the target is deleted") { $0.pages == 2 && $0.deleted == 1 }
        goToPage(1)
        onPage(0.5, 0.46).tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        expect("a link without its page leads nowhere") { $0.page == 0 && $0.items == 1 }
        shoot("dead-link")
    }

    private func goToPage(_ number: Int, line: UInt = #line) {
        tap("More", line: line)
        tap("Go to page", line: line)
        let field = app.alerts.textFields.firstMatch
        guard field.waitForExistence(timeout: 5) else { return XCTFail("the question for the page opens", line: line) }
        field.tap()
        field.typeText("\(number)")
        app.alerts.buttons["Go"].firstMatch.tap()
        expect("page \(number) is open", line: line) { $0.page == number - 1 }
    }

    // MARK: Held finger

    private func hold(_ x: Double, _ y: Double, line: UInt = #line) {
        onPage(x, y).press(forDuration: 1)
        XCTAssertTrue(app.buttons["Select all"].waitForExistence(timeout: 5), "a held finger opens the menu", line: line)
    }

    func testHeldLinkOpens() throws {
        startInNotebook()
        tap("Text")
        onPage(0.2, 0.3).tap()
        write("www.example.com")
        tap("Lasso")
        expect("typing has ended") { !$0.isEditingText && $0.items == 1 }
        tap("More")
        tap("Draw with finger")
        tap("Pen")
        onPage(0.25, 0.3).press(forDuration: 1)
        XCTAssertTrue(app.buttons["Open link"].waitForExistence(timeout: 5), "a typed address is a link, and the menu opens it")
        shoot("held-link")
        tap("Open link")
        waitUntil("the link opens the browser", within: 40) { app.state != .runningForeground }
    }

    func testPageMenu() throws {
        startInNotebook()
        draw(from: (0.3, 0.3), to: (0.6, 0.32))
        expect("there is ink") { $0.strokes == 1 }
        // Only a finger that does not draw can be held.
        tap("More")
        tap("Draw with finger")

        hold(0.5, 0.6)
        shoot("menu")
        onPage(0.8, 0.7).tap()
        expectGone("Select all", "a tap elsewhere closes the menu")
        hold(0.5, 0.6)
        tap("Eraser")
        expectGone("Select all", "another tool closes the menu")

        hold(0.5, 0.6)
        tap("Select all")
        expect("everything is selected with the lasso") { $0.selectedStrokes == 1 && $0.tool == "lasso" }
        expectGone("Select all", "a choice closes the menu")
        tap("Copy")
        hold(0.5, 0.6)
        XCTAssertTrue(shown("Paste").isEnabled, "there is something to paste")
        tap("Paste")
        expect("the copy is on the page and selected") { $0.strokes == 2 && $0.selectedStrokes == 1 }
        shoot("pasted")
        tap("Undo")
        expect("undo removes the copy") { $0.strokes == 1 }
        tap("Undo")
        expect("the page is empty") { $0.strokes == 0 }
        hold(0.5, 0.6)
        XCTAssertFalse(app.buttons["Select all"].firstMatch.isEnabled, "nothing to select on an empty page")

        tap("Read only")
        expectGone("Select all", "read only closes the menu")
        tap("Read only")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertFalse(app.buttons["Select all"].exists, "the menu does not come back by itself")
    }
}
