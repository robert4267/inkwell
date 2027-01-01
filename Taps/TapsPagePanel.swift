import XCTest

/// The page panel, adding, turning, moving and deleting pages, and the "More" menu.
final class TapsPagePanel: TapCase {
    // MARK: Panel

    func testOutline() {
        startInNotebook()
        addPage()
        expect("the second page is open") { $0.pages == 2 && $0.page == 1 }
        openPanel()
        XCTAssertFalse(app.buttons["Audio"].exists, "nothing is offered that does not work yet")
        tap("Outline")
        let hint = app.staticTexts["Give pages a title to find them here."]
        XCTAssertTrue(hint.waitForExistence(timeout: 3))

        tap("Add this page")
        answer("Never", with: "Cancel")
        XCTAssertTrue(hint.waitForExistence(timeout: 3), "cancelling adds nothing")
        tap("Add this page")
        answer("Summary", with: "Save")
        XCTAssertTrue(row("Summary").waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Rename this page"].exists)
        shoot("outline")

        // In a narrow window the panel makes way for the page.
        goToPage("1")
        expect("the first page is open") { $0.page == 0 }
        row("Summary").hit()
        expect("the outline leads to its page") { $0.page == 1 }
        XCTAssertTrue(app.buttons["Outline"].waitForNonExistence(timeout: 3), "the panel closed")

        openPanel()
        tap("Outline")
        XCTAssertTrue(row("Summary").waitForExistence(timeout: 3))
        row("Summary").hold(for: 1.2)
        tap("Remove from outline")
        XCTAssertTrue(hint.waitForExistence(timeout: 3), "the title is gone")

        tap("Add this page")
        answer("   ", with: "Save")
        XCTAssertTrue(hint.waitForExistence(timeout: 3), "a title of spaces is no title")
        shoot("title-of-spaces")
    }

    /// The panel and the overview once closed the app.
    func testOpenAndCloseWithManyPages() {
        startDemo("many")
        expect("there are many pages") { $0.pages == 45 }
        for round in 1...15 {
            openPanel()
            XCTAssertTrue(thumbnail(1).waitForExistence(timeout: 5), "round \(round): the panel has pages")
            tap("Page overview")
            XCTAssertTrue(app.buttons["Select pages"].waitForExistence(timeout: 5), "round \(round): the overview opens")
            if round.isMultiple(of: 3) {
                app.swipeUp(velocity: .fast)
                app.swipeDown(velocity: .fast)
            }
            app.navigationBars.buttons["Done"].firstMatch.tap()
            XCTAssertTrue(app.buttons["Select pages"].waitForNonExistence(timeout: 5), "round \(round): it closes")
            tap("Page panel")
            XCTAssertTrue(app.buttons["Outline"].waitForNonExistence(timeout: 5), "round \(round): the panel closes")
            guard app.state == .runningForeground else { return XCTFail("the app closed in round \(round)") }
        }
        expect("all pages are still there") { $0.pages == 45 }
    }

    func testBookmarks() {
        startInNotebook()
        addPage()
        more("Bookmark")
        expect("the page is marked") { $0.bookmarks == 1 }
        openPanel()
        XCTAssertTrue(thumbnail(1).waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Page 2, bookmarked"].isSelected, "the page on screen is outlined")
        tap("Only bookmarked pages")
        XCTAssertTrue(thumbnail(1).waitForNonExistence(timeout: 3), "only marked pages are left")
        XCTAssertTrue(app.buttons["Only bookmarked pages"].isSelected)
        shoot("only-bookmarks")
        app.buttons["Page 2, bookmarked"].hold(for: 1.2)
        tap("Remove bookmark")
        XCTAssertTrue(app.staticTexts["No bookmarked pages"].waitForExistence(timeout: 3))
        expect("no page is marked") { $0.bookmarks == 0 }
        tap("Only bookmarked pages")
        hold(1, choose: "Bookmark")
        expect("the first page is marked") { $0.bookmarks == 1 }
        restart()
        waitForEditor()
        expect("the bookmark and the open page were saved") { $0.bookmarks == 1 && $0.page == 1 }
    }

    func testReorderByDragging() {
        startInNotebook()
        draw(from: (0.3, 0.4), to: (0.7, 0.42))
        expect("the first page has ink") { $0.strokes == 1 }
        addPage()
        addPage()
        expect("three pages, the last one is open") { $0.pages == 3 && $0.page == 2 && $0.strokes == 0 }
        openPanel()
        XCTAssertTrue(thumbnail(3).waitForExistence(timeout: 3))
        // Longer would open the menu, and the finger would slide over its items.
        thumbnail(1).press(forDuration: 0.55, thenDragTo: thumbnail(3), withVelocity: .default, thenHoldForDuration: 0.6)
        expect("the open page moved forward by one") { $0.page == 1 && $0.pages == 3 }
        shoot("reordered")
        thumbnail(3).hit()
        expect("the page with ink is the last one now") { $0.page == 2 && $0.strokes == 1 }
        restart()
        waitForEditor()
        expect("the order was saved") { $0.page == 2 && $0.strokes == 1 }
    }

    func testDockedPanel() {
        startInNotebook()
        addPage()
        XCUIDevice.shared.orientation = .landscapeLeft
        openPanel()
        XCTAssertTrue(thumbnail(1).waitForExistence(timeout: 5))
        thumbnail(1).hit()
        expect("the first page is open") { $0.page == 0 }
        XCTAssertTrue(thumbnail(2).exists, "a docked panel stays")
        let middle = Double(app.windows.firstMatch.frame.midX)
        expect("the page is in the middle of the room beside the panel") {
            $0.pageFrame.count == 4 && $0.pageFrame[0] + $0.pageFrame[2] / 2 > middle + 100
        }
        shoot("docked")
        draw(from: (0.3, 0.3), to: (0.6, 0.32))
        expect("one can write beside the panel") { $0.strokes == 1 }
        XCUIDevice.shared.orientation = .portrait
        expect("the page is upright again and the ink is there") { $0.strokes == 1 && ($0.pageFrame.first ?? 999) < 200 }
        XCTAssertTrue(thumbnail(2).waitForExistence(timeout: 5), "turning the iPad keeps the panel")
        thumbnail(2).hit()
        XCTAssertTrue(thumbnail(1).waitForNonExistence(timeout: 3), "a floating panel makes way")
        expect("the second page is open") { $0.page == 1 }
        // Twice fast ends where it started.
        app.buttons["Page panel"].doubleTap()
        XCTAssertTrue(thumbnail(1).waitForNonExistence(timeout: 3), "opened and closed")
    }

    // MARK: Adding

    func testAddPagePopover() {
        startInNotebook()
        draw(from: (0.3, 0.4), to: (0.7, 0.42))
        expect("the first page has ink") { $0.strokes == 1 }
        addPage("Before")
        expect("a page came before") { $0.pages == 2 && $0.page == 0 && $0.strokes == 0 }
        goToPage("2")
        expect("the ink moved to page 2") { $0.page == 1 && $0.strokes == 1 }
        addPage("After")
        expect("a page came after") { $0.pages == 3 && $0.page == 2 }
        goToPage("1")
        addPage("Last")
        expect("a page came last") { $0.pages == 4 && $0.page == 3 }

        tap("Add page")
        let like = app.buttons["Add page: Like this page"].firstMatch
        XCTAssertTrue(like.waitForExistence(timeout: 5))
        shoot("popover")
        like.doubleTap()
        XCTAssertTrue(like.waitForNonExistence(timeout: 5))
        expect("two quick taps add one page") { $0.pages == 5 && $0.page == 4 }

        tap("Add page")
        tap("All templates and import")
        tap("Cancel")
        expect("cancelling adds nothing") { $0.pages == 5 }
        tap("Add page")
        tap("All templates and import")
        tap("Blank")
        XCTAssertTrue(app.buttons["Blank"].firstMatch.isSelected)
        tap("Landscape")
        shoot("templates")
        tap("Add")
        expect("a blank landscape page was added") {
            $0.pages == 6 && $0.page == 5 && $0.paper == "blank" && $0.pageWidth > $0.pageHeight
        }
        tap("Add page")
        XCTAssertTrue(app.buttons["Add page: Like this page"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["After"].firstMatch.tap()
        tap("Add page: Like this page")
        expect("the new page is like the one before") { $0.pages == 7 && $0.pageWidth > $0.pageHeight }
    }

    func testAddFromThePanel() {
        startInNotebook()
        openPanel()
        hold(1, choose: "Add page after")
        bring("Cornell", in: "Add page")
        tap("Add")
        expect("a page came after") { $0.pages == 2 && $0.page == 1 && $0.paper == "cornell" }
        hold(1, choose: "Add page before")
        tap("Dotted")
        tap("Add")
        expect("a page came before") { $0.pages == 3 && $0.page == 0 && $0.paper == "dotted" }
        hold(3, choose: "Delete")
        expect("a page that is not open was deleted") { $0.pages == 2 && $0.deleted == 1 && $0.page == 0 }
        XCTAssertTrue(app.buttons["Deleted pages, 1"].waitForExistence(timeout: 3))
        shoot("deleted")
        tap("Undo", in: "Deleted. Find it under Deleted pages.")
        expect("the page is back") { $0.pages == 3 && $0.deleted == 0 && $0.page == 0 }
    }

    // MARK: Going to a page

    func testSwipe() {
        startInNotebook()
        addPage()
        tap("Read only")
        XCTAssertTrue(app.buttons["Read only"].isSelected)
        swipe(from: (0.15, 0.6), to: (0.85, 0.6))
        expect("swiping right goes back") { $0.page == 0 }
        swipe(from: (0.15, 0.6), to: (0.85, 0.6))
        swipe(from: (0.85, 0.6), to: (0.15, 0.6))
        expect("before the first page there is nothing") { $0.page == 1 && $0.pages == 2 }
        swipe(from: (0.6, 0.6), to: (0.52, 0.6))
        expect("a short pull adds nothing") { $0.page == 1 && $0.pages == 2 }
        swipe(from: (0.9, 0.6), to: (0.2, 0.6))
        expect("nothing is added while reading") { $0.page == 1 && $0.pages == 2 }
        tap("Read only")
        tap("More")
        tap("Draw with finger")
        swipe(from: (0.9, 0.6), to: (0.2, 0.6))
        expect("pulling past the last page adds one") { $0.page == 2 && $0.pages == 3 }
        shoot("page-number")

        tap("More")
        let turning = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Page turning'")).firstMatch
        XCTAssertTrue(turning.waitForExistence(timeout: 5))
        turning.tap()
        tap("Vertical")
        swipe(from: (0.5, 0.35), to: (0.5, 0.85))
        expect("swiping down goes back") { $0.page == 1 }
        swipe(from: (0.5, 0.85), to: (0.5, 0.35))
        expect("swiping up goes on") { $0.page == 2 && $0.pages == 3 }
        swipe(from: (0.85, 0.6), to: (0.15, 0.6))
        expect("sideways does nothing now") { $0.page == 2 && $0.pages == 3 }
    }

    func testGoToPage() {
        startInNotebook()
        addPage()
        addPage()
        goToPage("1")
        expect("page 1 is open") { $0.page == 0 }
        goToPage("3", with: "Cancel")
        expect("cancelling stays") { $0.page == 0 }
        goToPage("")
        goToPage("0")
        goToPage("99999999999999999999")
        expect("nonsense stays") { $0.page == 0 && $0.pages == 3 }
        goToPage("3")
        expect("page 3 is open") { $0.page == 2 }
        goToPage("1")
        goToPage("99")
        expect("a number too high goes to the last page") { $0.page == 2 }
    }

    // MARK: The page itself

    func testDuplicateClearDelete() {
        startInNotebook()
        tap("More")
        let delete = app.buttons["Delete page"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        XCTAssertFalse(delete.isEnabled, "the only page stays")
        shoot("more")
        app.buttons["Duplicate page"].firstMatch.tap()
        expect("the copy is open") { $0.pages == 2 && $0.page == 1 }
        draw(from: (0.3, 0.4), to: (0.7, 0.42))
        draw(from: (0.3, 0.5), to: (0.7, 0.52))
        expect("two strokes") { $0.strokes == 2 }

        more("Clear page")
        app.alerts.buttons["Cancel"].tap()
        expect("cancelling keeps the ink") { $0.strokes == 2 }
        more("Clear page")
        app.alerts.buttons["Clear page"].tap()
        expect("the page is empty") { $0.strokes == 0 && $0.canUndo }
        tap("Undo")
        expect("one undo brings all of it back") { $0.strokes == 2 }

        more("Delete page")
        app.alerts.buttons["Cancel"].tap()
        expect("cancelling keeps the page") { $0.pages == 2 }
        more("Delete page")
        app.alerts.buttons["Delete page"].tap()
        expect("the other page is open") { $0.pages == 1 && $0.page == 0 && $0.deleted == 1 && $0.strokes == 0 }
        openPanel()
        tap("Deleted pages, 1")
        tap("Recover")
        tap("Done")
        expect("the page is back") { $0.pages == 2 && $0.deleted == 0 && $0.page == 0 }
        thumbnail(2).hit()
        expect("with its ink") { $0.page == 1 && $0.strokes == 2 }
    }

    func testChangeTemplate() throws {
        startInNotebook()
        let before = try state.paper
        draw(from: (0.3, 0.4), to: (0.7, 0.42))
        more("Change template")
        bring("Cornell", in: "Change template")
        tap("Cancel")
        expect("cancelling changes nothing") { $0.paper == before }
        more("Change template")
        tap("Dark")
        bring("Cornell", in: "Change template")
        tap("Apply")
        expect("the paper changed under the ink") { $0.paper == "cornell" && $0.isDarkPaper && $0.strokes == 1 }
        shoot("dark-cornell")
        tap("Undo")
        expect("undo brings the paper back") { $0.paper == before && !$0.isDarkPaper && $0.strokes == 1 }
    }

    func testViewSwitches() {
        startInNotebook()
        let undo = shown("Undo")
        let middle = app.windows.firstMatch.frame.midX
        XCTAssertLessThan(undo.frame.midX, middle)
        more("Undo buttons on the right")
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        XCTAssertGreaterThan(undo.frame.midX, middle, "the undo buttons moved")
        more("Performance display")
        shoot("undo-right-performance")
        more("Draw with finger")
        draw(from: (0.7, 0.5), to: (0.68, 0.7))
        expect("the finger no longer draws") { $0.strokes == 0 }
        more("Draw with finger")
        draw(from: (0.3, 0.5), to: (0.6, 0.52))
        expect("the finger draws again") { $0.strokes == 1 }
        tap("Read only")
        tap("More")
        let paste = shown("Paste")
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        XCTAssertFalse(paste.isEnabled, "nothing is pasted while reading")
    }

    // MARK: Helpers

    private func thumbnail(_ number: Int) -> XCUIElement { app.buttons["Page \(number)"].firstMatch }

    private func row(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func openPanel() {
        tap("Page panel")
        XCTAssertTrue(app.buttons["Outline"].waitForExistence(timeout: 5), "the panel opens")
    }

    private func more(_ item: String, file: StaticString = #filePath, line: UInt = #line) {
        tap("More", file: file, line: line)
        // The toggles of a menu may not be plain buttons.
        let entry = app.descendants(matching: .any)[item].firstMatch
        guard entry.waitForExistence(timeout: 5) else {
            return XCTFail("the menu has no \(item)", file: file, line: line)
        }
        entry.hit()
    }

    private func hold(_ number: Int, choose item: String, file: StaticString = #filePath, line: UInt = #line) {
        let page = thumbnail(number)
        XCTAssertTrue(page.waitForExistence(timeout: 5), "page \(number) is in the panel", file: file, line: line)
        page.hold(for: 1.2)
        tap(item, file: file, line: line)
    }

    private func addPage(_ place: String? = nil) {
        tap("Add page")
        if let place { tap(place) }
        tap("Add page: Like this page")
        XCTAssertTrue(app.buttons["Add page: Like this page"].firstMatch.waitForNonExistence(timeout: 5))
    }

    private func answer(_ text: String, with button: String, file: StaticString = #filePath, line: UInt = #line) {
        let field = app.alerts.textFields.firstMatch
        guard field.waitForExistence(timeout: 5) else {
            return XCTFail("no question with a text field", file: file, line: line)
        }
        if !text.isEmpty {
            field.tap()
            field.typeText(text)
        }
        app.alerts.buttons[button].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the question closes", file: file, line: line)
    }

    private func goToPage(_ number: String, with button: String = "Go", file: StaticString = #filePath,
                          line: UInt = #line) {
        more("Go to page", file: file, line: line)
        answer(number, with: button, file: file, line: line)
    }

    /// Presses the button in the message with this text, not the one of the same name over the page.
    private func tap(_ label: String, in message: String, file: StaticString = #filePath, line: UInt = #line) {
        let text = app.staticTexts[message].firstMatch
        guard text.waitForExistence(timeout: 5) else {
            return XCTFail("there is no message \(message)", file: file, line: line)
        }
        let place = text.frame
        let button = app.buttons.matching(identifier: label).allElementsBoundByIndex
            .first { abs($0.frame.midY - place.midY) < 40 }
        guard let button else { return XCTFail("the message has no \(label)", file: file, line: line) }
        button.tap()
    }

    /// One finger across the window, in fractions of it.
    private func swipe(from start: (Double, Double), to end: (Double, Double)) {
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: start.0, dy: start.1))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: end.0, dy: end.1)))
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
    }
}
