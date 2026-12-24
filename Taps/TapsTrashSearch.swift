import XCTest

/// Trash, search, favourites, renaming, duplicating, and the messages at the bottom of the library.
final class TapsTrashSearch: TapCase {
    private let emptyTrash = "The trash is empty."

    // MARK: Helpers

    /// The sample library, with default settings.
    private func startLibrary() {
        startDemo("library", ["-reset", "YES", "-ApplePersistenceIgnoreState", "YES"])
        see(item("Weekly plan"), "the library opens", within: 20)
    }

    /// Icons in a button can put their own name before the words, so the end of the label counts.
    private func buttons(_ name: String) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label ENDSWITH %@", name, ", " + name))
    }

    private func press(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let found = buttons(name).firstMatch
        guard found.waitForExistence(timeout: 5) else {
            return XCTFail("there is no button \(name)", file: file, line: line)
        }
        found.tap()
    }

    /// In the bar at the bottom. The sidebar has a button "Trash" as well.
    private func pressInBar(_ name: String) {
        see(buttons(name).firstMatch, "the bar has \(name)")
        buttons(name).allElementsBoundByIndex.max { $0.frame.minY < $1.frame.minY }?.tap()
    }

    /// The cover, folder or row, read as "name, notebook, date".
    private func item(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@",
                                                            name + ", notebook", name + ", folder")).firstMatch
    }

    private func text(_ words: String) -> XCUIElement { app.staticTexts[words].firstMatch }

    private func see(_ element: XCUIElement, _ what: String, within seconds: Double = 5,
                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: seconds), what, file: file, line: line)
    }

    private func gone(_ element: XCUIElement, _ what: String, within seconds: Double = 5,
                      file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForNonExistence(timeout: seconds), what, file: file, line: line)
    }

    private func pick(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        guard item(name).waitForExistence(timeout: 5) else {
            return XCTFail("\(name) is not on screen", file: file, line: line)
        }
        item(name).tap()
    }

    private func menu(_ name: String, _ choice: String, file: StaticString = #filePath, line: UInt = #line) {
        tap("Menu for \(name)", file: file, line: line)
        press(choice, file: file, line: line)
    }

    /// Answers a question whose title is known.
    private func answer(_ title: String, _ choice: String, file: StaticString = #filePath, line: UInt = #line) {
        let alert = app.alerts[title]
        guard alert.waitForExistence(timeout: 5) else {
            return XCTFail("the question \(title) does not come", file: file, line: line)
        }
        XCTAssertTrue(alert.staticTexts["This cannot be undone."].exists, "it says what is at stake", file: file, line: line)
        alert.buttons[choice].tap()
        gone(alert, "the question closes", file: file, line: line)
    }

    private func rename(_ name: String, to new: String, save: Bool = true) {
        menu(name, "Rename")
        let alert = app.alerts["Rename"], field = alert.textFields.firstMatch
        guard field.waitForExistence(timeout: 5) else { return XCTFail("the question for the name does not come") }
        XCTAssertEqual(field.value as? String, name, "the old name is filled in")
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: name.count) + new)
        alert.buttons[save ? "Save" : "Cancel"].tap()
        gone(alert, "the question closes")
    }

    // MARK: Trash

    func testUndoTrash() {
        startLibrary()
        menu("Ideas", "Move to trash")
        see(text("Moved to trash"), "a message says so")
        gone(item("Ideas"), "it leaves the library")
        shoot("undo")
        press("Undo")
        see(item("Ideas"), "it is back")
        gone(text("Moved to trash"), "the message closes")

        // Undo belongs to the last one only.
        menu("Sketchbook", "Move to trash")
        gone(item("Sketchbook"), "the first one goes")
        menu("Book notes", "Move to trash")
        gone(item("Book notes"), "the second one goes")
        press("Undo")
        see(item("Book notes"), "the last one is back")
        XCTAssertFalse(item("Sketchbook").exists, "the one before stays in the trash")
        press("Trash")
        see(app.buttons["Restore Sketchbook"], "the trash has the first one")
        XCTAssertFalse(app.buttons["Restore Book notes"].exists)
        XCTAssertFalse(app.buttons["Restore Ideas"].exists)
    }

    func testRestoreAndDeleteOne() {
        startLibrary()
        press("Trash")
        see(item("Old notes"), "the trash lists it")
        tap("Delete Old notes for good")
        shoot("question")
        answer("Delete \u{201C}Old notes\u{201D} for good?", "Cancel")
        XCTAssertTrue(item("Old notes").exists, "cancelling keeps it")
        tap("Restore Old notes")
        see(text("Restored"), "a message says so")
        see(text(emptyTrash), "the trash is empty")
        XCTAssertFalse(buttons("Empty trash").firstMatch.exists, "nothing to empty")
        press("Documents")
        menu("Old notes", "Move to trash")
        gone(item("Old notes"), "it goes again")
        press("Trash")
        tap("Delete Old notes for good")
        answer("Delete \u{201C}Old notes\u{201D} for good?", "Delete")
        see(text(emptyTrash), "it is gone")
        XCTAssertFalse(buttons("Undo").firstMatch.exists, "nothing is offered that cannot work any more")
        press("Documents")
        see(item("Ideas"), "the others are there")
        XCTAssertFalse(item("Old notes").exists)
    }

    func testEmptyTrashWithFolder() {
        startLibrary()
        menu("University", "Move to trash")
        gone(item("University"), "the folder goes")
        press("Favourites")
        see(item("Weekly plan"), "other favourites stay")
        XCTAssertFalse(item("Biology").exists, "a favourite in a trashed folder is not listed")
        press("Trash")
        see(item("University"), "the trash lists the folder")
        XCTAssertFalse(item("Statistics").exists, "but not what is in it")
        XCTAssertTrue(item("University").label.hasSuffix("3 items"), item("University").label)
        shoot("trash")
        press("Empty trash")
        answer("Delete everything in the trash?", "Cancel")
        XCTAssertTrue(item("University").exists && item("Old notes").exists, "cancelling keeps everything")
        press("Empty trash")
        answer("Delete everything in the trash?", "Empty trash")
        see(text(emptyTrash), "everything is gone")
        press("Documents")
        see(item("Personal"), "the other folder is there")
        XCTAssertFalse(item("University").exists)
    }

    /// Something from a folder that is in the trash itself comes back at the top level.
    func testRestoreWithoutItsFolder() {
        startLibrary()
        pick("University")
        menu("Biology", "Move to trash")
        gone(item("Biology"), "it leaves the folder")
        tap("Back")
        menu("University", "Move to trash")
        gone(item("University"), "the folder goes")
        press("Trash")
        tap("Restore Biology")
        gone(app.buttons["Restore Biology"], "it leaves the trash")
        press("Documents")
        see(item("Biology"), "it is at the top level")
        press("Trash")
        tap("Restore University")
        press("Documents")
        pick("University")
        see(item("Statistics"), "the folder came back with its content")
        see(item("Lectures"), "and with the folder in it")
    }

    func testOpenNotebookInTrash() {
        startInNotebook(named: "Diary")
        draw(from: (0.2, 0.3), to: (0.7, 0.32))
        expect("one stroke is on the page") { $0.strokes == 1 }
        tap("Library")
        see(app.buttons["Continue with Diary"], "the way back is offered")
        menu("Diary", "Move to trash")
        gone(app.buttons["Continue with Diary"], "the tab closes")
        see(text("Welcome to Inkwell. Your notebooks will live here."), "the library is empty")
        restart()
        see(buttons("Trash").firstMatch, "the library opens", within: 20)
        XCTAssertFalse(probe.exists, "a notebook in the trash does not open again")
        press("Trash")
        tap("Restore Diary")
        press("Documents")
        rename("Diary", to: "Journal")
        see(item("Journal"), "it has the new name")
        restart()
        pick("Journal")
        waitForEditor()
        expect("the ink and the name are still there") { $0.strokes == 1 && $0.tabs == ["Journal"] }
    }

    // MARK: Search

    func testSearch() {
        startLibrary()
        press("Search")
        see(app.keyboards.firstMatch, "typing can start at once")
        let field = app.textFields.firstMatch
        field.typeText("NOTES")
        see(item("Book notes"), "capitals do not matter")
        XCTAssertFalse(item("Old notes").exists, "the trash is not searched")
        XCTAssertFalse(item("Ideas").exists)
        field.typeText(" boo")
        see(item("Book notes"), "words count in any order")
        shoot("search")
        field.typeText(" zzz")
        see(text("Nothing has this name."), "it says that nothing was found")
        tap("Clear")
        gone(text("Nothing has this name."), "clearing starts over")
        gone(app.buttons["Clear"], "nothing is left to clear")
        field.tap()
        field.typeText("   ")
        XCTAssertFalse(text("Nothing has this name.").exists, "spaces find nothing and complain about nothing")
        tap("Clear")
        field.tap()
        field.typeText("lab")
        see(item("Lab book"), "a notebook two folders down is found")
        pick("Lab book")
        waitForEditor()
        expect("the found notebook opens") { $0.tabs == ["Lab book"] && $0.strokes == 6 }
        tap("Library")
        see(item("Lab book"), "the result is still there")
        XCTAssertFalse(app.keyboards.firstMatch.waitForExistence(timeout: 2), "no keyboard over the results")
        shoot("back-at-search")
        tap("Clear")
        field.tap()
        field.typeText("lect")
        pick("Lectures")
        see(app.buttons["Back"], "the folder opens")
        see(item("Lab book"), "with its content")
    }

    // MARK: Favourites, names, copies

    func testFavourites() {
        startLibrary()
        menu("Ideas", "Favourite")
        press("Favourites")
        see(item("Ideas"), "it is listed")
        XCTAssertTrue(item("Ideas").label.contains("favourite"), item("Ideas").label)
        for name in ["Ideas", "Biology", "Weekly plan"] {
            menu(name, "Remove favourite")
            gone(item(name), "\(name) is not listed any more")
        }
        see(text("Notebooks you mark as favourites show up here."), "the empty page explains itself")
        XCTAssertFalse(buttons("New notebook").firstMatch.exists)
        press("Documents")
        see(item("Ideas"), "it is still in the library")
        XCTAssertFalse(item("Ideas").label.contains("favourite"))
    }

    func testRename() {
        startLibrary()
        rename("Ideas", to: "Wrong", save: false)
        XCTAssertTrue(item("Ideas").exists, "cancelling changes nothing")
        rename("Ideas", to: "")
        XCTAssertTrue(item("Ideas").exists, "an empty name is not taken")
        rename("Personal", to: "  Home  ")
        see(item("Home"), "a folder is renamed, without spaces around the name")
        pick("Ideas")
        waitForEditor()
        tap("Library")
        rename("Ideas", to: "Plans")
        tap("Continue with Plans")
        waitForEditor()
        expect("the open tab has the new name") { $0.tabs == ["Plans"] }
        tap("Library")
        let long = Array(repeating: "Very long name", count: 6).joined(separator: " ")
        rename("Plans", to: long)
        see(item(long), "a very long name is taken")
        shoot("long-name")
        XCTAssertTrue(app.buttons["Menu for \(long)"].isHittable, "its menu can still be opened")
    }

    func testDuplicate() {
        startLibrary()
        menu("Ideas", "Duplicate")
        see(text("Duplicated"), "a message says so")
        see(item("Ideas copy"), "the copy is there")
        press("Undo")
        gone(item("Ideas copy"), "the copy is gone")
        XCTAssertTrue(item("Ideas").exists, "the original stays")
        menu("Ideas", "Duplicate")
        pick("Ideas copy")
        waitForEditor()
        expect("the copy has the same ink") { $0.strokes == 6 && $0.tabs == ["Ideas copy"] }
        draw(from: (0.2, 0.7), to: (0.7, 0.72))
        expect("something is written in the copy") { $0.strokes == 7 }
        tap("Library")
        see(item("Ideas copy"), "the copy is still there")
        XCTAssertFalse(text("Duplicated").exists, "undo cannot take away what was written since")
        pick("Ideas")
        expect("the original did not change") { $0.strokes == 6 && $0.tabs.count == 2 }
    }

    // MARK: Messages

    func testMessagesForSeveral() {
        startLibrary()
        press("Select")
        pick("Ideas")
        pick("Personal")
        see(text("2 selected"), "two are selected")
        pressInBar("Trash")
        see(text("2 moved to trash"), "the message counts")
        gone(item("Personal"), "both are gone")
        press("Undo")
        see(item("Personal"), "the folder is back")
        see(item("Ideas"), "the notebook is back")
        pick("Personal")
        see(item("Recipes"), "with its content")
        tap("Back")
        menu("Ideas", "Move")
        see(app.navigationBars["Move to"], "the places are listed")
        press("Personal")
        see(text("Moved"), "a message says so")
        gone(item("Ideas"), "it left this place")
        press("Undo")
        see(item("Ideas"), "it is back")
    }

    /// Without the longer time for tests. Each message gets its own five seconds.
    func testMessagesGoAway() {
        app.launchArguments = ["-demo", "library", "-reset", "YES", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        see(item("Ideas"), "the library opens", within: 20)
        menu("Ideas", "Move to trash")
        see(text("Moved to trash"), "the first message")
        menu("Sketchbook", "Duplicate")
        see(text("Duplicated"), "the second one takes its place")
        XCTAssertFalse(text("Moved to trash").exists, "one message at a time")
        gone(text("Duplicated"), "it goes by itself", within: 9)
        XCTAssertFalse(buttons("Undo").firstMatch.exists)
        XCTAssertTrue(item("Sketchbook copy").exists, "the copy stays")
    }
}
