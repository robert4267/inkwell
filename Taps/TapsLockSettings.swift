import XCTest

/// The settings of the library with their file pickers, and the lock of notebooks.
final class TapsLockSettings: TapCase {
    // MARK: Helpers

    /// A text on screen that holds `part`. Long texts cannot be found by their whole label.
    private func text(_ part: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    private func see(_ part: String, within seconds: Double = 5, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(text(part).waitForExistence(timeout: seconds), "\u{201C}\(part)\u{201D} is not on screen",
                      file: file, line: line)
    }

    /// A notebook in the grid, as VoiceOver reads it.
    private func notebook(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(name), notebook")).firstMatch
    }

    private func isLocked(_ name: String) -> Bool { notebook(name).label.contains(", locked") }

    private func menu(_ name: String, _ item: String, file: StaticString = #filePath, line: UInt = #line) {
        tap("Menu for \(name)", file: file, line: line)
        tap(item, file: file, line: line)
    }

    /// The restore button is the first with this name, the GoodNotes button the second.
    private func chooseFile(_ index: Int, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[index == 0 ? "Choose a backup file" : "Choose a GoodNotes file"].firstMatch
        guard button.waitForExistence(timeout: 5) else {
            return XCTFail("there is no button to choose file \(index)", file: file, line: line)
        }
        button.tap()
    }

    /// Closes the file picker of iPadOS.
    private func cancelPicker(_ what: String, within seconds: Double = 20, file: StaticString = #filePath, line: UInt = #line) {
        let cancel = app.buttons["Cancel"].firstMatch
        guard cancel.waitForExistence(timeout: seconds) else {
            printScreen()
            return XCTFail("no file picker opened for \(what)", file: file, line: line)
        }
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 8), "the picker stays for \(what)", file: file, line: line)
        XCTAssertFalse(app.alerts.firstMatch.exists, "cancelling is not a problem", file: file, line: line)
    }

    private var dailySwitch: XCUIElement { app.switches["Daily backup"].firstMatch }

    private func expectSwitch(_ value: String, file: StaticString = #filePath, line: UInt = #line) {
        let isRight = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@ AND enabled == true", value),
                                                object: dailySwitch)
        XCTAssertEqual(XCTWaiter().wait(for: [isRight], timeout: 5), .completed, "the switch is not at \(value)",
                       file: file, line: line)
    }

    /// Without a passcode the app must refuse to lock. Skips when this simulator has one after all.
    private func refuseLock(_ name: String) throws {
        menu(name, "Lock")
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "the first lock explains itself or says why not")
        shoot("lock-answer")
        guard app.alerts["This iPad has no passcode"].exists else {
            app.alerts.buttons["Cancel"].firstMatch.tap()
            XCTAssertFalse(isLocked(name), "cancelling locks nothing")
            throw XCTSkip("This simulator can ask for a passcode, so the way without one cannot be tested.")
        }
        XCTAssertTrue(text("Set one in the Settings app of the iPad first.").exists)
        app.alerts.buttons["OK"].firstMatch.tap()
        XCTAssertFalse(isLocked(name), "a refused lock leaves the notebook open")
    }

    // MARK: Settings

    func testTextsAndTurning() {
        startDemo("library-settings")
        see("Back up everything now", within: 20)
        for part in ["Restore from a backup", "Keeps the last 5 daily copies on the iPad", "Also keep a copy in another folder",
                     "Import a GoodNotes file", "Notebook lock", "Backup files are not locked.", "What is new", "Version "] {
            see(part)
        }
        for name in ["Back up", "Choose folder"] {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.isEnabled, "\(name) is off")
            XCTAssertGreaterThanOrEqual(button.frame.height, 43.5, "\(name) is too small")
        }
        XCTAssertFalse(app.buttons["Stop these copies"].exists, "there are no copies to stop yet")
        shoot("settings")
        XCUIDevice.shared.orientation = .landscapeLeft
        see("Back up everything now")
        XCTAssertTrue(app.buttons["Back up"].firstMatch.isHittable)
        shoot("settings-landscape")
    }

    func testDailySwitchIsKept() {
        startEmpty()
        tap("Settings")
        expectSwitch("1")
        dailySwitch.tap()
        expectSwitch("0")
        dailySwitch.tap()
        expectSwitch("1")
        dailySwitch.tap()
        expectSwitch("0")
        restart()
        tap("Settings")
        expectSwitch("0")
    }

    /// The day's backup is made on leaving the app. The open settings must show it on coming back.
    func testDailyBackupDateIsFresh() throws {
        startInNotebook()
        draw(from: (0.2, 0.3), to: (0.7, 0.32))
        tap("Library")
        tap("Settings")
        see("Daily backup")
        guard text("None has been made yet.").waitForExistence(timeout: 3) else {
            throw XCTSkip("A backup was made before the app was left.")
        }
        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()
        see("The last one was made on", within: 8)
        shoot("after-return")
        tap("Documents")
        tap("Settings")
        see("The last one was made on")
    }

    func testPickersCanBeCancelled() {
        startEmpty()
        tap("Settings")
        chooseFile(0)
        // The picker is a program of its own, and a new simulator needs long to start it.
        cancelPicker("restoring", within: 60)
        chooseFile(1)
        cancelPicker("GoodNotes")
        tap("Choose folder")
        cancelPicker("the other folder")
        XCTAssertTrue(app.buttons["Choose folder"].exists, "no folder was chosen")
        XCTAssertFalse(app.buttons["Stop these copies"].exists)
        // Two quick taps make one backup.
        app.buttons["Back up"].firstMatch.doubleTap()
        cancelPicker("the backup")
        XCTAssertFalse(text("Backup saved").exists, "nothing was saved")
        XCTAssertTrue(app.buttons["Back up"].firstMatch.isEnabled, "another backup can be made")
        tap("Back up")
        cancelPicker("the second backup")
    }

    // MARK: A whole round

    /// Picks the backup made in this test. Skips where the picker of iPadOS cannot be driven.
    private func pickBackup() throws {
        let file = app.cells.matching(NSPredicate(format: "label BEGINSWITH 'Inkwell 20'")).firstMatch
        if !file.waitForExistence(timeout: 15) {
            for place in ["Browse", "On My iPad"] {
                let button = app.descendants(matching: .any)[place].firstMatch
                if button.exists, button.isHittable { button.tap() }
            }
        }
        guard file.waitForExistence(timeout: 8) else {
            printScreen()
            shoot("picker")
            throw XCTSkip("The file was not found in the picker of iPadOS.")
        }
        file.tap()
        let open = app.buttons["Open"].firstMatch
        if open.waitForExistence(timeout: 2), open.isEnabled { open.tap() }
    }

    func testBackupBringsBackADeletedNotebook() throws {
        startInNotebook(named: "Precious")
        draw(from: (0.2, 0.3), to: (0.7, 0.32))
        expect("one stroke is on the page") { $0.strokes == 1 }
        tap("Library")
        tap("Settings")
        tap("Back up")
        let place = app.descendants(matching: .any)["On My iPad"].firstMatch
        if place.waitForExistence(timeout: 15), place.isHittable { place.tap() }
        shoot("save-backup")
        guard let save = ["Move", "Save"].map({ app.buttons[$0].firstMatch }).first(where: { $0.exists && $0.isEnabled })
        else {
            printScreen()
            throw XCTSkip("The picker of iPadOS offers no way to save here.")
        }
        save.tap()
        see("Backup saved", within: 10)

        // A backup is no GoodNotes file, and the message says so.
        chooseFile(1)
        try pickBackup()
        see("This GoodNotes file could not be read.", within: 10)
        app.alerts.buttons["OK"].firstMatch.tap()

        chooseFile(0)
        try pickBackup()
        see("Everything in this backup is here already", within: 10)

        tap("Documents")
        menu("Precious", "Move to trash")
        tap("Trash")
        tap("Delete Precious for good")
        app.alerts.buttons["Delete"].firstMatch.tap()
        see("The trash is empty.")
        tap("Settings")
        chooseFile(0)
        try pickBackup()
        see("Added 1 notebook", within: 10)
        tap("Documents")
        XCTAssertTrue(notebook("Precious").waitForExistence(timeout: 5), "the notebook is back")
        shoot("restored")
        notebook("Precious").tap()
        waitForEditor()
        expect("with its stroke") { $0.strokes == 1 }
    }

    // MARK: Lock

    func testLockWithoutPasscode() throws {
        startDemo("library")
        XCTAssertTrue(notebook("Journal").waitForExistence(timeout: 20))
        XCTAssertTrue(isLocked("Journal"))
        shoot("library")
        try refuseLock("Sketchbook")
        // There is nothing to ask for, so nobody is shut out of a notebook that was locked before.
        notebook("Journal").tap()
        waitForEditor()
        expect("the locked notebook is open") { $0.tabs == ["Journal"] }
        tap("Library")
        tap("Continue with Journal")
        waitForEditor()
        tap("Library")
        XCTAssertTrue(isLocked("Journal"), "opening does not remove the lock")
        menu("Journal", "Remove lock")
        see("Lock removed")
        XCTAssertFalse(isLocked("Journal"))
        try refuseLock("Journal")
    }

    func testLockStaysOnCopiesAndHidesPages() throws {
        startDemo("library")
        XCTAssertTrue(notebook("Journal").waitForExistence(timeout: 20))
        try refuseLock("Ideas")
        menu("Journal", "Duplicate")
        XCTAssertTrue(notebook("Journal copy").waitForExistence(timeout: 5))
        XCTAssertTrue(isLocked("Journal copy"), "the copy of a locked notebook is locked")

        menu("Journal copy", "Cover")
        let cover = app.switches["Cover"].firstMatch
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        // The label is part of the switch, so its middle does nothing.
        cover.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
        see("unless the notebook is locked")
        tap("Save")
        XCTAssertTrue(notebook("Journal copy").waitForExistence(timeout: 5))
        // Must show a plain cover, never the page with writing.
        shoot("locked-without-cover")

        tap("Search")
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Journal copy")
        XCTAssertTrue(notebook("Journal copy").waitForExistence(timeout: 5))
        XCTAssertTrue(isLocked("Journal copy"), "search shows the lock")
        shoot("locked-in-search")

        tap("Documents")
        menu("Journal copy", "Move to trash")
        tap("Trash")
        let trashed = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Journal copy, notebook, locked'")).firstMatch
        XCTAssertTrue(trashed.waitForExistence(timeout: 5), "the lock is kept in the trash")
        shoot("locked-in-trash")
        tap("Restore Journal copy")
        tap("Documents")
        XCTAssertTrue(notebook("Journal copy").waitForExistence(timeout: 5))
        XCTAssertTrue(isLocked("Journal copy"), "the lock is kept after restoring")
    }
}
