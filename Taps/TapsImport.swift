import XCTest

/// PDFs from other apps and in the Add page button. The file picker belongs to iPadOS, so the app gets samples instead.
final class TapsImport: TapCase {
    /// Not `startEmpty`, because the library is only there for a moment.
    private func start(_ more: [String]) {
        app.launchArguments = ["-reset", "YES", "-probe", "YES", "-finger", "YES", "-ApplePersistenceIgnoreState", "YES"] + more
        app.launch()
    }

    func testAPDFFromAnotherAppOpens() {
        start(["-import", "pdf"])
        waitForEditor()
        expect("three pages, the first one of the PDF") { $0.pages == 3 && $0.page == 0 && $0.paper == "imported" && $0.pageWidth == 595 }
        shoot("pdf")
        draw(from: (0.2, 0.5), to: (0.7, 0.5))
        expect("it can be written on") { $0.strokes == 1 }
        restart()
        waitForEditor()
        expect("everything is there after a restart") { $0.pages == 3 && $0.strokes == 1 && $0.paper == "imported" }
    }

    func testAPDFWithAPassword() {
        start(["-import", "locked"])
        let field = app.alerts.secureTextFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), "it asks for the password")
        field.tap()
        field.typeText("wrong")
        app.alerts.buttons["Open"].tap()
        XCTAssertTrue(app.alerts["That password is not right"].waitForExistence(timeout: 10), "a wrong one is asked for again")
        app.alerts.secureTextFields.firstMatch.tap()
        app.alerts.secureTextFields.firstMatch.typeText("sesame")
        app.alerts.buttons["Open"].tap()
        waitForEditor()
        expect("the PDF is open") { $0.pages == 3 && $0.paper == "imported" }
        shoot("unlocked")
    }

    func testGivingUpOnAPassword() {
        start(["-import", "locked"])
        let cancel = app.alerts.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 20))
        cancel.tap()
        XCTAssertFalse(probe.waitForExistence(timeout: 3), "nothing was added")
        XCTAssertTrue(app.buttons["New"].firstMatch.exists)
    }

    func testInsertingAPDFIntoANotebook() {
        startDemo("writing", ["-pick", "pdf"])
        tap("Add page")
        tap("Insert PDF or pictures")
        expect("its pages follow this one", within: 20) { $0.pages == 4 && $0.page == 1 && $0.paper == "imported" }
        shoot("inserted")
    }
}
