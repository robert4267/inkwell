import XCTest

/// Nothing is ever lost: the app is closed hard, without a pause, right after a change.
/// Which tabs were open may be forgotten then. What is in the notebooks may not.
final class TapsSaving: TapCase {
    // MARK: Helpers

    /// Ends the app at once, as a crash would, and starts it again.
    private func kill() {
        app.terminate()
        app.launchArguments = ["-probe", "YES", "-finger", "YES"]
        app.launch()
    }

    private func notebook(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    /// Opens a notebook after a start, whether its tab came back or not.
    private func reach(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(20)
        while Date() < end, !probe.exists, !app.staticTexts["Documents"].exists, !app.buttons["Documents"].exists {
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        if probe.exists, app.buttons["Library"].exists {
            if (try? state.tabs.count) == 1, (try? state.tabs.first) == title { return }
            tap("Library", file: file, line: line)
        }
        let card = notebook(title)
        guard card.waitForExistence(timeout: 10) else {
            return XCTFail("\u{201C}\(title)\u{201D} is not in the library", file: file, line: line)
        }
        card.tap()
        waitForEditor()
        XCTAssertTrue(app.buttons["Close \(title)"].waitForExistence(timeout: 5), "its tab is there", file: file, line: line)
    }

    /// From an open notebook to a new one.
    private func addNotebook(_ name: String) {
        tap("Library")
        tap("New")
        tap("Notebook")
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        tap("Create")
        waitForEditor()
        expect("the new notebook is a second tab") { $0.tabs.contains(name) && $0.strokes == 0 }
    }

    private func line(_ y: Double) { draw(from: (0.25, y), to: (0.65, y)) }

    private func chooseMore(_ item: String) {
        tap("More")
        tap(item)
    }

    private func pageMenu(_ page: Int, _ item: String) {
        let tile = app.buttons["Page \(page)"].firstMatch
        guard tile.waitForExistence(timeout: 5) else { return XCTFail("the panel has no page \(page)") }
        tile.press(forDuration: 1)
        tap(item)
    }

    private func goToPage(_ number: Int) {
        chooseMore("Go to page")
        let field = app.alerts.textFields.firstMatch
        guard field.waitForExistence(timeout: 5) else { return XCTFail("nothing asks for the page number") }
        field.typeText("\(number)")
        app.alerts.buttons["Go"].tap()
        expect("page \(number) opens") { $0.page == number - 1 }
    }

    /// Makes a text box at the top left and types into it, without ending it.
    private func typeInBox(_ text: String) {
        tap("Text")
        onPage(0.25, 0.3).tap()
        expect("typing began") { $0.isEditingText }
        app.typeText(text)
    }

    /// Opens the text box again to read what is in it.
    private func checkText(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        expect("the text box is there", file: file, line: line) { $0.kinds == ["text"] }
        if (try? state.tool) != "text" { tap("Text", file: file, line: line) }
        // Behind the text, so that the caret goes to its end.
        onPage(0.6, 0.3).tap()
        let view = app.textViews.firstMatch
        guard view.waitForExistence(timeout: 5) else {
            return XCTFail("the text box does not open", file: file, line: line)
        }
        XCTAssertEqual(view.value as? String, text, "the text was saved", file: file, line: line)
    }

    // MARK: Ink

    func testKilledAfterDrawingAndUndo() throws {
        startInNotebook(named: "Alpha")
        for y in [0.3, 0.35, 0.4] { line(y) }
        expect("three strokes") { $0.strokes == 3 }
        kill()
        shoot("after-kill")
        reach("Alpha")
        expect("all three strokes were saved") { $0.strokes == 3 }
        line(0.45)
        line(0.5)
        expect("five strokes") { $0.strokes == 5 }
        tap("Undo")
        expect("one is undone") { $0.strokes == 4 }
        kill()
        reach("Alpha")
        expect("the undone stroke stays away, the others stay") { $0.strokes == 4 }
    }

    func testMuchInk() throws {
        startInNotebook(named: "Alpha")
        for i in 0..<20 { line(0.25 + Double(i) * 0.018) }
        expect("20 strokes") { $0.strokes == 20 }
        kill()
        reach("Alpha")
        expect("20 strokes were saved") { $0.strokes == 20 }
        shoot("much-ink")
    }

    // MARK: Text

    func testKilledAfterTyping() throws {
        startInNotebook(named: "Alpha")
        typeInBox("Milk 42")
        onPage(0.75, 0.2).tap()
        expect("typing ended") { !$0.isEditingText && $0.kinds == ["text"] }
        kill()
        reach("Alpha")
        checkText("Milk 42")
    }

    /// A crash or an empty battery in the middle of a long text must not take all of it.
    func testKilledWhileTyping() throws {
        startInNotebook(named: "Alpha")
        typeInBox("Milk 42")
        sleep(1)
        sleep(1)
        kill()
        reach("Alpha")
        shoot("killed-while-typing")
        checkText("Milk 42")
    }

    func testLeavingWhileTyping() throws {
        startInNotebook(named: "Alpha")
        typeInBox("Milk 42")
        restart()
        reach("Alpha")
        checkText("Milk 42")
        app.typeText(" ok")
        tap("Close Alpha")
        reach("Alpha")
        checkText("Milk 42 ok")
    }

    // MARK: Pages

    func testKilledAfterDeletingAndTurning() throws {
        startInNotebook(named: "Alpha")
        line(0.3)
        chooseMore("Duplicate page")
        expect("the copy is open") { $0.pages == 2 && $0.page == 1 && $0.strokes == 1 }
        line(0.4)
        expect("the copy has two strokes") { $0.strokes == 2 }
        tap("Page panel")
        pageMenu(2, "Turn right")
        expect("the page lies on its side") { $0.pageWidth > $0.pageHeight && $0.strokes == 2 }
        kill()
        reach("Alpha")
        expect("the turn was saved") { $0.page == 1 && $0.pageWidth > $0.pageHeight && $0.strokes == 2 }
        shoot("turned")

        chooseMore("Delete page")
        let sure = app.alerts.buttons["Delete page"]
        XCTAssertTrue(sure.waitForExistence(timeout: 5))
        sure.tap()
        expect("one page is left") { $0.pages == 1 && $0.deleted == 1 && $0.strokes == 1 }
        kill()
        reach("Alpha")
        expect("the deletion was saved, and the page can be recovered") {
            $0.pages == 1 && $0.deleted == 1 && $0.strokes == 1
        }
    }

    /// More pages than are kept in memory. Page n has n strokes.
    func testManyPages() throws {
        startInNotebook(named: "Alpha")
        line(0.3)
        for number in 2...9 {
            chooseMore("Duplicate page")
            expect("page \(number) is open") { $0.page == number - 1 && $0.strokes == number - 1 }
            line(0.3 + Double(number) * 0.03)
        }
        expect("nine pages") { $0.pages == 9 && $0.strokes == 9 }
        kill()
        reach("Alpha")
        expect("the last page comes back") { $0.pages == 9 && $0.page == 8 && $0.strokes == 9 }
        for number in [1, 5, 8] {
            goToPage(number)
            expect("page \(number) has its strokes") { $0.strokes == number }
        }
    }

    // MARK: Several notebooks

    func testKilledAfterMovingAPage() throws {
        startInNotebook(named: "Alpha")
        line(0.3)
        addNotebook("Beta")
        line(0.3)
        chooseMore("Duplicate page")
        expect("the copy is open") { $0.pages == 2 && $0.page == 1 }
        line(0.4)
        expect("the second page has two strokes") { $0.strokes == 2 }
        tap("Page panel")
        pageMenu(2, "Move to")
        let target = app.collectionViews.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Alpha")).firstMatch
        guard target.waitForExistence(timeout: 5) else { return XCTFail("Alpha is not offered") }
        shoot("move-to")
        target.tap()
        expect("the page left Beta") { $0.pages == 1 && $0.deleted == 1 && $0.strokes == 1 }
        kill()
        reach("Beta")
        expect("Beta has one page left") { $0.pages == 1 && $0.deleted == 1 && $0.strokes == 1 }
        reach("Alpha")
        expect("Alpha got the page") { $0.pages == 2 }
        goToPage(2)
        expect("with its ink") { $0.strokes == 2 }
    }

    func testSwitchingFast() throws {
        startInNotebook(named: "Alpha")
        addNotebook("Beta")
        for i in 0..<4 {
            tap("Alpha")
            line(0.3 + Double(i) * 0.05)
            tap("Beta")
            line(0.3 + Double(i) * 0.05)
        }
        expect("four strokes in Beta") { $0.strokes == 4 }
        tap("Close Beta")
        expect("four strokes in Alpha") { $0.tabs == ["Alpha"] && $0.strokes == 4 }
        kill()
        reach("Beta")
        expect("Beta was saved") { $0.strokes == 4 }
        reach("Alpha")
        expect("Alpha was saved") { $0.strokes == 4 }
    }

    // MARK: Library

    func testKilledAfterRenamingAndTrash() throws {
        startInNotebook(named: "Alpha")
        line(0.3)
        expect("one stroke") { $0.strokes == 1 }
        tap("Alpha")
        tap("Rename")
        let field = app.alerts.textFields.firstMatch
        guard field.waitForExistence(timeout: 5) else { return XCTFail("nothing asks for the name") }
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + "Gamma")
        app.alerts.buttons["Rename"].tap()
        expect("the tab has the new name") { $0.tabs == ["Gamma"] }
        kill()
        reach("Gamma")
        expect("the ink is still there") { $0.strokes == 1 && $0.tabs == ["Gamma"] }

        tap("Library")
        tap("Menu for Gamma")
        tap("Move to trash")
        XCTAssertTrue(app.staticTexts["Moved to trash"].waitForExistence(timeout: 5))
        kill()
        tap("Trash")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Gamma"))
            .firstMatch.waitForExistence(timeout: 10), "the notebook waits in the trash")
        shoot("trash")
    }
}
