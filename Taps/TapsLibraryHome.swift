import XCTest

/// The Documents screen of the library: sidebar, grid and list, sorting, select mode, item menus, the way back.
final class TapsLibraryHome: TapCase {
    private let sidebarButton = "Show or hide the sidebar"
    private let byEdited = ["Weekly plan", "Journal", "QuickNote 22 Dec", "Sketchbook", "Book notes", "Ideas"]

    // MARK: Helpers

    /// The sample library, with default settings.
    private func startLibrary() {
        startDemo("library", ["-reset", "YES", "-ApplePersistenceIgnoreState", "YES"])
        XCTAssertTrue(item("Weekly plan").waitForExistence(timeout: 20), "the library opens")
    }

    /// Icons in a button can put their own name before the words, so the end of the label counts.
    private func buttons(_ name: String) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label ENDSWITH %@", name, ", " + name))
    }

    private func button(_ name: String) -> XCUIElement { buttons(name).firstMatch }

    private func press(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let found = button(name)
        guard found.waitForExistence(timeout: 5) else {
            return XCTFail("there is no button \(name)", file: file, line: line)
        }
        found.tap()
    }

    /// The cover or folder, read as "name, notebook, date".
    private func item(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@",
                                         name + ", notebook", name + ", folder")).firstMatch
    }

    private func pick(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        guard item(name).waitForExistence(timeout: 5) else {
            return XCTFail("\(name) is not on screen", file: file, line: line)
        }
        item(name).tap()
    }

    private func see(_ element: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), what, file: file, line: line)
    }

    private func gone(_ element: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForNonExistence(timeout: 5), what, file: file, line: line)
    }

    private func title(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        see(app.staticTexts[text].firstMatch, "the title says \(text)", file: file, line: line)
    }

    /// In the bar at the bottom. The sidebar has a button "Trash" as well.
    private func bar(_ name: String) -> XCUIElement {
        buttons(name).allElementsBoundByIndex.max { $0.frame.minY < $1.frame.minY } ?? button(name)
    }

    private func openMenu(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        tap("Menu for \(name)", file: file, line: line)
        see(button("Rename"), "the menu of \(name) opens", file: file, line: line)
    }

    private func rename(_ name: String, to new: String, save: Bool = true) {
        openMenu(name)
        press("Rename")
        let alert = app.alerts["Rename"], field = alert.textFields.firstMatch
        guard field.waitForExistence(timeout: 5) else { return XCTFail("the question for the name does not come") }
        XCTAssertEqual(field.value as? String, name, "the old name is filled in")
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: name.count) + new)
        alert.buttons[save ? "Save" : "Cancel"].tap()
        gone(alert, "the question closes")
    }

    private func sort(from old: String, by new: String) {
        tap("Sort by \(old)")
        press(new)
        see(app.buttons["Sort by \(new)"].firstMatch, "the button names the order")
    }

    /// Checks the order from top to bottom, in the list.
    private func checkOrder(_ names: [String], file: StaticString = #filePath, line: UInt = #line) {
        let found = names.map { (name: $0, y: item($0).exists ? item($0).frame.midY : -1) }
        XCTAssertFalse(found.contains { $0.y < 0 }, "everything is in the list", file: file, line: line)
        XCTAssertEqual(found.sorted { $0.y < $1.y }.map(\.name), names, file: file, line: line)
    }

    // MARK: Sidebar

    func testSidebarOpensEveryTab() {
        startLibrary()
        XCTAssertTrue(button("Documents").isSelected, "Documents is marked")
        shoot("grid")
        press("Favourites")
        title("Favourites")
        XCTAssertTrue(button("Favourites").isSelected)
        XCTAssertFalse(button("Documents").isSelected)
        see(item("Biology"), "a favourite inside a folder is listed")
        XCTAssertTrue(item("Weekly plan").exists)
        gone(item("Journal"), "only favourites are listed")
        press("Trash")
        title("Trash")
        see(app.buttons["Restore Old notes"], "the trash lists what is in it")
        see(button("Empty trash"), "the trash can be emptied")
        press("Settings")
        title("Settings")
        gone(button("Empty trash"), "the button belongs to the trash")
        press("Search")
        see(app.textFields.firstMatch, "the search field shows")
        press("Documents")
        title("Documents")
        see(item("Journal"), "all notebooks are back")
        XCTAssertFalse(item("Old notes").exists, "the trash is not mixed in")
    }

    func testSidebarAndViewAreRemembered() {
        startEmpty()
        tap(sidebarButton)
        gone(button("Settings"), "the sidebar hides")
        tap("List")
        XCTAssertTrue(app.buttons["List"].isSelected)
        XCTAssertFalse(app.buttons["Grid"].isSelected)
        sort(from: "Last edited", by: "Name")
        shoot("no-sidebar")
        restart()
        see(app.buttons["Sort by Name"].firstMatch, "the order is remembered")
        XCTAssertTrue(app.buttons["List"].isSelected, "the list is remembered")
        XCTAssertFalse(button("Settings").exists, "the sidebar stays hidden")
        tap(sidebarButton)
        see(button("Settings"), "the sidebar comes back")
        // The button moves along with the sidebar, so a quick second tap may miss it. Nothing may get stuck.
        app.buttons[sidebarButton].firstMatch.doubleTap()
        sleep(1)
        let wasOpen = button("Settings").exists
        tap(sidebarButton)
        if wasOpen { gone(button("Settings"), "the sidebar still hides") } else { see(button("Settings"), "the sidebar still comes back") }
    }

    func testSidebarInsideAFolder() {
        startLibrary()
        pick("University")
        title("University")
        XCTAssertTrue(button("Settings").exists)
        tap(sidebarButton)
        gone(button("Settings"), "the sidebar hides inside a folder")
        tap(sidebarButton)
        see(button("Settings"), "and comes back")
        tap("Back")
        title("Documents")
    }

    /// What moves into the place of something that has gone takes the taps there.
    func testTapWhereSomethingWasRemoved() {
        startLibrary()
        tap("Menu for Personal")
        press("Move to trash")
        gone(item("Personal"), "the folder is in the trash")
        sleep(1)
        pick("University")
        title("University")
        shoot("opened-after-removing")
    }

    func testFilter() {
        startLibrary()
        func show(_ name: String, from label: String) {
            tap(label)
            press(name)
        }
        show("Folders", from: "Sort by Last edited")
        gone(item("Journal"), "notebooks are left out")
        XCTAssertTrue(item("University").exists)
        shoot("only-folders")
        show("Locked", from: "Sort by Last edited, showing Folders")
        see(item("Journal"), "the locked notebook is there")
        XCTAssertFalse(item("Sketchbook").exists)
        // Not opened, because the iPad asks for its passcode then.
        shoot("only-locked")
        show("Everything", from: "Sort by Last edited, showing Locked")
        see(item("University"), "everything is back")
        show("Notebooks", from: "Sort by Last edited")
        gone(item("University"), "folders are left out")
        pick("Weekly plan")
        waitForEditor()
        tap("Library")
        press("Trash")
        press("Documents")
        see(item("University"), "another tab ends the filter")
        pick("Personal")
        show("Locked", from: "Sort by Last edited")
        see(button("Show everything"), "an empty answer has a way out")
        press("Show everything")
        see(item("Recipes"), "the folder is not empty")
    }

    func testShareFromTheMenu() {
        startLibrary()
        openMenu("Sketchbook")
        press("Share")
        see(button("Share PDF"), "the choice between PDF and pictures opens")
        shoot("share")
        app.navigationBars["Share"].buttons["Cancel"].tap()
        gone(button("Share PDF"), "cancel closes it")
        XCTAssertFalse(probe.exists, "the notebook itself stays closed")
    }

    // MARK: Items

    func testListAndSorting() {
        startLibrary()
        tap("List")
        XCTAssertTrue(app.buttons["List"].isSelected)
        checkOrder(["Personal", "University"] + byEdited)
        shoot("list")
        sort(from: "Last edited", by: "Name")
        checkOrder(["Personal", "University", "Book notes", "Ideas", "Journal", "QuickNote 22 Dec", "Sketchbook", "Weekly plan"])
        sort(from: "Name", by: "Date made")
        checkOrder(["Personal", "University"] + byEdited.reversed())
        tap("Grid")
        XCTAssertTrue(app.buttons["Grid"].isSelected)
        pick("Sketchbook")
        waitForEditor()
        expect("the notebook opens") { $0.tabs == ["Sketchbook"] }
    }

    func testFolders() {
        startLibrary()
        XCTAssertTrue(item("University").label.hasSuffix("3 items"), item("University").label)
        pick("University")
        title("University")
        XCTAssertTrue(item("Lectures").label.hasSuffix("1 item"), item("Lectures").label)
        pick("Lectures")
        title("Lectures")
        see(item("Lab book"), "the folder shows what is in it")
        shoot("nested")
        press("University")
        title("University")
        see(item("Biology"), "the path leads to the outer folder")
        tap("Back")
        title("Documents")
        pick("Personal")
        openMenu("Recipes")
        press("Move to trash")
        see(app.staticTexts["This folder is empty."], "an empty folder says so")
        shoot("empty-folder")
        tap("Undo")
        see(item("Recipes"), "undo brings it back")
        press("Documents")
        see(item("Weekly plan"), "the sidebar leads out of a folder")
    }

    /// The second tap must not open what appears under the finger.
    func testTwoQuickTapsOnAFolder() {
        startLibrary()
        item("University").doubleTap()
        XCTAssertFalse(probe.waitForExistence(timeout: 3), "no notebook opens by accident")
        XCTAssertTrue(app.staticTexts["University"].exists, "only the folder opens")
        shoot("after")
    }

    func testItemMenu() {
        startLibrary()
        rename("Ideas", to: "", save: true)
        see(item("Ideas"), "an empty name changes nothing")
        rename("Ideas", to: "Other", save: false)
        see(item("Ideas"), "cancel changes nothing")
        let long = "A very long name for a notebook that goes on and on past the end of the line"
        rename("Ideas", to: long)
        see(item(long), "the new name shows")
        shoot("long-name")

        openMenu("Sketchbook")
        press("Favourite")
        let starred = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sketchbook, notebook, favourite")).firstMatch
        see(starred, "the star is on")
        openMenu("Sketchbook")
        press("Remove favourite")
        gone(starred, "the star is off")
        openMenu("Sketchbook")
        press("Duplicate")
        see(item("Sketchbook copy"), "the copy shows")
        tap("Undo")
        gone(item("Sketchbook copy"), "undo takes the copy away")
        XCTAssertTrue(item("Sketchbook").exists, "the original stays")
    }

    func testItemMenuSheets() {
        startLibrary()
        item("Sketchbook").press(forDuration: 1.2)
        see(button("Cover"), "a long press opens the same menu")
        shoot("long-press")
        press("Cover")
        see(app.navigationBars["Cover"], "the covers open")
        app.navigationBars["Cover"].buttons["Cancel"].tap()
        gone(app.navigationBars["Cover"], "cancel closes them")
        openMenu("Personal")
        XCTAssertFalse(button("Duplicate").exists, "a folder cannot be duplicated")
        press("Colour and icon")
        see(app.navigationBars["Edit folder"], "the folder can be changed")
        app.navigationBars["Edit folder"].buttons["Cancel"].tap()
        gone(app.navigationBars["Edit folder"], "cancel closes it")
        // The simulator has no passcode.
        openMenu("Sketchbook")
        press("Lock")
        let question = app.alerts.buttons["Lock"].firstMatch
        see(question, "locking asks first")
        question.tap()
        let alert = app.alerts["This iPad has no passcode"]
        if alert.waitForExistence(timeout: 4) {
            alert.buttons["OK"].tap()
            XCTAssertFalse(item("Sketchbook").label.contains("locked"), "nothing is locked")
        } else {
            XCTAssertTrue(item("Sketchbook").label.contains("locked"), "this simulator can lock")
            // Taking the lock off would ask for a passcode.
            return
        }
        openMenu("Journal")
        press("Remove lock")
        see(app.staticTexts["Lock removed"], "the app says that the lock is gone")
        XCTAssertFalse(item("Journal").label.contains("locked"))
    }

    /// Choosing the place where it is already closes the sheet and does nothing.
    func testMoveDoesNotOfferTheSamePlace() {
        startLibrary()
        openMenu("Sketchbook")
        press("Move")
        let sheet = app.navigationBars["Move to"]
        see(sheet, "the folders to move to open")
        see(button("Personal"), "folders are offered")
        shoot("move")
        let here = app.buttons.matching(NSPredicate(format: "label == %@ OR label ENDSWITH %@", "Documents", ", Documents"))
            .allElementsBoundByIndex.filter { $0.isHittable && $0.isEnabled }
        XCTAssertTrue(here.isEmpty, "Documents is offered, although the notebook is there already")
        sheet.buttons["Cancel"].tap()
        gone(sheet, "cancel closes the sheet")
        see(item("Sketchbook"), "nothing moved")
    }

    // MARK: Select mode

    func testSelecting() {
        startLibrary()
        tap("Select")
        title("Select")
        XCTAssertFalse(app.buttons["New"].exists, "nothing new while selecting")
        for name in ["Favourite", "Move", "Duplicate", "Trash"] {
            XCTAssertFalse(bar(name).isEnabled, "\(name) is off without a selection")
        }
        pick("Journal")
        title("1 selected")
        XCTAssertTrue(item("Journal").isSelected)
        pick("Personal")
        title("2 selected")
        shoot("two-selected")
        pick("Journal")
        title("1 selected")
        XCTAssertFalse(bar("Favourite").isEnabled, "a folder cannot be a favourite")
        XCTAssertFalse(bar("Duplicate").isEnabled, "a folder cannot be duplicated")
        XCTAssertTrue(bar("Move").isEnabled)
        XCUIDevice.shared.orientation = .landscapeLeft
        title("1 selected")
        shoot("landscape")
        XCUIDevice.shared.orientation = .portrait
        tap("Select all")
        title("8 selected")
        tap("Select none")
        title("Select")
        tap("Done")
        title("Documents")
        see(app.buttons["New"].firstMatch, "the usual buttons are back")
        tap("Select")
        press("Favourites")
        press("Documents")
        see(app.buttons["New"].firstMatch, "another tab ends selecting")
    }

    func testSelectionBar() {
        startLibrary()
        func select() {
            tap("Select")
            pick("Weekly plan")
            pick("Sketchbook")
            title("2 selected")
        }
        select()
        bar("Duplicate").tap()
        see(item("Sketchbook copy"), "both are copied")
        XCTAssertTrue(item("Weekly plan copy").exists)
        tap("Undo")
        gone(item("Weekly plan copy"), "undo takes both copies away")
        gone(item("Sketchbook copy"), "undo takes both copies away")
        select()
        bar("Trash").tap()
        see(app.staticTexts["2 moved to trash"], "the message counts them")
        gone(item("Sketchbook"), "they are gone")
        tap("Undo")
        see(item("Sketchbook"), "undo brings them back")
        select()
        bar("Move").tap()
        see(app.navigationBars["Move to"], "the folders open")
        press("Personal")
        gone(item("Sketchbook"), "they left this place")
        XCTAssertTrue(item("Personal").label.hasSuffix("3 items"), item("Personal").label)
        tap("Undo")
        see(item("Weekly plan"), "undo brings them back")
        select()
        bar("Favourite").tap()
        press("Favourites")
        see(item("Sketchbook"), "one that was not a favourite makes all of them favourites")
        XCTAssertTrue(item("Weekly plan").exists)
    }

    // MARK: Way back, nothing there

    func testContinue() {
        startInNotebook()
        tap("Library")
        see(app.buttons["Continue with Taps"], "the open notebook is offered")
        shoot("continue")
        tap("Continue with Taps")
        waitForEditor()
        expect("the same notebook is open") { $0.tabs == ["Taps"] }
        tap("Library")
        rename("Taps", to: "Physics")
        see(app.buttons["Continue with Physics"], "the button has the new name")
        restart()
        see(app.buttons["Continue with Physics"], "still offered after a restart")
        openMenu("Physics")
        press("Move to trash")
        gone(app.buttons["Continue with Physics"], "a notebook in the trash is not offered")
        see(app.staticTexts["Welcome to Inkwell. Your notebooks will live here."], "nothing is left")
        tap("Undo")
        see(item("Physics"), "undo brings it back")
    }

    func testNothingThere() {
        startEmpty()
        see(app.staticTexts["Welcome to Inkwell. Your notebooks will live here."], "the welcome shows")
        XCTAssertFalse(app.buttons["Select"].isEnabled, "there is nothing to select")
        shoot("welcome")
        tap("New notebook")
        let sheet = app.navigationBars["New notebook"]
        see(sheet, "a notebook can be made here")
        sheet.buttons["Cancel"].tap()
        gone(sheet, "cancel closes it")
        see(app.staticTexts["Welcome to Inkwell. Your notebooks will live here."], "nothing was made")
        press("Favourites")
        see(app.staticTexts["Notebooks you mark as favourites show up here."], "Favourites explains itself")
        XCTAssertFalse(app.buttons["New notebook"].exists)
        press("Trash")
        see(app.staticTexts["The trash is empty."], "the trash says so")
        XCTAssertFalse(button("Empty trash").exists)
    }
}
