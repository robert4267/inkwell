import XCTest

/// The New button and its menu, QuickNotes, the New notebook sheet, and changing name and cover afterwards.
final class TapsNewNotebook: TapCase {
    private let welcome = "Welcome to Inkwell. Your notebooks will live here."
    private let styles = ["Plain", "Label", "Band", "Stripes", "Dots", "Grid", "Hills", "Waves", "Arcs", "Leaves", "Night",
                          "Blocks", "Terrazzo", "Arches", "Flowers", "Bow", "Space", "Cat", "Books", "Pulse", "Soft sky"]
    private let tints = ["Navy", "Teal", "Forest", "Mustard", "Coral", "Rose", "Plum", "Graphite", "Blush", "Sky", "Mint",
                         "Lavender", "Sand"]

    // MARK: Helpers

    private func see(_ element: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), what, file: file, line: line)
    }

    private func gone(_ element: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForNonExistence(timeout: 5), what, file: file, line: line)
    }

    /// A row of a menu. Its icon can put a name of its own before the words.
    private func row(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label ENDSWITH %@", name, ", " + name)).firstMatch
    }

    private func press(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        guard row(name).waitForExistence(timeout: 5) else {
            return XCTFail("there is no row \(name)", file: file, line: line)
        }
        row(name).tap()
    }

    private func openNewMenu(file: StaticString = #filePath, line: UInt = #line) {
        tap("New", file: file, line: line)
        see(row("QuickNote"), "the menu opens", file: file, line: line)
    }

    private func openSheet(file: StaticString = #filePath, line: UInt = #line) {
        openNewMenu(file: file, line: line)
        press("Notebook", file: file, line: line)
        see(app.navigationBars["New notebook"], "the sheet opens", file: file, line: line)
    }

    /// Covers in the library, read as "name, notebook, date".
    private func covers(_ name: String) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", name, ", notebook, "))
    }

    private func openCoverSheet(of name: String, file: StaticString = #filePath, line: UInt = #line) {
        tap("Menu for \(name)", file: file, line: line)
        press("Cover", file: file, line: line)
        see(app.navigationBars["Cover"], "the cover sheet opens", file: file, line: line)
    }

    private func goToLibrary(file: StaticString = #filePath, line: UInt = #line) {
        tap("Library", file: file, line: line)
        see(app.buttons["New"].firstMatch, "the library is back", file: file, line: line)
    }

    private func flipCover() {
        let toggle = app.switches["Cover"].firstMatch
        see(toggle, "there is a switch for the cover")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
    }

    private func drag(from start: CGPoint, by move: CGVector) {
        let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        let from = origin.withOffset(CGVector(dx: start.x, dy: start.y))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(move), withVelocity: .default, thenHoldForDuration: 0.1)
    }

    /// Scrolls the sheet down until the button is in sight. Work from top to bottom.
    /// Goes by its place, because `isHittable` can stay false for a tile that is plainly there.
    private func reach(_ button: XCUIElement, in bar: String = "New notebook") {
        let sheet = app.navigationBars[bar].frame, window = app.windows.firstMatch.frame
        for _ in 0..<12 {
            // The sheet stands in the middle of the window.
            if button.exists, button.frame.minY > sheet.maxY, button.frame.maxY < window.maxY - sheet.minY { return }
            // In the margin, where no strip can take the touch.
            drag(from: CGPoint(x: sheet.minX + 9, y: window.midY + 120), by: CGVector(dx: 0, dy: -240))
        }
    }

    /// The tile in the strip of covers. The strip has a "Grid" as the library does, so the width counts.
    private func tile(_ name: String) -> XCUIElement? {
        app.buttons.matching(identifier: name).allElementsBoundByIndex.first { abs($0.frame.width - 90) < 8 }
    }

    /// Scrolls the strip until the tile is in full view, then presses it.
    private func pickStyle(_ name: String, in bar: String, rowY: CGFloat, forward: Bool = true,
                           file: StaticString = #filePath, line: UInt = #line) {
        let sheet = app.navigationBars[bar].frame
        for _ in 0..<12 {
            if let found = tile(name) {
                let frame = found.frame
                if frame.minX >= sheet.minX, frame.maxX <= sheet.maxX {
                    found.tap()
                    XCTAssertTrue(tile(name)?.isSelected ?? false, "\(name) is marked", file: file, line: line)
                    return
                }
                drag(from: CGPoint(x: sheet.midX, y: rowY), by: CGVector(dx: frame.minX < sheet.minX ? 180 : -180, dy: 0))
            } else {
                drag(from: CGPoint(x: sheet.midX, y: rowY), by: CGVector(dx: forward ? -180 : 180, dy: 0))
            }
        }
        XCTFail("the cover \(name) cannot be reached", file: file, line: line)
    }

    private func pick(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[name].firstMatch
        reach(button)
        tap(name, file: file, line: line)
        XCTAssertTrue(button.isSelected, "\(name) is marked", file: file, line: line)
    }

    private func type(name: String) {
        let field = app.textFields.firstMatch
        see(field, "there is a field for the name")
        field.tap()
        field.typeText(name)
    }

    // MARK: The New button

    func testMenuEntries() {
        startEmpty()
        openNewMenu()
        for name in ["Notebook", "QuickNote", "Folder", "Import", "Image"] {
            XCTAssertTrue(row(name).exists && row(name).isEnabled, "\(name) can be pressed")
            XCTAssertGreaterThanOrEqual(row(name).frame.height, 43.5, "\(name) is large enough")
        }
        for name in ["Scan documents", "Quick record"] {
            let later = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
            XCTAssertFalse(later.exists, "\(name) is not listed before it works")
        }
        shoot("menu")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.92)).tap()
        gone(row("QuickNote"), "a tap beside the menu closes it")

        openSheet()
        app.buttons["Cancel"].firstMatch.tap()
        gone(app.navigationBars["New notebook"], "Cancel closes the sheet")
        openNewMenu()
        press("Folder")
        see(app.navigationBars["New folder"], "the folder sheet opens")
        app.buttons["Cancel"].firstMatch.tap()
        gone(app.navigationBars["New folder"], "Cancel closes the sheet")
        see(app.staticTexts[welcome], "nothing was made")
    }

    /// What is chosen opens although the menu is still on its way out.
    func testChoosingAgainAndAgain() {
        startEmpty()
        for _ in 0..<4 {
            openNewMenu()
            press("Notebook")
            see(app.navigationBars["New notebook"], "the sheet opens every time")
            app.buttons["Cancel"].firstMatch.tap()
            gone(app.navigationBars["New notebook"], "Cancel closes the sheet")
        }
    }

    func testQuickNotes() {
        startEmpty()
        app.buttons["New"].firstMatch.doubleTap()
        waitForEditor()
        expect("two taps open a QuickNote on ruled A4") {
            $0.tabs.count == 1 && $0.tabs[0].hasPrefix("QuickNote ") && $0.paper == "ruledWide" && $0.pages == 1
                && abs($0.pageWidth - 595.28) < 0.1
        }
        XCTAssertFalse(row("Import").exists, "the menu stays closed")
        shoot("quicknote")
        goToLibrary()
        XCTAssertEqual(covers("QuickNote").count, 1, "one QuickNote was made")
        openNewMenu()
        press("QuickNote")
        waitForEditor()
        expect("the menu makes another one") { $0.tabs.count == 2 }
        goToLibrary()
        XCTAssertEqual(covers("QuickNote").count, 2)
    }

    func testManyQuickTapsMakeOneQuickNote() {
        startEmpty()
        app.buttons["New"].firstMatch.tap(withNumberOfTaps: 4, numberOfTouches: 1)
        waitForEditor()
        // The last taps may have opened something in the notebook.
        restart()
        waitForEditor()
        goToLibrary()
        XCTAssertEqual(covers("QuickNote").count, 1, "four quick taps make one QuickNote")
    }

    func testImportAndImageCanBeCancelled() {
        startEmpty()
        for name in ["Import", "Image"] {
            openNewMenu()
            press(name)
            let cancel = app.buttons["Cancel"].firstMatch
            guard cancel.waitForExistence(timeout: 15) else {
                shoot("picker-\(name)")
                return XCTFail("\(name) opens a picker with Cancel")
            }
            shoot("picker-\(name)")
            cancel.tap()
            gone(cancel, "the picker closes")
        }
        see(app.staticTexts[welcome], "nothing was made")
        openNewMenu()
    }

    // MARK: The sheet

    func testBlankNameAndCreateTwice() {
        startEmpty()
        openSheet()
        type(name: "   ")
        app.buttons["Create"].firstMatch.doubleTap()
        waitForEditor()
        expect("a blank name becomes a proper one") { $0.tabs == ["Untitled notebook"] }
        restart()
        waitForEditor()
        goToLibrary()
        XCTAssertEqual(covers("Untitled notebook").count, 1, "two quick taps on Create make one notebook")
    }

    func testSizeOrientationColourAndPaper() {
        startEmpty()
        openSheet()
        let size = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Size' OR label == 'A4'")).firstMatch
        see(size, "there is a menu for the size")
        size.tap()
        see(row("Tabloid"), "the sizes open")
        for name in ["Standard", "A3", "A5", "A6", "A7", "Letter"] { XCTAssertTrue(row(name).exists, "\(name) is offered") }
        press("A5")
        tap("Landscape")
        XCTAssertTrue(app.buttons["Landscape"].firstMatch.isSelected)
        flipCover()
        gone(app.staticTexts["Colour and pattern"], "without a cover there is nothing to choose for it")
        for name in ["Cream paper", "White paper", "Dark paper"] { pick(name) }
        XCTAssertFalse(app.buttons["White paper"].firstMatch.isSelected, "one colour at a time")
        shoot("dark-landscape")
        pick("Weekly")
        app.buttons["Create"].firstMatch.tap()
        waitForEditor()
        let isRight: (AppState) -> Bool = {
            $0.paper == "weeklyPlanner" && $0.isDarkPaper && abs($0.pageWidth - 595.28) < 0.1
                && abs($0.pageHeight - 419.53) < 0.1
        }
        expect("the page is as chosen", isRight)
        shoot("weekly-page")
        restart()
        waitForEditor()
        expect("the page was saved as chosen", isRight)
        goToLibrary()
        sleep(1)
        shoot("no-cover")
    }

    func testEveryPaperGroup() {
        startEmpty()
        openSheet()
        XCTAssertTrue(app.buttons["Ruled wide"].firstMatch.isSelected, "ruled paper is chosen at first")
        for name in ["Blank", "Cornell", "Graph with axes", "Daily", "SWOT", "Habit tracker", "Music", "Song lyrics"] {
            pick(name)
        }
        XCTAssertFalse(app.buttons["Music"].firstMatch.isSelected, "one paper at a time")
        shoot("last-group")
        app.buttons["Create"].firstMatch.tap()
        waitForEditor()
        expect("the last choice counts") { $0.paper == "songLyrics" && !$0.isDarkPaper && $0.pageHeight > $0.pageWidth }
    }

    func testEveryCover() {
        startEmpty()
        openSheet()
        let bar = "New notebook"
        for name in tints { pick(name) }
        XCTAssertFalse(app.buttons["Teal"].firstMatch.isSelected, "one colour at a time")
        // The whole strip has to be inside the sheet, which stands in the middle of the window.
        let sheet = app.navigationBars[bar].frame, bottom = app.windows.firstMatch.frame.maxY - sheet.minY
        for _ in 0..<4 {
            guard let strip = tile("Hills"), strip.frame.maxY > bottom - 20 else { break }
            drag(from: CGPoint(x: sheet.minX + 9, y: sheet.midY + 400), by: CGVector(dx: 0, dy: -120))
        }
        guard let first = tile("Hills") else { return XCTFail("the chosen cover is in view at first") }
        let rowY = first.frame.midY
        pickStyle("Plain", in: bar, rowY: rowY, forward: false)
        for name in styles.dropFirst() { pickStyle(name, in: bar, rowY: rowY) }
        shoot("covers")
        app.buttons["Create"].firstMatch.tap()
        waitForEditor()
        goToLibrary()
        openCoverSheet(of: "Untitled notebook")
        XCTAssertTrue(app.buttons["Sand"].firstMatch.isSelected, "the colour was kept")
        XCTAssertTrue(tile("Soft sky")?.isSelected ?? false, "the pattern was kept and is in view")
    }

    func testTurningKeepsChoicesAndCancelDropsThem() {
        startEmpty()
        openSheet()
        pick("Plum")
        type(name: "Half done")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(1)
        XCTAssertEqual(app.textFields.firstMatch.value as? String, "Half done", "the name survives a turn")
        XCTAssertTrue(app.buttons["Plum"].firstMatch.isSelected, "the colour survives a turn")
        shoot("landscape")
        app.buttons["Cancel"].firstMatch.tap()
        gone(app.navigationBars["New notebook"], "Cancel closes the sheet")
        XCUIDevice.shared.orientation = .portrait
        sleep(1)
        see(app.staticTexts[welcome], "nothing was made")
        openSheet()
        XCTAssertEqual(app.textFields.firstMatch.value as? String, "Untitled notebook", "the name is empty again")
        XCTAssertTrue(app.buttons["Teal"].firstMatch.isSelected, "the colour is the first one again")
    }

    // MARK: Later

    func testChangeCoverLater() {
        startInNotebook(named: "Later")
        goToLibrary()
        openCoverSheet(of: "Later")
        XCTAssertTrue(app.buttons["Teal"].firstMatch.isSelected, "it starts with the cover it has")
        tap("Coral")
        app.buttons["Cancel"].firstMatch.tap()
        gone(app.navigationBars["Cover"], "Cancel closes the sheet")
        openCoverSheet(of: "Later")
        XCTAssertTrue(app.buttons["Teal"].firstMatch.isSelected, "Cancel changes nothing")
        tap("Coral")
        app.buttons["Save"].firstMatch.tap()
        gone(app.navigationBars["Cover"], "Save closes the sheet")
        openCoverSheet(of: "Later")
        XCTAssertTrue(app.buttons["Coral"].firstMatch.isSelected, "Save changes the cover")
        flipCover()
        see(app.staticTexts["Without a cover the first page is shown, unless the notebook is locked."], "it says what happens")
        app.buttons["Save"].firstMatch.tap()
        gone(app.navigationBars["Cover"], "Save closes the sheet")
        restart()
        see(app.buttons["Menu for Later"].firstMatch, "the library is open again")
        openCoverSheet(of: "Later")
        XCTAssertEqual(app.switches["Cover"].firstMatch.value as? String, "0", "having no cover was saved")
    }

    func testLongNameAndRename() {
        // A test can only look up labels of up to 128 characters.
        let long = String(repeating: "Long name ", count: 8) + "end"
        startInNotebook(named: long)
        expect("the whole name is kept") { $0.tabs == [long] }
        shoot("long-tab")
        goToLibrary()
        shoot("long-library")
        for (typed, result) in [("", long), ("Short", "Short")] {
            tap("Menu for \(long)")
            press("Rename")
            let alert = app.alerts["Rename"], field = alert.textFields.firstMatch
            guard field.waitForExistence(timeout: 5) else { return XCTFail("the question for the name does not come") }
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: long.count) + typed)
            alert.buttons["Save"].tap()
            gone(alert, "the question closes")
            see(app.buttons["Menu for \(result)"].firstMatch, "the name is right after typing \u{201C}\(typed)\u{201D}")
        }
        tap("Continue with Short")
        waitForEditor()
        expect("the open tab has the new name") { $0.tabs == ["Short"] }
    }
}
