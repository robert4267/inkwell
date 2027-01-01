import XCTest

/// The page overview: selecting, turning, copying, moving, deleting and recovering pages.
/// Pages are told apart by how many strokes they have.
final class TapsPageManager: TapCase {
    // MARK: Selecting

    func testSelectMode() {
        startInNotebook()
        addPages(1)
        openOverview()
        XCTAssertFalse(button(startingWith: "Deleted pages").exists, "nothing was deleted yet")
        tap("Select pages")
        XCTAssertTrue(app.navigationBars["Select pages"].waitForExistence(timeout: 3))
        for name in ["Turn", "Copy to", "Move to", "Duplicate", "Delete"] {
            XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 3), name)
            XCTAssertFalse(app.buttons[name].isEnabled, "\(name) needs a selected page")
        }
        tapPage(1)
        checkTitle("1 selected")
        XCTAssertTrue(page(1).isSelected)
        XCTAssertFalse(page(2).isSelected)
        XCTAssertTrue(shown("Delete").isEnabled)
        tapPage(1)
        checkTitle("Select pages")
        tap("Select all")
        checkTitle("2 selected")
        XCTAssertTrue(app.staticTexts["A notebook keeps at least one page."].exists)
        XCTAssertFalse(shown("Delete").isEnabled, "one page has to stay")
        XCTAssertFalse(app.buttons["Move to"].isEnabled, "one page has to stay")
        XCTAssertTrue(app.buttons["Copy to"].isEnabled)
        shoot("all-selected")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["Select none"].waitForExistence(timeout: 5))
        checkTitle("2 selected")
        shoot("landscape")
        XCUIDevice.shared.orientation = .portrait
        tap("Select none")
        checkTitle("Select pages")
        done()
        XCTAssertTrue(app.buttons["Turn"].waitForNonExistence(timeout: 3), "the bar leaves with select mode")
        tapPage(1)
        waitForEditor()
        expect("a tap goes to the page") { $0.page == 0 && $0.pages == 2 }
    }

    // MARK: Turning

    func testTurnPageWithInkAndText() throws {
        startInNotebook()
        draw(from: (0.2, 0.15), to: (0.7, 0.17))
        write("Hello", with: "Text", at: (0.3, 0.3))
        write("Milk", with: "Sticky note", at: (0.4, 0.45))
        expect("ink, a text and a note are on the page") { $0.strokes == 1 && $0.items == 2 && !$0.isEditingText }
        let before = try state
        shoot("upright")
        openOverview()
        select(1)
        tap("Turn")
        checkTitle("1 selected")
        shoot("turned-overview")
        closeOverview()
        expect("the page lies on its side with everything on it") {
            abs($0.pageWidth - before.pageHeight) < 0.5 && abs($0.pageHeight - before.pageWidth) < 0.5
                && $0.strokes == 1 && $0.kinds == before.kinds
        }
        shoot("turned")
        tap("Pen")
        draw(from: (0.2, 0.85), to: (0.6, 0.87))
        expect("a turned page takes ink") { $0.strokes == 2 }
        restart()
        waitForEditor()
        expect("the turned page was saved") {
            abs($0.pageWidth - before.pageHeight) < 0.5 && $0.strokes == 2 && $0.kinds == before.kinds
        }
        shoot("turned-restarted")
        openOverview()
        select(1)
        for _ in 0..<3 { tap("Turn") }
        closeOverview()
        expect("four turns bring it back") {
            abs($0.pageWidth - before.pageWidth) < 0.5 && abs($0.pageHeight - before.pageHeight) < 0.5
                && $0.strokes == 2 && $0.kinds == before.kinds
        }
    }

    func testUndoAfterTurning() throws {
        startInNotebook()
        draw(from: (0.2, 0.2), to: (0.6, 0.2))
        draw(from: (0.2, 0.4), to: (0.6, 0.4))
        let before = try state
        openOverview()
        select(1)
        tap("Turn")
        closeOverview()
        expect("the page was turned") { abs($0.pageWidth - before.pageHeight) < 0.5 && $0.canUndo }
        tap("Undo")
        expect("undo takes the last line") { $0.strokes == 1 && $0.canRedo }
        shoot("undone")
        tap("Redo")
        expect("redo brings it back") { $0.strokes == 2 }
    }

    func testTurnOnlyTheSelectedPage() throws {
        startInNotebook()
        let before = try state
        addPages(1)
        openOverview()
        select(1)
        tap("Turn")
        closeOverview()
        expect("the page on screen stays upright") { $0.page == 1 && abs($0.pageWidth - before.pageWidth) < 0.5 }
        go(to: 1)
        expect("the other one was turned") { abs($0.pageWidth - before.pageHeight) < 0.5 }
    }

    // MARK: Within the notebook

    func testDuplicateAndCopyHere() {
        startThreePages()
        openOverview()
        select(1)
        shown("Duplicate").doubleTap()
        XCTAssertTrue(page(4).waitForExistence(timeout: 3), "the copy shows")
        XCTAssertFalse(page(5).exists, "tapping twice makes one copy")
        XCTAssertTrue(app.buttons["Select pages"].waitForExistence(timeout: 3), "selecting ends")
        // Now 1, 1, 2, 0 strokes.
        select(3)
        tap("Copy to")
        XCTAssertTrue(app.navigationBars["Copy page to"].waitForExistence(timeout: 5))
        shoot("copy-to")
        app.navigationBars["Copy page to"].buttons["Cancel"].tap()
        checkTitle("1 selected")
        tap("Copy to")
        tapRow("At the end")
        checkNotice("1 page copied.")
        XCTAssertTrue(page(5).waitForExistence(timeout: 3))
        closeOverview()
        expect("five pages") { $0.pages == 5 }
        check(strokes: [1, 1, 2, 0, 2])
        restart()
        waitForEditor()
        expect("the copies were saved") { $0.pages == 5 && $0.strokes == 2 }
    }

    func testMoveHere() {
        startThreePages()
        go(to: 1)
        openOverview()
        select(3)
        tap("Move to")
        XCTAssertTrue(app.navigationBars["Move page to"].waitForExistence(timeout: 5))
        tapRow("After the current page")
        checkNotice("1 page moved.")
        closeOverview()
        check(strokes: [1, 0, 2])
        openOverview()
        select(1)
        tap("Move to")
        tapRow("At the end")
        closeOverview()
        check(strokes: [0, 2, 1])
        expect("nothing was lost") { $0.pages == 3 && $0.deleted == 0 }
    }

    func testDragSelectedPagesTogether() {
        startThreePages()
        openOverview()
        select(1)
        tapPage(2)
        checkTitle("2 selected")
        // Longer would open the menu, and the finger would slide over its items.
        page(1).press(forDuration: 0.55, thenDragTo: page(3), withVelocity: .default, thenHoldForDuration: 0.6)
        shoot("dragged-two")
        closeOverview()
        check(strokes: [0, 1, 2])
    }

    func testTurnManyPages() throws {
        startDemo("many")
        let before = try state
        openOverview()
        tap("Select pages")
        tap("Select all")
        checkTitle("45 selected")
        tap("Turn")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Turning pages'")).firstMatch
            .waitForNonExistence(timeout: 30), "it finishes")
        closeOverview()
        expect("the page on screen was turned once", within: 20) {
            $0.pages == 45 && abs($0.pageWidth - before.pageHeight) < 0.5
        }
    }

    /// Behind itself there is nowhere to go, so nothing may claim that the page moved.
    func testMoveCurrentPageBehindItself() {
        startInNotebook()
        addPages(1)
        openOverview()
        select(2)
        tap("Move to")
        let row = button(startingWith: "After the current page")
        XCTAssertTrue(button(startingWith: "At the end").waitForExistence(timeout: 5))
        guard row.exists, row.isEnabled else { return }
        row.hit()
        XCTAssertFalse(app.staticTexts["1 page moved."].waitForExistence(timeout: 3), "the page did not move")
    }

    // MARK: Another notebook

    func testCopyAndMoveToClosedNotebook() {
        startInNotebook(named: "Second")
        tap("Close Second")
        createAnother("Taps")
        draw(from: (0.2, 0.3), to: (0.7, 0.32))
        expect("one stroke") { $0.strokes == 1 }
        addPages(1)
        openOverview()
        select(1)
        tap("Copy to")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("zzz")
        XCTAssertTrue(app.staticTexts["No notebook has this name."].waitForExistence(timeout: 3))
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "sec")
        tapRow("Second")
        checkNotice("1 page copied to \u{201C}Second\u{201D}.")
        select(1)
        tap("Move to")
        shoot("move-to")
        tapRow("Second")
        checkNotice("1 page moved to \u{201C}Second\u{201D}.")
        XCTAssertTrue(page(2).waitForNonExistence(timeout: 3))
        shoot("moved")
        closeOverview()
        expect("the moved page can still be recovered here") { $0.pages == 1 && $0.deleted == 1 && $0.strokes == 0 }
        restart()
        waitForEditor()
        expect("the move was saved") { $0.pages == 1 && $0.deleted == 1 }
        tap("Open another notebook")
        let second = button(startingWith: "Second, notebook")
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        second.hit()
        expect("both pages arrived") { $0.tabs.contains("Second") && $0.pages == 3 }
        check(strokes: [0, 1, 1])
    }

    func testMoveBookmarkedPageToOpenNotebook() {
        startInNotebook(named: "Second")
        tap("Library")
        createAnother("Taps")
        draw(from: (0.2, 0.3), to: (0.7, 0.32))
        addPages(1)
        openOverview()
        hold(1, choose: "Bookmark")
        XCTAssertTrue(app.buttons["Page 1, bookmarked"].waitForExistence(timeout: 3))
        hold(1, choose: "Move to")
        tapRow("Second")
        checkNotice("1 page moved to \u{201C}Second\u{201D}.")
        closeOverview()
        tap("Second")
        expect("the open notebook has the page") { $0.pages == 2 }
        expect("the page keeps its bookmark", within: 2) { $0.bookmarks == 1 }
        go(to: 2)
        expect("with its ink") { $0.strokes == 1 }
    }

    // MARK: Deleting

    func testDeleteAndUndo() {
        startThreePages()
        go(to: 2)
        openOverview()
        hold(2, choose: "Bookmark")
        select(2)
        tapPage(3)
        checkTitle("2 selected")
        tap("Delete")
        checkNotice("Deleted. Find them under Deleted pages.")
        XCTAssertTrue(app.buttons["Deleted pages, 2"].waitForExistence(timeout: 3))
        XCTAssertFalse(page(2).exists)
        shoot("deleted")
        // The toolbar and the page panel under the overview have an Undo as well: further up, and further left.
        let middle = app.windows.firstMatch.frame.midY
        app.buttons.matching(identifier: "Undo").allElementsBoundByIndex
            .map { ($0, $0.frame) }.filter { $0.1.width > 0 && $0.1.minY > middle }
            .max { $0.1.maxX < $1.1.maxX }?.0.center.tap()
        XCTAssertTrue(app.buttons["Page 2, bookmarked"].waitForExistence(timeout: 3), "the bookmark is back too")
        closeOverview()
        expect("everything is as before") {
            $0.pages == 3 && $0.page == 1 && $0.strokes == 2 && $0.deleted == 0 && $0.bookmarks == 1
        }
        check(strokes: [1, 2, 0])
    }

    func testRecoverAndDeleteForGood() {
        startThreePages()
        openOverview()
        hold(2, choose: "Bookmark")
        select(2)
        tapPage(3)
        tap("Delete")
        closeOverview()
        expect("two pages are gone") { $0.pages == 1 && $0.deleted == 2 }
        restart()
        waitForEditor()
        expect("they are still under Deleted pages") { $0.pages == 1 && $0.deleted == 2 }
        openOverview()
        // The panel under the overview has the same button, further down.
        button("Deleted pages, 2", lowest: false)?.center.tap()
        XCTAssertTrue(app.navigationBars["Deleted pages"].waitForExistence(timeout: 5))
        shoot("deleted-pages")
        // The last page comes first.
        tap("Delete for good")
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 3))
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 3))
        let recover = app.buttons.matching(NSPredicate(format: "label == %@", "Recover"))
        XCTAssertEqual(recover.count, 2, "cancelling keeps the page")
        tap("Delete for good")
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 3))
        app.alerts.buttons["Delete for good"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 3))
        tap("Recover")
        XCTAssertTrue(app.staticTexts["There are no deleted pages."].waitForExistence(timeout: 3))
        app.navigationBars["Deleted pages"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Deleted pages"].waitForNonExistence(timeout: 3))
        closeOverview()
        expect("one came back, one is gone for good") { $0.pages == 2 && $0.deleted == 0 }
        restart()
        waitForEditor()
        expect("that was saved") { $0.pages == 2 && $0.deleted == 0 }
        check(strokes: [1, 2])
        expect("a recovered page keeps its bookmark", within: 2) { $0.bookmarks == 1 }
    }

    // MARK: The menu of a page

    func testPageMenu() throws {
        startInNotebook()
        draw(from: (0.2, 0.3), to: (0.7, 0.32))
        expect("one stroke") { $0.strokes == 1 }
        let before = try state
        openOverview()
        page(1).hold(for: 1.2)
        XCTAssertTrue(app.buttons["Turn right"].waitForExistence(timeout: 5))
        XCTAssertFalse(shown("Delete").isEnabled, "the only page stays")
        XCTAssertFalse(app.buttons["Move to"].isEnabled, "the only page stays")
        shoot("menu")
        tap("Duplicate")
        XCTAssertTrue(page(2).waitForExistence(timeout: 3))
        hold(1, choose: "Turn right")
        page(2).hold(for: 1.2)
        XCTAssertTrue(app.buttons["Turn right"].waitForExistence(timeout: 5))
        // The bar of the overview has a button with this name too, further up.
        button("Select pages", lowest: true)?.center.tap()
        checkTitle("1 selected")
        XCTAssertTrue(page(2).isSelected)
        done()
        hold(2, choose: "Delete")
        checkNotice("Deleted. Find it under Deleted pages.")
        closeOverview()
        expect("the turned page is left") {
            $0.pages == 1 && $0.deleted == 1 && $0.strokes == 1 && abs($0.pageWidth - before.pageHeight) < 0.5
        }
    }

    // MARK: Helpers

    /// Pages with 1, 2 and 0 strokes. The last one is on screen.
    private func startThreePages() {
        startInNotebook()
        draw(from: (0.2, 0.3), to: (0.7, 0.32))
        expect("one stroke") { $0.strokes == 1 }
        addPages(1)
        draw(from: (0.2, 0.3), to: (0.7, 0.32))
        draw(from: (0.2, 0.6), to: (0.7, 0.62))
        expect("two strokes") { $0.strokes == 2 }
        addPages(1)
    }

    private func addPages(_ count: Int) {
        for _ in 0..<count {
            let old = (try? state.pages) ?? 0
            tap("Add page")
            tap("Add page: Like this page")
            expect("a page was added") { $0.pages == old + 1 && $0.strokes == 0 }
        }
    }

    /// From the library, when there is a notebook in it already.
    private func createAnother(_ name: String) {
        tap("New")
        tap("Notebook")
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        tap("Create")
        waitForEditor()
        expect("the new notebook is open") { $0.tabs.contains(name) && $0.strokes == 0 }
    }

    private func write(_ text: String, with tool: String, at place: (Double, Double)) {
        tap(tool)
        onPage(place.0, place.1).tap()
        let editor = app.textViews["Text"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5), "\(tool) opens for typing")
        app.typeText(text)
        tap("Pen")
        expect("typing has ended") { !$0.isEditingText }
    }

    private func button(startingWith text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
    }

    private func page(_ number: Int) -> XCUIElement {
        // The panel under the overview has the same pages, but smaller.
        let all = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "Page \(number)",
                                                   "Page \(number), bookmarked"))
        return all.allElementsBoundByIndex.max { $0.frame.width < $1.frame.width } ?? all.firstMatch
    }

    private func tapPage(_ number: Int, file: StaticString = #filePath, line: UInt = #line) {
        guard page(number).waitForExistence(timeout: 5) else {
            return XCTFail("there is no page \(number)", file: file, line: line)
        }
        page(number).hit()
    }

    private func openPanel() {
        if !app.buttons["Page overview"].exists { tap("Page panel") }
        XCTAssertTrue(app.buttons["Page overview"].waitForExistence(timeout: 5))
    }

    private func openOverview() {
        openPanel()
        tap("Page overview")
        XCTAssertTrue(app.buttons["Select pages"].waitForExistence(timeout: 5), "the overview opens")
    }

    /// Leaves select mode if needed, then the overview and the panel.
    private func closeOverview() {
        if app.buttons["Turn"].exists { done() }
        XCTAssertTrue(app.buttons["Select pages"].waitForExistence(timeout: 3))
        done()
        waitForEditor()
        if app.buttons["Page overview"].waitForExistence(timeout: 2) { tap("Page panel") }
    }

    private func done() { app.navigationBars.buttons["Done"].firstMatch.tap() }

    private func select(_ number: Int) {
        tap("Select pages")
        XCTAssertTrue(app.buttons["Turn"].waitForExistence(timeout: 3))
        tapPage(number)
    }

    private func hold(_ number: Int, choose item: String) {
        XCTAssertTrue(page(number).waitForExistence(timeout: 5), "page \(number)")
        page(number).hold(for: 1.2)
        tap(item)
    }

    /// Chooses a place in the sheet of Copy to and Move to, and waits until the sheet is gone.
    private func tapRow(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        // A tab under the sheet can have the same name.
        let rows = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title))
        _ = rows.firstMatch.waitForExistence(timeout: 5)
        let row = app.navigationBars.matching(NSPredicate(format: "identifier ENDSWITH ' to'")).firstMatch
        guard let place = rows.allElementsBoundByIndex.max(by: { $0.frame.width < $1.frame.width }) else {
            return XCTFail("there is no place \(title)", file: file, line: line)
        }
        place.center.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 8), "the sheet closes", file: file, line: line)
    }

    private func checkTitle(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 3), "the title is \(title)",
                      file: file, line: line)
    }

    private func checkNotice(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 5), "it says: \(text)", file: file, line: line)
    }

    /// Through the panel, which stays open beside the page or closes by itself.
    private func go(to number: Int) {
        openPanel()
        tapPage(number)
        expect("page \(number) is open") { $0.page == number - 1 }
        if app.buttons["Page overview"].exists { tap("Page panel") }
    }

    private func check(strokes: [Int], file: StaticString = #filePath, line: UInt = #line) {
        for (index, count) in strokes.enumerated() {
            openPanel()
            tapPage(index + 1, file: file, line: line)
            expect("page \(index + 1) has \(count) strokes", file: file, line: line) {
                $0.page == index && $0.pages == strokes.count && $0.strokes == count
            }
        }
        if app.buttons["Page overview"].exists { tap("Page panel") }
    }
}
