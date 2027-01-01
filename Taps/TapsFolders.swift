import XCTest

/// Folders: making, ready-made sets, folders in folders, colour and icon, names, moving, dragging and the trash.
final class TapsFolders: TapCase {
    private let colours = ["Blue", "Dark blue", "Teal", "Green", "Lime", "Yellow", "Orange", "Red", "Pink", "Purple",
                           "Brown", "Grey"]
    private let icons = ["No icon", "Book", "School", "Maths", "Science", "Globe", "Code", "Law", "Health", "Work",
                         "Money", "Chart", "Home", "Calendar", "Star", "Music", "Art", "Camera", "Travel", "Sport",
                         "Food", "Ideas", "Lock", "Archive"]
    private let sets = [
        ("School", ["Maths", "Science", "Languages", "History", "Art", "Exams"]),
        ("University", ["Lectures", "Readings", "Assignments", "Research", "Lab", "Programming"]),
        ("Work", ["Meetings", "Projects", "Contracts", "Finance", "Ideas", "Archive"]),
        ("Personal", ["Journal", "Home", "Travel", "Recipes", "Fitness", "Private"]),
    ]

    // MARK: Helpers

    /// University (Lectures (Lab book), Biology, Statistics), Personal (Recipes) and notebooks beside them.
    private func startLibrary() {
        startDemo("library", ["-reset", "YES", "-ApplePersistenceIgnoreState", "YES"])
        see(item("University"), "the sample library opens")
    }

    /// Icons can put their own name before the words, so the end of the label counts too.
    private func button(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label ENDSWITH %@", name, ", " + name)).firstMatch
    }

    private func press(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let found = button(name)
        guard found.waitForExistence(timeout: 5) else {
            return XCTFail("there is no button \(name)", file: file, line: line)
        }
        found.tap()
    }

    private func item(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@",
                                         name + ", folder", name + ", notebook")).firstMatch
    }

    private func folder(_ name: String, holding count: String) -> XCUIElement {
        app.buttons["\(name), folder, \(count)"].firstMatch
    }

    private var folders: XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label CONTAINS ', folder, '"))
    }

    /// Lines in the trash are no buttons.
    private func inTrash(_ start: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    private func see(_ element: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 6), what, file: file, line: line)
    }

    private func gone(_ element: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForNonExistence(timeout: 6), what, file: file, line: line)
    }

    private func open(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        guard item(name).waitForExistence(timeout: 6) else {
            return XCTFail("\(name) is not on screen", file: file, line: line)
        }
        item(name).tap()
    }

    private func menu(_ name: String, _ choice: String, file: StaticString = #filePath, line: UInt = #line) {
        tap("Menu for \(name)", file: file, line: line)
        press(choice, file: file, line: line)
    }

    private func openFolderSheet(file: StaticString = #filePath, line: UInt = #line) {
        tap("New", file: file, line: line)
        press("Folder", file: file, line: line)
        see(app.navigationBars["New folder"], "the folder sheet opens", file: file, line: line)
    }

    private func makeFolder(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        openFolderSheet(file: file, line: line)
        write(name, in: app.textFields.firstMatch)
        tap("Create", file: file, line: line)
        gone(app.navigationBars["New folder"], "the folder sheet closes", file: file, line: line)
    }

    /// Replaces what is in the field.
    private func write(_ text: String, in field: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        guard field.waitForExistence(timeout: 5) else {
            return XCTFail("there is no field for the name", file: file, line: line)
        }
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        // An empty field reports its prompt as its value. Deleting does nothing then.
        let old = (field.value as? String) ?? ""
        if !old.isEmpty { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count)) }
        if !text.isEmpty { field.typeText(text) }
    }

    /// Scrolls the sheet until the element can be pressed.
    private func reach(_ element: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<5 where !(element.exists && element.isHittable) { app.swipeUp() }
        XCTAssertTrue(element.exists && element.isHittable, "\(what) can be reached", file: file, line: line)
    }

    private func setButton(_ set: (String, [String])) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(set.0), \(set.1[0])")).firstMatch
    }

    /// A line of the Move sheet, not something of the same name behind it.
    private func place(_ name: String) -> XCUIElement? {
        let bar = app.navigationBars["Move to"]
        guard bar.waitForExistence(timeout: 5) else { return nil }
        let lines = app.buttons.matching(NSPredicate(format: "label == %@ OR label ENDSWITH %@", name, ", " + name))
        // The sheet may still be on its way up.
        for _ in 0..<3 {
            let frame = bar.frame
            for line in lines.allElementsBoundByIndex.reversed() {
                let its = line.frame
                let isInside = its.minX >= frame.minX && its.maxX <= frame.maxX && its.minY >= frame.minY
                if isInside, line.isHittable { return line }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        }
        return nil
    }

    private func move(to name: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let place = place(name) else {
            return XCTFail("the Move sheet does not offer \(name)", file: file, line: line)
        }
        place.tap()
        gone(app.navigationBars["Move to"], "the Move sheet closes", file: file, line: line)
    }

    private func drag(_ source: XCUIElement, onto target: XCUIElement, file: StaticString = #filePath,
                      line: UInt = #line) {
        guard source.waitForExistence(timeout: 6), target.waitForExistence(timeout: 6) else {
            return XCTFail("nothing to drag, or no place to drag it to", file: file, line: line)
        }
        // In a simulator that has just started, the first drag is lost after a press of one second.
        source.press(forDuration: 2.5, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.8)
    }

    // MARK: Making

    func testEveryColourAndIconIsKept() {
        startEmpty()
        openFolderSheet()
        XCTAssertTrue(app.buttons["Blue"].firstMatch.isSelected, "a new folder starts blue")
        XCTAssertTrue(app.buttons["Star"].firstMatch.isSelected, "a new folder starts with a star")
        for name in colours + icons {
            let choice = app.buttons[name].firstMatch
            reach(choice, name)
            choice.tap()
            XCTAssertTrue(choice.isSelected, "\(name) is chosen")
        }
        XCTAssertFalse(app.buttons["Lock"].firstMatch.isSelected, "only one icon is chosen")
        app.buttons["Teal"].firstMatch.tap()
        XCTAssertFalse(app.buttons["Grey"].firstMatch.isSelected, "only one colour is chosen")
        app.buttons["Music"].firstMatch.tap()
        shoot("sheet")
        write("Songs", in: app.textFields.firstMatch)
        tap("Create")
        see(folder("Songs", holding: "0 items"), "the folder is there")

        menu("Songs", "Colour and icon")
        see(app.navigationBars["Edit folder"], "the sheet for an existing folder opens")
        XCTAssertTrue(app.buttons["Teal"].firstMatch.isSelected, "the colour was kept")
        XCTAssertTrue(app.buttons["Music"].firstMatch.isSelected, "the icon was kept")
        app.buttons["Red"].firstMatch.tap()
        tap("Cancel")
        gone(app.navigationBars["Edit folder"], "the sheet closes")
        menu("Songs", "Colour and icon")
        see(app.navigationBars["Edit folder"], "the sheet opens again")
        XCTAssertTrue(app.buttons["Teal"].firstMatch.isSelected, "Cancel changes nothing")
        app.buttons["Purple"].firstMatch.tap()
        write("Tunes", in: app.textFields.firstMatch)
        tap("Save")
        see(item("Tunes"), "the sheet also changes the name")

        restart()
        see(item("Tunes"), "the folder was saved")
        menu("Tunes", "Colour and icon")
        see(app.navigationBars["Edit folder"], "the sheet opens after a restart")
        XCTAssertTrue(app.buttons["Purple"].firstMatch.isSelected, "the new colour was saved")
        XCTAssertTrue(app.buttons["Music"].firstMatch.isSelected, "the icon was saved")
    }

    func testNamesOfNewFolders() {
        startEmpty()
        openFolderSheet()
        write("Never", in: app.textFields.firstMatch)
        tap("Cancel")
        gone(app.navigationBars["New folder"], "the sheet closes")
        XCTAssertEqual(folders.count, 0, "Cancel makes no folder")

        makeFolder("   ")
        see(item("New folder"), "a folder without a name gets one")

        openFolderSheet()
        write("By return\n", in: app.textFields.firstMatch)
        see(item("By return"), "the return key makes the folder")

        let long = "Everything about the history of the natural sciences in northern Europe from 1650 until today"
        makeFolder(long)
        see(item(long), "a long name is kept whole")
        shoot("long-name")
        open(long)
        see(app.staticTexts["This folder is empty."], "the long folder opens")
        XCTAssertTrue(app.buttons["New"].firstMatch.isHittable, "a long title leaves room for New")
        shoot("long-title")
    }

    func testTwoFastTapsMakeOneFolder() {
        startEmpty()
        openFolderSheet()
        write("Once", in: app.textFields.firstMatch)
        app.buttons["Create"].firstMatch.doubleTap()
        gone(app.navigationBars["New folder"], "the sheet closes")
        see(item("Once"), "the folder is there")
        XCTAssertEqual(folders.count, 1, "two fast taps on Create make one folder")

        openFolderSheet()
        reach(setButton(sets[0]), "the set School")
        setButton(sets[0]).doubleTap()
        gone(app.navigationBars["New folder"], "the sheet closes")
        see(item("Maths"), "the set is there")
        XCTAssertEqual(folders.count, 7, "two fast taps on a set add it once")
    }

    func testEverySetAndItsUndo() {
        startEmpty()
        for (i, set) in sets.enumerated() {
            openFolderSheet()
            reach(setButton(set), "the set \(set.0)")
            if i == 0 { shoot("sets") }
            setButton(set).tap()
            see(app.staticTexts["6 folders added"], "a message names the six folders")
            for name in set.1 { see(folder(name, holding: "0 items"), "\(set.0) adds \(name)") }
            XCTAssertEqual(folders.count, 6, "\(set.0) adds six folders")
            if i < sets.count - 1 {
                tap("Undo")
                gone(item(set.1[0]), "undo takes \(set.0) away")
                XCTAssertEqual(folders.count, 0, "undo takes all six away")
            }
        }
        restart()
        see(item("Journal"), "the last set was saved")
        XCTAssertEqual(folders.count, 6, "only the last set was saved")
    }

    // MARK: Folders in folders

    func testInAndOutOfFolders() {
        startLibrary()
        open("University")
        see(app.staticTexts["University"].firstMatch, "the title is the folder")
        open("Lectures")
        see(item("Lab book"), "the inner folder shows what it holds")
        makeFolder("Week 1")
        open("Week 1")
        see(app.staticTexts["This folder is empty."], "a new folder is empty")
        see(app.buttons["University"].firstMatch, "the path shows the outer folder")
        see(app.buttons["Lectures"].firstMatch, "the path shows the folder around this one")
        shoot("path")
        tap("Back")
        see(folder("Week 1", holding: "0 items"), "Back goes up one folder")
        open("Week 1")
        tap("University")
        see(folder("Lectures", holding: "2 items"), "the path goes up two folders, and the new folder counts")
        open("Lectures")
        open("Week 1")

        openFolderSheet()
        reach(setButton(sets[2]), "the set Work")
        setButton(sets[2]).tap()
        see(item("Meetings"), "a set lands in the open folder")
        tap("Undo")
        see(app.staticTexts["This folder is empty."], "undo empties the folder again")
        tap("Back")
        tap("Back")
        tap("Back")
        see(item("Weekly plan"), "Back ends at Documents")
        XCTAssertFalse(app.buttons["Back"].exists, "there is nothing above Documents")
    }

    func testTurningTheIPadKeepsTheSheet() {
        startLibrary()
        open("Personal")
        openFolderSheet()
        write("Turned", in: app.textFields.firstMatch)
        app.buttons["Pink"].firstMatch.tap()
        XCUIDevice.shared.orientation = .landscapeLeft
        see(app.navigationBars["New folder"], "the sheet stays open")
        XCTAssertEqual(app.textFields.firstMatch.value as? String, "Turned", "the name stays")
        reach(app.buttons["Archive"].firstMatch, "the last icon")
        shoot("landscape")
        tap("Create")
        see(item("Turned"), "the folder lands in the open folder")
        XCUIDevice.shared.orientation = .portrait
        see(item("Recipes"), "the folder is still open")
    }

    // MARK: Changing

    func testRenaming() {
        startLibrary()
        let field = app.alerts.textFields.firstMatch
        menu("Personal", "Rename")
        see(app.alerts["Rename"], "the question for a name opens")
        XCTAssertEqual(field.value as? String, "Personal", "it starts with the name")
        write("Nothing", in: field)
        app.alerts.buttons["Cancel"].tap()
        see(item("Personal"), "Cancel keeps the name")

        menu("Personal", "Rename")
        write("", in: field)
        app.alerts.buttons["Save"].tap()
        see(item("Personal"), "an empty name changes nothing")

        // The menu of a long press.
        item("Personal").press(forDuration: 1.2)
        press("Rename")
        write("  Private life ", in: field)
        app.alerts.buttons["Save"].tap()
        see(folder("Private life", holding: "1 item"), "the new name shows without the spaces around it")
        gone(item("Personal"), "the old name is gone")
    }

    // MARK: Moving

    func testMoveSheet() {
        startLibrary()
        menu("University", "Move")
        XCTAssertNotNil(place("Personal"), "other folders are offered")
        XCTAssertNotNil(place("Documents"), "the top level is offered")
        XCTAssertNil(place("University"), "a folder cannot go into itself")
        XCTAssertNil(place("Lectures"), "a folder cannot go into what it holds")
        shoot("move")
        tap("Cancel")
        gone(app.navigationBars["Move to"], "Cancel closes the sheet")

        menu("University", "Move")
        move(to: "Personal")
        see(app.staticTexts["Moved"], "a message says so")
        see(folder("Personal", holding: "2 items"), "the folder moved")
        gone(item("University"), "it is no longer at the top")
        tap("Undo")
        see(folder("University", holding: "3 items"), "undo brings it back with everything in it")
        see(folder("Personal", holding: "1 item"), "undo takes it out again")

        menu("Weekly plan", "Move")
        move(to: "Lectures")
        gone(item("Weekly plan"), "the notebook left the top level")
        open("University")
        see(folder("Lectures", holding: "2 items"), "the notebook is in the inner folder")
        menu("Lectures", "Move")
        move(to: "Documents")
        gone(item("Lectures"), "the inner folder left")
        tap("Back")
        see(folder("Lectures", holding: "2 items"), "it is at the top with what it holds")
    }

    func testDraggingOntoFoldersAndOut() {
        startLibrary()
        drag(item("Weekly plan"), onto: item("University"))
        see(folder("University", holding: "4 items"), "a notebook dropped on a folder goes in")
        gone(item("Weekly plan"), "it left the top level")
        tap("Undo")
        see(item("Weekly plan"), "undo brings it back")

        drag(item("Personal"), onto: item("University"))
        see(folder("University", holding: "4 items"), "a folder goes into a folder")
        shoot("dropped")

        open("University")
        drag(item("Biology"), onto: app.buttons["Back"].firstMatch)
        gone(item("Biology"), "dropped on Back it goes to the folder outside")
        open("Lectures")
        drag(item("Lab book"), onto: app.buttons["University"].firstMatch)
        see(app.staticTexts["This folder is empty."], "dropped on the path it leaves")
        tap("University")
        see(item("Lab book"), "it is in the folder it was dropped on")
        tap("Back")
        see(item("Biology"), "the other one is at the top")
    }

    func testDraggingTheSelection() {
        startLibrary()
        tap("Select")
        item("Journal").tap()
        item("Sketchbook").tap()
        see(app.staticTexts["2 selected"], "two are ticked")
        drag(item("Journal"), onto: item("Personal"))
        see(folder("Personal", holding: "3 items"), "all ticked notebooks go along")
        gone(item("Sketchbook"), "the other ticked one left too")
        XCTAssertFalse(app.buttons["Done"].exists, "select mode ends")
        tap("Undo")
        see(item("Sketchbook"), "one undo brings both back")
        see(item("Journal"), "one undo brings both back")
    }

    // MARK: Trash

    func testFoldersInTheTrash() {
        startLibrary()
        menu("University", "Move to trash")
        see(app.staticTexts["Moved to trash"], "a message says so")
        tap("Undo")
        see(folder("University", holding: "3 items"), "undo brings the folder back full")

        // The inner folder first, then the one around it.
        open("University")
        menu("Lectures", "Move to trash")
        gone(item("Lectures"), "the inner folder is gone")
        tap("Back")
        menu("University", "Move to trash")
        gone(item("University"), "the outer folder is gone")
        press("Trash")
        see(inTrash("University, folder, 2 items"), "the outer folder waits with what it still held")
        see(inTrash("Lectures, folder, 1 item"), "the inner folder waits by itself")
        XCTAssertFalse(inTrash("Biology, notebook").exists, "what a folder holds is not listed by itself")
        shoot("trash")
        tap("Restore Lectures")
        gone(inTrash("Lectures, folder"), "it left the trash")
        tap("Restore University")
        gone(inTrash("University, folder"), "both left the trash")
        press("Documents")
        see(folder("Lectures", holding: "1 item"), "it came back at the top, because its folder was in the trash")
        see(folder("University", holding: "2 items"), "the outer folder came back with its notebooks")

        menu("Lectures", "Move to trash")
        press("Trash")
        tap("Delete Lectures for good")
        see(app.alerts.firstMatch, "deleting for good asks first")
        app.alerts.buttons["Cancel"].tap()
        see(inTrash("Lectures, folder"), "Cancel keeps it")
        tap("Delete Lectures for good")
        app.alerts.buttons["Delete"].tap()
        gone(inTrash("Lectures, folder"), "it is gone for good")
    }

    /// The trash lists the notebook by itself and shows the folder with 0 items, so deleting the folder must not
    /// take the notebook along.
    func testDeletingAFolderLeavesOtherThingsInTheTrash() {
        startLibrary()
        open("Personal")
        menu("Recipes", "Move to trash")
        see(app.staticTexts["This folder is empty."], "the notebook left the folder")
        tap("Back")
        menu("Personal", "Move to trash")
        press("Trash")
        see(inTrash("Personal, folder, 0 items"), "the folder counts as empty")
        see(inTrash("Recipes, notebook"), "the notebook waits by itself")
        shoot("both")
        tap("Delete Personal for good")
        app.alerts.buttons["Delete"].tap()
        gone(inTrash("Personal, folder"), "the folder is gone for good")
        XCTAssertTrue(inTrash("Recipes, notebook").exists, "the notebook still waits in the trash")
    }
}
