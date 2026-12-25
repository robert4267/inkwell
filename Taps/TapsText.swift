import XCTest

/// Text boxes: placing, typing, the text bar, lists, undo, the keyboard, and what is left after a restart.
final class TapsText: TapCase {
    // MARK: Helpers

    /// The text being typed in.
    private var box: XCUIElement { app.textViews["Text"].firstMatch }
    private var typed: String { box.value as? String ?? "" }

    private func waitUntil(_ what: String, within seconds: Double = 5, line: UInt = #line, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < end
        XCTFail(what, line: line)
    }

    private func expectText(_ text: String, line: UInt = #line) {
        waitUntil("the text is \u{201C}\(text)\u{201D}, not \u{201C}\(box.exists ? typed : "closed")\u{201D}", line: line) {
            box.exists && typed == text
        }
    }

    private func expectOn(_ label: String, _ isOn: Bool, line: UInt = #line) {
        let button = app.buttons[label].firstMatch
        waitUntil("\u{201C}\(label)\u{201D} is \(isOn ? "on" : "off")", line: line) {
            button.exists && button.isSelected == isOn
        }
    }

    /// Taps the page with the text tool and waits for the caret and the keyboard to come to rest.
    private func place(_ x: Double = 0.2, _ y: Double = 0.3, line: UInt = #line) {
        onPage(x, y).tap()
        XCTAssertTrue(box.waitForExistence(timeout: 5), "a tap opens a text box", line: line)
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 3)
        waitUntil("the text box rests", line: line) {
            let before = box.frame
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            return box.frame == before
        }
    }

    private func finish(line: UInt = #line) {
        onPage(0.93, 0.2).tap()
        expect("a tap beside the box ends typing", line: line) { !$0.isEditingText }
    }

    private func startTyping(_ text: String = "") {
        startInNotebook()
        tap("Text")
        place()
        if !text.isEmpty { box.typeText(text) }
    }

    /// Opens a menu of the text bar and takes one of its entries.
    private func choose(_ entry: String, from menu: String, line: UInt = #line) {
        tap(menu, line: line)
        tap(entry, line: line)
    }

    private func closePopover() {
        let outside = app.otherElements["PopoverDismissRegion"].firstMatch
        if outside.exists {
            // Its middle can lie under the popover.
            outside.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.45)).tap()
        } else { onPage(0.05, 0.95).tap() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
    }

    private func pageRect() throws -> CGRect {
        let frame = try state.pageFrame
        return CGRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3])
    }

    // MARK: Placing and leaving

    func testTypeLeaveAndEditAgain() {
        startTyping("Hello")
        expect("typing goes on in one box") { $0.items == 1 && $0.isEditingText }
        finish()
        expect("the box stays") { $0.items == 1 && $0.kinds == ["text"] }
        place(0.55, 0.3)
        expectText("Hello")
        box.typeText(" again")
        expectText("Hello again")
        finish()
        expect("it is still the same box") { $0.items == 1 }

        // Emptying a box takes it away.
        place(0.55, 0.3)
        box.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 11))
        expectText("")
        finish()
        expect("an emptied box goes away") { $0.items == 0 }
        tap("Undo")
        expect("undo brings the emptied box back") { $0.items == 1 }
        place(0.55, 0.3)
        expectText("Hello again")
    }

    func testEmptyBoxLeavesNothing() {
        startTyping()
        finish()
        expect("an empty box goes away") { $0.items == 0 }
        expect("nothing happened, so there is nothing to undo") { !$0.canUndo }
        place(0.2, 0.3)
        tap("Pen")
        expect("another tool ends typing and leaves no empty box") { !$0.isEditingText && $0.items == 0 }
    }

    func testUndoOfANewBox() {
        startTyping("Hello")
        finish()
        tap("Undo")
        expect("one undo takes the new box away, not only its letters") { $0.items == 0 }
        tap("Redo")
        expect("redo brings the box back") { $0.items == 1 }
        place(0.55, 0.3)
        expectText("Hello")
        finish()

        place(0.2, 0.6)
        box.typeText("Second")
        tap("Undo")
        expect("undo while typing takes back letters and goes on typing") { $0.isEditingText && $0.items == 2 }
        waitUntil("letters are gone") { box.exists && typed != "Second" }
        tap("Redo")
        expectText("Second")
        for _ in 0..<12 where (try? state.isEditingText) == true { tap("Undo") }
        expect("when all letters are gone, undo leaves no invisible box") { !$0.isEditingText && $0.items == 1 }
        shoot("undone")
    }

    func testUndoOfALook() {
        startTyping("Hello")
        tap("Larger")
        XCTAssertTrue(app.staticTexts["18 pt"].waitForExistence(timeout: 3))
        tap("Undo")
        XCTAssertTrue(app.staticTexts["16 pt"].waitForExistence(timeout: 3), "undo takes back the size")
        expectText("Hello")
        tap("Redo")
        XCTAssertTrue(app.staticTexts["18 pt"].waitForExistence(timeout: 3), "redo brings the size back")
    }

    func testCaretGoesWhereTheTextIsTapped() {
        startTyping("mmmmmmmmmm")
        finish()
        // Just inside the left edge of the text.
        place(0.215, 0.3)
        box.typeText("X")
        waitUntil("the letter is not at the end") { typed.contains("X") && !typed.hasSuffix("X") }
    }

    func testTheOpenTextCanBeScrolled() throws {
        startTyping("one\ntwo\nthree\nfour")
        let before = box.frame.minY
        let start = box.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.2))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -120)))
        waitUntil("the page follows the finger") { box.frame.minY < before - 30 }
        expect("typing goes on") { $0.isEditingText }
    }

    // MARK: The text bar

    func testFontSizeAndAlignment() {
        startTyping("Hello")
        let small = box.frame.height
        XCTAssertTrue(app.staticTexts["16 pt"].exists, "the size shows")
        tap("Larger")
        tap("Larger")
        XCTAssertTrue(app.staticTexts["20 pt"].waitForExistence(timeout: 3), "the size goes up in steps")
        waitUntil("larger letters need a higher box") { box.frame.height > small + 1 }
        tap("Smaller")
        XCTAssertTrue(app.staticTexts["18 pt"].waitForExistence(timeout: 3), "the size goes down")
        choose("Georgia", from: "Font")
        waitUntil("the font is taken over") { app.buttons["Font"].firstMatch.value as? String == "Georgia" }
        choose("Centre", from: "Alignment")
        shoot("georgia-centred")
        choose("Right", from: "Alignment")
        expectText("Hello")
        expect("the bar does not end typing") { $0.isEditingText && $0.items == 1 }
        finish()

        restart()
        waitForEditor()
        expect("the box was saved") { $0.items == 1 }
        tap("Text")
        place(0.55, 0.3)
        expectText("Hello")
        XCTAssertTrue(app.staticTexts["18 pt"].exists, "the size was saved")
        XCTAssertEqual(app.buttons["Font"].firstMatch.value as? String, "Georgia", "the font was saved")
    }

    func testMixedStyles() {
        startTyping("plain ")
        tap("Bold")
        expectOn("Bold", true)
        tap("Larger")
        expectOn("Bold", true)
        if !app.buttons["Bold"].firstMatch.isSelected { tap("Bold") }
        tap("Underline")
        tap("Colour 2")
        box.typeText("strong")
        expectText("plain strong")
        expectOn("Bold", true)
        expectOn("Underline", true)
        expectOn("Colour 2", true)
        shoot("mixed")

        // The first word, which looks like the box.
        box.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 25, dy: box.frame.height / 2)).doubleTap()
        expectOn("Bold", false)
        tap("Italic")
        expectOn("Italic", true)
        expectText("plain strong")
        finish()

        restart()
        waitForEditor()
        tap("Text")
        place(0.55, 0.3)
        expectText("plain strong")
        // The caret is at the end.
        expectOn("Bold", true)
        expectOn("Underline", true)
        expectOn("Italic", false)
        tap("Text colour")
        tap("Colour 10")
        closePopover()
        expect("choosing a colour does not end typing") { $0.isEditingText }
    }

    func testBoxStyleAndPresets() {
        startTyping("Hello")
        let height = box.frame.height
        tap("Box style")
        XCTAssertTrue(app.staticTexts["Presets"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.steppers.count, 3, "border width, corner radius and padding")
        let padding = app.steppers.element(boundBy: 2)
        padding.buttons.element(boundBy: 1).tap()
        padding.buttons.element(boundBy: 1).tap()
        waitUntil("padding makes the box higher") { box.frame.height > height + 4 }
        let padded = box.frame.height
        tap("Background")
        tap("Colour 8")
        closePopover()
        if !app.staticTexts["Presets"].exists { tap("Box style") }
        shoot("box-style")
        tap("Save current")
        XCTAssertTrue(app.buttons["Preset"].firstMatch.waitForExistence(timeout: 3), "the saved style shows")
        padding.buttons.element(boundBy: 0).tap()
        waitUntil("less padding makes the box lower") { box.frame.height < padded - 1 }
        shoot("preset")
        tap("Preset")
        waitUntil("the saved style brings its padding back") { abs(box.frame.height - padded) < 1 }
        app.buttons["Preset"].firstMatch.press(forDuration: 1)
        tap("Delete")
        waitUntil("the saved style is gone") { !app.buttons["Preset"].exists }
        closePopover()
        expect("the box is still there") { $0.items == 1 }
    }

    func testTypingAcrossThePageKeepsTheUsualStyle() {
        startTyping("a")
        let height = box.frame.height
        finish()
        tap("Type across the page")
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        box.typeText("Across")
        choose("Centre", from: "Alignment")
        choose("Left", from: "Alignment")
        shoot("across")
        finish()
        expect("the page has both boxes") { $0.items == 2 }
        tap("Type across the page")
        expectText("Across")
        finish()
        expect("a page has one such box") { $0.items == 2 }
        place(0.2, 0.6)
        box.typeText("b")
        XCTAssertTrue(app.staticTexts["16 pt"].exists, "the size made for the lines stays with that box")
        XCTAssertEqual(box.frame.height, height, accuracy: 1.5, "new boxes look as before")
    }

    // MARK: Lists

    func testLists() {
        startTyping("one")
        choose("Bullets", from: "List")
        expectText("\u{2022} one")
        box.typeText("\ntwo")
        expectText("\u{2022} one\n\u{2022} two")
        box.typeText("\n\n")
        expectText("\u{2022} one\n\u{2022} two\n")
        choose("Numbers", from: "List")
        box.typeText("first\nsecond")
        expectText("\u{2022} one\n\u{2022} two\n1. first\n2. second")
        shoot("lists")
        choose("Numbers", from: "List")
        expectText("\u{2022} one\n\u{2022} two\n1. first\nsecond")
        finish()
        expect("the lists are in one box") { $0.items == 1 }
    }

    func testCheckboxAndLink() throws {
        startTyping("milk")
        choose("Checkboxes", from: "List")
        expectText("\u{25CB} milk")
        let zoom = try Double(pageRect().width) / state.pageWidth
        let mark = box.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: 11 * zoom, dy: box.frame.height / 2))
        mark.tap()
        expectText("\u{2713} milk")
        shoot("ticked")
        mark.tap()
        expectText("\u{25CB} milk")
        expect("ticking does not end typing") { $0.isEditingText }

        tap("Link")
        let field = app.textFields["Web address"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("nonsense")
        XCTAssertFalse(app.buttons["Set"].firstMatch.isEnabled, "a word is no address")
        field.typeText(".com")
        tap("Set")
        expectOn("Link", true)
        expect("the text is still open") { $0.isEditingText && $0.items == 1 }
        tap("Link")
        tap("Remove link")
        expectOn("Link", false)
        finish()
        // Without opening the text.
        onPage(0.2, 0.3).withOffset(CGVector(dx: 11 * zoom, dy: 0)).tap()
        expect("a tap on the box does not open the text") { !$0.isEditingText && $0.items == 1 }
        place(0.55, 0.3)
        expectText("\u{2713} milk")
    }

    // MARK: Size and place

    func testGrowingAndResizing() throws {
        startInNotebook()
        tap("Text")
        draw(from: (0.15, 0.3), to: (0.6, 0.4))
        XCTAssertTrue(box.waitForExistence(timeout: 5), "dragging makes a box")
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 3)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(box.frame.width, try pageRect().width * 0.45, accuracy: 30, "it is as wide as the drag")
        let line = box.frame.height
        box.typeText("one\ntwo\nthree")
        waitUntil("the text grows") { box.frame.height > line * 1.8 }
        box.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 10))
        waitUntil("the text shrinks again") { box.frame.height < line * 1.4 }
        finish()

        tap("Lasso")
        onPage(0.18, 0.32).tap()
        expect("the box is selected") { $0.selectedItems == 1 }
        shoot("selected")
        draw(from: (0.6, 0.4), to: (0.8, 0.5))
        tap("Edit text")
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        expectText("one")
        XCTAssertGreaterThan(box.frame.width, try pageRect().width * 0.5, "the corner makes the box wider")
    }

    func testEdgesAndKeyboard() throws {
        startInNotebook()
        tap("Text")
        place(0.95, 0.4)
        XCTAssertLessThanOrEqual(box.frame.maxX, try pageRect().maxX + 1, "a box at the right edge stays on the page")
        shoot("right-edge")
        finish()

        place(0.2, 0.96)
        box.typeText("one\ntwo\nthree\nfour")
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists {
            waitUntil("the keyboard does not cover the last line") { box.frame.maxY <= keyboard.frame.minY + 8 }
        }
        shoot("bottom-edge")
        XCTAssertLessThanOrEqual(box.frame.maxY, try pageRect().maxY + 1, "text at the bottom stays on the page")

        XCUIDevice.shared.orientation = .landscapeLeft
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        expect("turning the iPad does not end typing") { $0.isEditingText }
        expectText("one\ntwo\nthree\nfour")
        shoot("landscape")
    }

    // MARK: Undo and restart while typing

    func testRestartWhileTyping() {
        startTyping("Saved")
        restart()
        waitForEditor()
        expect("the unfinished text was saved") { $0.items == 1 }
        tap("Text")
        place(0.55, 0.3)
        expectText("Saved")
        box.typeText(" more")
        XCTAssertTrue(shown("Undo").isEnabled, "typing can be undone right after a restart")
        box.typeKey("z", modifierFlags: .command)
        waitUntil("Command Z takes letters back and stays in the text") { box.exists && typed != "Saved more" }
        expect("typing goes on") { $0.isEditingText && $0.items == 1 }
    }
}
