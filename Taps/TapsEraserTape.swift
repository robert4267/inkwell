import XCTest

/// Eraser, highlighter, tape, and undo through long mixed sequences.
///
/// A test finger draws only straight lines, so scribbling to erase cannot be tried here.
final class TapsEraserTape: TapCase {
    // MARK: Eraser

    func testEraserModes() throws {
        startInNotebook()
        drawLine(0.4)
        tap("Eraser")
        expect("the eraser is in hand") { $0.tool == "eraser" }
        for mode in ["Precision", "Standard"] {
            tap(mode)
            XCTAssertTrue(app.buttons[mode].firstMatch.isSelected, "\(mode) is marked as chosen")
            eraseAcross(0.4)
            expect("\(mode) cuts the line in two") { $0.strokes == 2 }
            if mode == "Standard" { shoot("cut") }
            tap("Undo")
            expect("undo joins the line again") { $0.strokes == 1 }
        }
        tap("Whole stroke")
        XCTAssertFalse(app.buttons["Standard"].firstMatch.isSelected, "only one mode is marked")
        eraseAcross(0.4)
        expect("the whole line is gone") { $0.strokes == 0 && $0.tool == "eraser" }
        tap("Undo")
        expect("the line is back") { $0.strokes == 1 }
        eraseAcross(0.7)
        expect("erasing beside the ink changes nothing") { $0.strokes == 1 && $0.canRedo }
    }

    func testEraserTakesShapes() throws {
        startInNotebook()
        tap("Shapes")
        draw(from: (0.3, 0.4), to: (0.6, 0.5))
        expect("a shape is on the page") { $0.items == 1 }
        tap("Eraser")
        tap("Standard")
        draw(from: (0.2, 0.45), to: (0.4, 0.45))
        expect("a shape cannot be cut") { $0.items == 1 }
        tap("Whole stroke")
        draw(from: (0.2, 0.45), to: (0.4, 0.45))
        expect("the whole shape is gone") { $0.items == 0 }
        tap("Undo")
        expect("undo brings it back") { $0.items == 1 }
    }

    func testEraserSizesAndRotation() throws {
        startInNotebook()
        drawLine(0.25)
        tap("Eraser")
        tap("Whole stroke")
        // 12 page points beside the line: out of reach of the small eraser, within reach of the large one.
        let beside = 0.25 + 12 / 841.89
        tap("Small eraser")
        XCTAssertTrue(app.buttons["Small eraser"].firstMatch.isSelected, "the small size is marked")
        draw(from: (0.4, beside), to: (0.6, beside))
        expect("the small eraser misses") { $0.strokes == 1 }
        tap("Large eraser")
        XCTAssertTrue(app.buttons["Large eraser"].firstMatch.isSelected, "the large size is marked")
        XCTAssertFalse(app.buttons["Small eraser"].firstMatch.isSelected, "the small size is not marked any more")
        draw(from: (0.4, beside), to: (0.6, beside))
        expect("the large eraser hits") { $0.strokes == 0 }
        tap("Undo")
        expect("the line is back") { $0.strokes == 1 }
        tap("Medium eraser")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(1)
        shoot("landscape")
        eraseAcross(0.25)
        expect("the eraser hits the same place after turning the iPad") { $0.strokes == 0 }
        XCUIDevice.shared.orientation = .portrait
    }

    func testEraserTargets() throws {
        startInNotebook()
        drawLine(0.4)
        tap("Highlighter")
        drawLine(0.5)
        tap("Tape")
        drawLine(0.6)
        expect("pen, highlighter and tape are on the page") { $0.strokes == 3 }
        shoot("three-kinds")

        tap("Eraser")
        tap("Standard")
        eraseAcross(0.6)
        expect("the ordinary eraser leaves tape alone") { $0.strokes == 3 }
        tap("Whole stroke")

        openEraserOptions()
        flip("Highlighter only", to: true)
        flip("Tape only", to: true)
        XCTAssertEqual(value(of: "Highlighter only"), "0", "tape only turns highlighter only off")
        shoot("options")
        closePopover()
        draw(from: (0.5, 0.35), to: (0.5, 0.65))
        expect("only the tape is erased") { $0.strokes == 2 }

        openEraserOptions()
        flip("Highlighter only", to: true)
        XCTAssertEqual(value(of: "Tape only"), "0", "highlighter only turns tape only off")
        closePopover()
        draw(from: (0.5, 0.35), to: (0.5, 0.65))
        expect("only the highlighter is erased") { $0.strokes == 1 }

        openEraserOptions()
        flip("Highlighter only", to: false)
        closePopover()
        eraseAcross(0.4)
        expect("without a limit the pen is erased") { $0.strokes == 0 }
    }

    func testReturnToPreviousTool() throws {
        startInNotebook()
        drawLine(0.4)
        tap("Highlighter")
        tap("Eraser")
        tap("Whole stroke")
        openEraserOptions()
        flip("Return to previous tool", to: true)
        closePopover()
        eraseAcross(0.4)
        expect("the highlighter is back in hand") { $0.strokes == 0 && $0.tool == "pen" && $0.pen == "highlighter" }
        tap("Lasso")
        tap("Eraser")
        eraseAcross(0.4)
        expect("the lasso is back in hand") { $0.tool == "lasso" }

        restart()
        waitForEditor()
        tap("Eraser")
        XCTAssertTrue(app.buttons["Whole stroke"].firstMatch.isSelected, "the mode is remembered")
        openEraserOptions()
        XCTAssertEqual(value(of: "Return to previous tool"), "1", "the switch is remembered")
    }

    func testClearPage() throws {
        startDemo("items")
        let before = try state
        XCTAssertGreaterThan(before.items, 0, "the sample has items")
        tap("Eraser")
        openEraserOptions()
        tap("Clear page")
        answerClear("Cancel")
        expect("cancelling keeps everything") { $0.strokes == before.strokes && $0.items == before.items }
        tap("Clear page")
        shoot("question")
        answerClear("Clear page")
        expect("the page is empty") { $0.strokes == 0 && $0.items == 0 }
        tap("Undo")
        expect("one undo brings all of it back") { $0.strokes == before.strokes && $0.items == before.items }
        tap("Redo")
        expect("redo clears it again") { $0.strokes == 0 && $0.items == 0 }
    }

    /// The page has five strokes, and the last one is highlighter.
    func testClearOnlyOneKind() throws {
        startDemo("writing")
        expect("the sample is there") { $0.strokes == 5 }
        tap("Eraser")
        openEraserOptions()
        tap("Clear page")
        answerClear("Only highlighter")
        expect("the writing stays") { $0.strokes == 4 }
        tap("Undo")
        expect("undo brings the highlighter back") { $0.strokes == 5 }
    }

    // MARK: Highlighter

    func testHighlighterSettings() throws {
        startInNotebook()
        tap("Highlighter")
        tap("Highlighter")
        flip("Always draw straight", to: true)
        shoot("settings")
        closePopover()
        draw(from: (0.2, 0.4), to: (0.8, 0.42))
        expect("a highlighter line is on the page") { $0.strokes == 1 && $0.pen == "highlighter" }
        shoot("straight")
        restart()
        waitForEditor()
        expect("the line was saved") { $0.strokes == 1 }
        tap("Highlighter")
        // One tap opens the settings when the highlighter is still the chosen pen, otherwise it takes two.
        if !app.switches["Always draw straight"].firstMatch.waitForExistence(timeout: 2) { tap("Highlighter") }
        XCTAssertEqual(value(of: "Always draw straight"), "1", "the switch is remembered")
    }

    // MARK: Tape

    func testTapeButtons() throws {
        startInNotebook()
        drawLine(0.3)
        tap("Tape")
        tap("Tape")
        let reveal = app.buttons["Reveal all"].firstMatch
        XCTAssertTrue(reveal.waitForExistence(timeout: 5), "the tape settings open")
        XCTAssertFalse(reveal.isEnabled, "nothing to reveal without tape")
        closePopover()
        drawLine(0.5)
        drawLine(0.6)
        expect("two tapes and a line") { $0.strokes == 3 }

        tap("Tape")
        tap("Reveal all")
        shoot("revealed")
        tap("Hide all")
        shoot("hidden")
        tap("Remove all")
        expect("only the pen line is left") { $0.strokes == 1 }
        XCTAssertFalse(reveal.isEnabled, "the buttons are off once the tape is gone")
        closePopover()

        tap("Undo")
        expect("the tapes are back") { $0.strokes == 3 }
        tap("Undo")
        expect("hiding was a step") { $0.strokes == 3 && $0.canUndo }
        tap("Undo")
        expect("revealing was a step") { $0.strokes == 3 && $0.canUndo }
        tap("Undo")
        expect("the next step is the second tape") { $0.strokes == 2 }
    }

    func testTapOnTape() throws {
        startInNotebook()
        tap("Tape")
        drawLine(0.5)
        expect("the tape is on the page") { $0.strokes == 1 }
        tap("Lasso")
        onPage(0.5, 0.5).tap()
        shoot("tapped")
        tap("Read only")
        onPage(0.5, 0.5).tap()
        shoot("tapped-again")
        // While only reading, undo is off.
        tap("Read only")
        // Both taps were steps of their own, so the tape itself goes only with the third undo.
        tap("Undo")
        expect("the second tap is undone") { $0.strokes == 1 && $0.canUndo }
        tap("Undo")
        expect("the first tap is undone") { $0.strokes == 1 && $0.canUndo }
        tap("Undo")
        expect("the tape is undone") { $0.strokes == 0 && !$0.canUndo }
    }

    /// A tap should turn the tape over, whatever was drawn on it and whichever pen is in hand.
    func testTapOnTapeInTheWay() throws {
        startInNotebook()
        tap("Tape")
        drawLine(0.5)
        tap("Ball pen")
        let onTape = 0.5 + 5 / 841.89
        draw(from: (0.3, onTape), to: (0.7, onTape))
        expect("a line is written on the tape") { $0.strokes == 2 }
        tap("Lasso")
        onPage(0.5, 0.5).tap()
        tap("Undo")
        expect("undo takes back the tap, not the line on the tape") { $0.strokes == 2 }
        tap("Tape", after: "Pen")
        onPage(0.25, 0.5).tap()
        expect("a tap with the tape in hand adds no dot") { $0.strokes == 2 }
        shoot("tape-in-hand")
    }

    // MARK: Undo and redo

    func testLongMixedUndo() throws {
        startInNotebook()
        XCTAssertFalse(shown("Undo").isEnabled, "nothing to undo at first")
        XCTAssertFalse(shown("Redo").isEnabled, "nothing to redo at first")
        drawLine(0.4)
        tap("Highlighter")
        drawLine(0.5)
        tap("Tape")
        drawLine(0.6)
        tap("Eraser")
        tap("Whole stroke")
        eraseAcross(0.4)
        expect("the pen line is erased") { $0.strokes == 2 }
        openEraserOptions()
        tap("Clear page")
        answerClear("Clear page")
        expect("the page is empty") { $0.strokes == 0 }
        for count in [2, 3, 2, 1, 0] {
            tap("Undo")
            expect("undo leads to \(count) strokes") { $0.strokes == count }
        }
        expect("everything is undone") { !$0.canUndo && $0.canRedo }
        for count in [1, 2, 3, 2, 0] {
            tap("Redo")
            expect("redo leads to \(count) strokes") { $0.strokes == count }
        }
        expect("everything is redone") { $0.canUndo && !$0.canRedo }
        tap("Undo")
        tap("Undo")
        expect("three strokes again") { $0.strokes == 3 && $0.canRedo }
        tap("Fountain pen", after: "Pen")
        drawLine(0.7)
        expect("something new ends redo") { $0.strokes == 4 && !$0.canRedo }

        middle.twoFingerTap()
        expect("two fingers undo") { $0.strokes == 3 && $0.canRedo }
        middle.tap(withNumberOfTaps: 1, numberOfTouches: 3)
        expect("three fingers redo") { $0.strokes == 4 && !$0.canRedo }
    }

    func testUndoAcrossPages() throws {
        startInNotebook()
        drawLine(0.4)
        drawLine(0.5)
        expect("two strokes on the first page") { $0.strokes == 2 }
        tap("Add page")
        tap("Add page: Like this page")
        expect("an empty second page without undo steps") { $0.page == 1 && $0.strokes == 0 && !$0.canUndo }
        drawLine(0.6)
        expect("one stroke on the second page") { $0.strokes == 1 }
        tap("Undo")
        expect("only the second page is undone") { $0.page == 1 && $0.strokes == 0 && !$0.canUndo && $0.canRedo }

        go(toPage: 1)
        expect("the first page kept its ink and steps") {
            $0.page == 0 && $0.strokes == 2 && $0.canUndo && !$0.canRedo
        }
        tap("Undo")
        expect("a step of the first page is undone") { $0.strokes == 1 }

        go(toPage: 2)
        expect("the second page still knows its redo") { $0.page == 1 && $0.strokes == 0 && $0.canRedo }
        tap("Redo")
        expect("its stroke is back") { $0.strokes == 1 }
        go(toPage: 1)
        expect("so does the first page") { $0.page == 0 && $0.strokes == 1 && $0.canRedo }
        tap("Redo")
        expect("both strokes are back") { $0.strokes == 2 }
        shoot("pages")
    }

    // MARK: Helpers

    private func drawLine(_ y: Double) { draw(from: (0.2, y), to: (0.8, y)) }

    private func eraseAcross(_ y: Double) { draw(from: (0.5, y - 0.04), to: (0.5, y + 0.04)) }

    private func tap(_ option: String, after tool: String) {
        tap(tool)
        tap(option)
    }

    private func openEraserOptions() {
        tap("Eraser options")
        XCTAssertTrue(app.switches["Highlighter only"].firstMatch.waitForExistence(timeout: 5), "the options open")
    }

    /// Beside the popovers, which all open near the top.
    private func closePopover() {
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
        sleep(1)
    }

    private func value(of label: String) -> String? {
        let toggle = app.switches[label].firstMatch
        guard toggle.waitForExistence(timeout: 5) else { return nil }
        return toggle.value as? String
    }

    /// Presses the knob, because the element is as wide as the row and its middle does nothing.
    private func flip(_ label: String, to isOn: Bool) {
        let wanted = isOn ? "1" : "0"
        guard value(of: label) != wanted else { return XCTFail("\(label) is already \(wanted)") }
        app.switches[label].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: 0.5)).tap()
        let end = Date().addingTimeInterval(3)
        while value(of: label) != wanted, Date() < end {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertEqual(value(of: label), wanted, "\(label) changes")
    }

    private func answerClear(_ answer: String) {
        let button = app.alerts.buttons[answer].firstMatch
        guard button.waitForExistence(timeout: 5) else { return XCTFail("the question has no \(answer)") }
        button.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5), "the question closes")
    }

    private func go(toPage number: Int) {
        tap("More")
        tap("Go to page")
        let field = app.alerts.textFields.firstMatch
        guard field.waitForExistence(timeout: 5) else { return XCTFail("the question for the page opens") }
        field.typeText("\(number)")
        app.alerts.buttons["Go"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5), "the question closes")
    }
}
