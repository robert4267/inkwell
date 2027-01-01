import XCTest

/// Selecting with the lasso, and everything that can be done with a selection.
///
/// The sample page has five strokes from x 70 to 490, one every 45 points from y 120 down. The last
/// one is highlighter. A test finger only draws straight lines, so all lassos here are rectangles.
final class TapsLasso: TapCase {
    // MARK: Tests

    func testShapesOfTheLasso() throws {
        startLasso()
        XCTAssertTrue(app.buttons["Rectangle"].firstMatch.isSelected, "Rectangle is marked as chosen")
        lassoFirstStroke()
        shoot("one-stroke")
        press(300, 640)
        expect("a tap beside the selection lets go") { $0.selectedStrokes == 0 && $0.strokes == 5 }
        // From the bottom right up, which is how some people do it.
        drag(from: (530, 330), to: (40, 95))
        expect("a rectangle drawn backwards selects all") { $0.selectedStrokes == 5 }
        press(300, 640)
        tap("Freehand")
        XCTAssertTrue(app.buttons["Freehand"].firstMatch.isSelected, "Freehand is marked as chosen")
        XCTAssertFalse(app.buttons["Rectangle"].firstMatch.isSelected, "Rectangle is no longer marked")
        drag(from: (40, 95), to: (530, 330))
        expect("a straight freehand line goes around nothing") { $0.selectedStrokes == 0 && $0.strokes == 5 }
    }

    func testFilter() throws {
        startLasso()
        openFilter()
        for title in ["Handwriting", "Highlighter", "Images", "Sticky notes"] {
            XCTAssertTrue(app.buttons[title].firstMatch.isSelected, "\(title) is on at first")
        }
        tap("Handwriting")
        XCTAssertFalse(app.buttons["Handwriting"].firstMatch.isSelected, "Handwriting is off")
        shoot("filter")
        closePopover()
        lassoEverything()
        expect("only the highlighter is selected") { $0.selectedStrokes == 1 }
        press(300, 640)
        openFilter()
        tap("Handwriting")
        tap("Highlighter")
        closePopover()
        lassoEverything()
        expect("only the handwriting is selected") { $0.selectedStrokes == 4 }
        press(300, 640)
        openFilter()
        tap("Select all types")
        XCTAssertFalse(app.buttons["Select all types"].firstMatch.isEnabled, "nothing is left to turn on")
        closePopover()
        lassoEverything()
        expect("everything is selected again") { $0.selectedStrokes == 5 }
    }

    func testTheLastTypeStaysOn() throws {
        startLasso()
        openFilter()
        // Some of the tools have the same names. They are higher up.
        for title in ["Handwriting", "Highlighter", "Images", "Text", "Shapes", "Sticky notes"] {
            // By place, because the list can change between looking and tapping.
            guard let row = try lowestRow(title) else { return XCTFail("no row for \(title)") }
            screen(CGPoint(x: row.frame.midX, y: row.frame.midY)).tap()
        }
        let last = try XCTUnwrap(lowestRow("Tape"))
        XCTAssertTrue(last.isSelected && !last.isEnabled, "one type has to stay")
        tap("Select all types")
        let after = try XCTUnwrap(lowestRow("Tape"))
        XCTAssertTrue(after.isSelected && after.isEnabled)
    }

    /// Everything about the button in one look.
    private func lowestRow(_ label: String) throws -> (any XCUIElementSnapshot)? {
        var rest: [any XCUIElementSnapshot] = [try app.snapshot()]
        var found: (any XCUIElementSnapshot)?
        while let next = rest.popLast() {
            if next.elementType == .button, next.label == label, next.frame.width > 0,
               next.frame.minY > (found?.frame.minY ?? -.infinity) { found = next }
            rest += next.children
        }
        return found
    }

    func testDuplicateDeleteCutAndPaste() throws {
        startLasso()
        lassoFirstStroke()
        tap("Duplicate")
        expect("the copy is there and selected") { $0.strokes == 6 && $0.selectedStrokes == 1 }
        tap("Duplicate")
        expect("a second copy") { $0.strokes == 7 && $0.selectedStrokes == 1 }
        tap("Delete")
        expect("the newest copy is gone") { $0.strokes == 6 && $0.selectedStrokes == 0 }
        for left in [7, 6, 5] {
            tap("Undo")
            expect("undo leads back to \(left) strokes") { $0.strokes == left }
        }
        tap("Redo")
        expect("redo brings the first copy") { $0.strokes == 6 }
        tap("Undo")
        lassoFirstStroke()
        tap("Cut")
        expect("the stroke is cut") { $0.strokes == 4 && $0.selectedStrokes == 0 }
        paste()
        expect("it is pasted and selected") { $0.strokes == 5 && $0.selectedStrokes == 1 }
        shoot("pasted")
        paste()
        expect("it can be pasted again") { $0.strokes == 6 && $0.selectedStrokes == 1 }
    }

    func testMoveResizeAndTurn() throws {
        startLasso()
        lassoFirstStroke()
        let first = selection.frame
        pull(CGPoint(x: first.midX, y: middle(first)), by: CGVector(dx: 0, dy: 300))
        waitForSelection("it moved down") { abs($0.minY - first.minY - 300) < 15 && abs($0.width - first.width) < 5 }
        shoot("moved")

        let moved = selection.frame
        pull(CGPoint(x: moved.maxX, y: moved.maxY - turnRoom), by: CGVector(dx: -moved.width / 2, dy: 0))
        waitForSelection("it is half as wide") { abs($0.width - moved.width / 2) < moved.width * 0.1 }

        let small = selection.frame
        pull(CGPoint(x: small.midX, y: small.maxY),
             to: CGPoint(x: small.midX - 160, y: middle(small)))
        waitForSelection("it stands upright") { $0.height > $0.width * 2 }
        shoot("turned")

        for _ in 0..<3 { tap("Undo") }
        expect("undo keeps all strokes") { $0.strokes == 5 && $0.selectedStrokes == 0 }
        lassoFirstStroke()
        waitForSelection("it is back where it was") {
            abs($0.minY - first.minY) < 3 && abs($0.width - first.width) < 3
        }
    }

    /// Both fingers of a pinch usually land in the same moment.
    func testPinchTheSelection() throws {
        startLasso()
        drag(from: (40, 95), to: (530, 330))
        expect("all is selected") { $0.selectedStrokes == 5 }
        let old = selection.frame
        // Fingers that spread start near the middle, so both land on it.
        selection.pinch(withScale: 1.3, velocity: 1)
        waitForSelection("two fingers make it larger") { $0.width > old.width * 1.1 }
        shoot("pinched")
        expect("nothing else happened") { $0.strokes == 5 && $0.selectedStrokes == 5 && $0.page == 0 }
    }

    func testColourAndHiddenMenu() throws {
        startLasso()
        lassoFirstStroke()
        tap("Colour")
        let red = app.buttons["Colour 10"].firstMatch
        XCTAssertTrue(red.waitForExistence(timeout: 5), "the palette opens")
        red.tap()
        XCTAssertTrue(red.isSelected, "red is marked")
        shoot("palette")
        closePopover()
        expect("the stroke stays selected") { $0.selectedStrokes == 1 && $0.canUndo }
        tap("Colour")
        XCTAssertTrue(red.waitForExistence(timeout: 5) && red.isSelected, "the ink is red now")
        closePopover()

        let frame = selection.frame
        let place = CGPoint(x: frame.midX, y: middle(frame))
        screen(place).tap()
        XCTAssertTrue(waits(for: "Cut", toShow: false), "a tap puts the menu away")
        expect("the selection stays") { $0.selectedStrokes == 1 }
        screen(place).tap()
        XCTAssertTrue(waits(for: "Cut"), "a second tap brings it back")
        XCUIDevice.shared.orientation = .landscapeLeft
        expect("turning the iPad keeps the selection") { $0.selectedStrokes == 1 && $0.pageFrame[2] > 0 }
        shoot("landscape")
    }

    func testOrderAndElements() throws {
        startLasso("items")
        press(160, 415)
        expect("a tap selects the text box") { $0.selectedItems == 1 && $0.kinds.first == "text" }
        openSelectionMore()
        tap("Bring to front")
        expect("the text is in front") { $0.kinds.last == "text" }
        openSelectionMore()
        XCTAssertFalse(app.buttons["Bring to front"].firstMatch.isEnabled, "it is in front already")
        tap("Send to back")
        expect("the text is at the back") { $0.kinds.first == "text" && $0.selectedItems == 1 }
        tap("Edit text")
        expect("the text can be typed in") { $0.isEditingText && $0.tool == "text" }
        tap("Lasso")
        expect("choosing the lasso ends typing") { !$0.isEditingText && $0.items == 3 }
        press(160, 415)
        expect("the text box is selected again") { $0.selectedItems == 1 }
        openSelectionMore()
        shoot("more")
        tap("Link")
        XCTAssertTrue(app.staticTexts["To open a link, hold a finger on it, or tap it in read-only mode."].waitForExistence(timeout: 5), "the link editor opens")
        closePopover()
        openSelectionMore()
        tap("Add to elements")
        tap("New collection")
        expect("adding changes nothing on the page") { $0.items == 3 }
        tap("Elements")
        let collection = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'My stickers'")).firstMatch
        XCTAssertTrue(collection.waitForExistence(timeout: 5), "the new collection is in the elements tool")
    }

    /// Writes on a sticky note, folds and opens it, and takes it to another place.
    func testInkStaysWithItsNote() throws {
        startLasso("items")
        tap("Pen")
        drag(from: (80, 600), to: (190, 600))
        expect("there is ink on the note") { $0.strokes == 6 }
        tap("Lasso")
        press(135, 560)
        expect("the note is selected with its ink") { $0.selectedItems == 1 && $0.selectedStrokes == 1 }
        tap("Collapse note")
        expect("the ink folds away") { $0.strokes == 5 && $0.items == 3 }
        shoot("folded")
        tap("Open note")
        expect("the ink is back") { $0.strokes == 6 }
        expect("the ink is selected with its note again") { $0.selectedStrokes == 1 }
        tap("Cut")
        expect("note and ink are cut") { $0.strokes == 5 && $0.items == 2 }
        paste()
        expect("note and ink are pasted") { $0.strokes == 6 && $0.items == 3 }
        shoot("pasted-note")
    }

    func testReadOnlyChangesNothing() throws {
        startLasso()
        lassoFirstStroke()
        tap("Copy")
        tap("Read only")
        XCTAssertTrue(waits(for: "Delete", toShow: false),
                      "no Delete button while only reading")
        expect("reading lets go of the selection") { $0.selectedStrokes == 0 }
        openPageMore()
        let button = shown("Paste")
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        if button.isEnabled { button.tap() } else { closePopover() }
        // An unwanted paste would need a moment to show.
        sleep(1)
        expect("nothing is pasted while only reading") { $0.strokes == 5 }
        shoot("read-only")
    }

    /// The menu of a held finger, which exists only while a finger does not draw.
    func testHeldFingerMenu() throws {
        startLasso()
        openPageMore()
        tap("Draw with finger")
        at(300, 600).press(forDuration: 1)
        shoot("held")
        tap("Select all")
        expect("everything is selected") { $0.selectedStrokes == 5 && $0.tool == "lasso" }
        tap("Copy")
        press(300, 640)
        expect("a tap beside it lets go") { $0.selectedStrokes == 0 }
        at(300, 600).press(forDuration: 1)
        tap("Paste")
        expect("the copies are there") { $0.strokes == 10 && $0.selectedStrokes == 5 }
        let target = at(300, 600).screenPoint
        waitForSelection("they lie around the finger") {
            abs($0.midX - target.x) < 20 && abs(self.middle($0) - target.y) < 20
        }
    }

    /// A drawing finger takes the same way as the Pencil.
    func testHoldingTheLassoStillOpensTheMenu() throws {
        startLasso()
        at(300, 600).press(forDuration: 1)
        tap("Select all")
        expect("everything is selected") { $0.selectedStrokes == 5 && $0.tool == "lasso" }
    }

    func testPasteOnAnotherPageAndInAnotherNotebook() throws {
        startInNotebook(named: "One")
        draw(from: (0.2, 0.2), to: (0.7, 0.2))
        expect("one stroke") { $0.strokes == 1 }
        tap("Lasso")
        tap("Rectangle")
        draw(from: (0.1, 0.15), to: (0.8, 0.25))
        expect("it is selected") { $0.selectedStrokes == 1 }
        tap("Copy")
        openPageMore()
        tap("Duplicate page")
        expect("the new page has nothing selected") { $0.page == 1 && $0.strokes == 1 && $0.selectedStrokes == 0 }
        paste()
        expect("pasted on page 2") { $0.page == 1 && $0.strokes == 2 && $0.selectedStrokes == 1 }
        tap("Undo")
        expect("undo takes it away") { $0.strokes == 1 && $0.page == 1 }

        tap("Library")
        tap("New")
        tap("Notebook")
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Two")
        tap("Create")
        expect("the second notebook is open", within: 15) { $0.tabs.count == 2 && $0.strokes == 0 }
        paste()
        expect("pasted in the other notebook") { $0.strokes == 1 && $0.selectedStrokes == 1 }
        shoot("other-notebook")
        restart()
        waitForEditor()
        expect("the pasted stroke was saved", within: 15) { $0.strokes == 1 && $0.pages == 1 }
    }

    // MARK: Helpers

    /// The selection's frame also covers the turning handle, this far below the outline.
    private let turnRoom: CGFloat = 32

    private var selection: XCUIElement { app.descendants(matching: .any)["Selection"].firstMatch }

    /// Opens a sample page with the lasso in hand, set to rectangles.
    private func startLasso(_ demo: String = "writing") {
        startDemo(demo, ["-reset", "YES"])
        expect("the sample is there") { $0.strokes == 5 }
        tap("Lasso")
        expect("the lasso is in hand") { $0.tool == "lasso" }
        // The options of the shapes tool, which the other sample starts with, also hold a "Rectangle".
        if demo == "writing" { tap("Rectangle") }
    }

    private func lassoFirstStroke() {
        drag(from: (40, 100), to: (530, 140))
        expect("the first stroke is selected") { $0.selectedStrokes == 1 }
    }

    private func lassoEverything() { drag(from: (40, 95), to: (530, 330)) }

    /// A place in page points.
    private func at(_ x: Double, _ y: Double) -> XCUICoordinate {
        let now = try? state
        return onPage(x / (now?.pageWidth ?? 595), y / (now?.pageHeight ?? 842))
    }

    private func press(_ x: Double, _ y: Double) { at(x, y).tap() }

    private func drag(from start: (Double, Double), to end: (Double, Double)) {
        at(start.0, start.1).press(forDuration: 0.05, thenDragTo: at(end.0, end.1))
    }

    private func screen(_ point: CGPoint) -> XCUICoordinate {
        app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: point.x, dy: point.y))
    }

    private func pull(_ point: CGPoint, by way: CGVector) {
        pull(point, to: CGPoint(x: point.x + way.dx, y: point.y + way.dy))
    }

    private func pull(_ point: CGPoint, to end: CGPoint) {
        screen(point).press(forDuration: 0.1, thenDragTo: screen(end))
    }

    /// Height of the middle of the outline.
    private func middle(_ frame: CGRect) -> CGFloat { (frame.minY + frame.maxY - turnRoom) / 2 }

    private func waitForSelection(_ what: String, line: UInt = #line, _ condition: (CGRect) -> Bool) {
        let end = Date().addingTimeInterval(5)
        repeat {
            if selection.exists, condition(selection.frame) { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < end
        XCTFail("\(what). The selection is at \(selection.exists ? "\(selection.frame)" : "no place")", line: line)
    }

    private func openFilter() {
        let button = app.buttons.matching(NSPredicate(
            format: "label CONTAINS 'All types' OR label CONTAINS ' types' OR label CONTAINS 'Nothing'")).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "the filter button")
        button.tap()
        XCTAssertTrue(app.buttons["Select all types"].firstMatch.waitForExistence(timeout: 5), "the filter opens")
    }

    /// Taps far away from it.
    private func closePopover() {
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).tap()
        _ = probe.waitForExistence(timeout: 3)
    }

    /// The toolbar and the selection menu both have a button called More.
    private func openSelectionMore() {
        XCTAssertTrue(waits(for: "Cut"), "the selection menu is there")
        tap("More for selection")
    }

    private func openPageMore() {
        XCTAssertTrue(app.buttons["More"].firstMatch.waitForExistence(timeout: 5))
        tap("More")
    }

    private func paste() {
        openPageMore()
        tap("Paste")
    }
}
