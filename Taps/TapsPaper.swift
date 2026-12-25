import XCTest

/// The sheet and the popover that choose paper for new pages and for the page on screen.
final class TapsPaper: TapCase {
    private static let papers = [
        "Blank", "Dotted", "Squared", "Ruled narrow", "Ruled wide", "Small dots", "Large dots", "Small squares",
        "Large squares", "Ruled extra wide", "Ruled with margin",
        "Cornell", "Cornell dotted", "Cornell squared", "Two columns", "Lines and sketch", "Storyboard",
        "Handwriting practice", "Meeting notes",
        "Graph with axes", "Isometric dots", "Isometric lines", "Hexagons", "Lecture notes", "Essay plan", "Vocabulary",
        "Lab report", "Mind map", "Reading notes", "Assignment tracker", "Semester overview", "Course info",
        "Grade tracker", "Focus sessions", "Flashcards", "Case notes", "Clinical notes",
        "Daily", "Weekly", "Monthly", "Year", "Timetable", "To-do list", "Project plan", "Exam plan", "Week by hour",
        "Week with checklists", "Year calendar", "90-day goals", "Simple focus day", "Priority matrix", "Brain dump",
        "SWOT", "Decision table", "Task board", "Project timeline",
        "Habit tracker", "Mood tracker", "Journal", "Budget", "Workout log", "Meal plan", "Recipe", "Travel plan",
        "Reading log", "Sleep tracker", "Shopping list", "Self-care", "Daily reflection",
        "Music", "Piano", "Guitar tab", "Song lyrics",
    ]

    // MARK: Helpers

    private func openChange() {
        tap("More")
        tap("Change template")
        XCTAssertTrue(app.buttons["Apply"].waitForExistence(timeout: 5), "the paper sheet opens")
    }

    private func openPopover() {
        tap("Add page")
        XCTAssertTrue(app.buttons["All templates and import"].waitForExistence(timeout: 5), "the popover opens")
    }

    private func openNew(_ place: String? = nil) {
        openPopover()
        if let place { tap(place) }
        tap("All templates and import")
        XCTAssertTrue(app.buttons["Add"].waitForExistence(timeout: 5), "the sheet for a new page opens")
    }

    /// Closes the sheet and waits until the page can be read again.
    private func close(_ button: String) {
        tap(button)
        XCTAssertTrue(app.buttons[button].waitForNonExistence(timeout: 5), "the sheet closes after \(button)")
    }

    private func pause(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    /// Moves the content of the sheet up by a third of the window, without momentum.
    private func scrollOn() {
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.68))
            .press(forDuration: 0.05,
                   thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.36)),
                   withVelocity: .default, thenHoldForDuration: 0.1)
    }

    /// Labels of all buttons in one look, because asking for each takes long.
    private func buttonLabels() throws -> [String] {
        func collect(_ element: any XCUIElementSnapshot) -> [String] {
            (element.elementType == .button ? [element.label] : []) + element.children.flatMap { collect($0) }
        }
        return collect(try app.snapshot())
    }

    private func chooseSize(_ name: String, now: String) {
        let menu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Size' OR label == %@", now)).firstMatch
        guard menu.waitForExistence(timeout: 5) else { return XCTFail("there is no size menu showing \(now)") }
        menu.tap()
        tap(name)
    }

    private func type(_ text: String, into label: String) {
        let field = app.textFields[label].firstMatch
        guard field.waitForExistence(timeout: 5) else { return XCTFail("there is no field \(label)") }
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + text)
        XCTAssertEqual(field.value as? String, text, "\(label) shows what was typed")
    }

    private func isAbout(_ state: AppState, _ width: Double, _ height: Double) -> Bool {
        abs(state.pageWidth - width) < 1 && abs(state.pageHeight - height) < 1
    }

    // MARK: Changing the page on screen

    func testEveryPaperIsOfferedAndTheImporterOpens() throws {
        startInNotebook()
        openChange()
        var seen: Set<String> = [], musicSeen = 0
        for _ in 0..<20 {
            let labels = try buttonLabels()
            seen.formUnion(labels)
            musicSeen = max(musicSeen, labels.count { $0 == "Music" })
            if labels.contains(where: { $0.contains("PDF or picture") }), seen.isSuperset(of: Self.papers) { break }
            scrollOn()
        }
        for name in Self.papers { XCTAssertTrue(seen.contains(name), "\(name) is offered") }
        XCTAssertGreaterThan(musicSeen, 0)
        shoot("end")
        let importer = app.buttons.matching(NSPredicate(format: "label CONTAINS 'PDF or picture'")).firstMatch
        guard importer.waitForExistence(timeout: 3) else { return XCTFail("there is no import button") }
        importer.tap()
        // The file browser belongs to iPadOS. It is enough that it comes up over the sheet.
        let browser = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label IN {'Browse', 'Recents', 'On My iPad', 'iCloud Drive'}")).firstMatch
        XCTAssertTrue(browser.waitForExistence(timeout: 40), "the file browser opens")
        shoot("importer")
    }

    func testGroupsChangeCancelAndUndo() {
        startInNotebook()
        draw(from: (0.2, 0.3), to: (0.7, 0.32))
        expect("one stroke") { $0.strokes == 1 && $0.paper == "ruledWide" }
        openChange()
        XCTAssertTrue(app.buttons["All"].isSelected)
        XCTAssertTrue(app.buttons["Ruled wide"].firstMatch.isSelected, "the paper of the page is marked")
        for (group, paper) in [("Writing", "Two columns"), ("Study", "Graph with axes"), ("Work", "SWOT"),
                               ("Trackers and life", "Habit tracker"), ("Music", "Piano"), ("Planners", "Weekly")] {
            bring(group, in: "Change template")
            XCTAssertTrue(isMarked(group), "\(group) is marked")
            bring(paper, in: "Change template")
            XCTAssertTrue(isMarked(paper), "\(paper) is marked")
            XCTAssertFalse(app.buttons["Blank"].exists, "\(group) hides the basic papers")
        }
        shoot("planners")
        close("Cancel")
        expect("cancelling changes nothing") { $0.paper == "ruledWide" && $0.strokes == 1 }
        openChange()
        tap("Planners")
        tap("Weekly")
        close("Apply")
        expect("the paper changes under the ink") { $0.paper == "weeklyPlanner" && $0.strokes == 1 && $0.pages == 1 }
        shoot("weekly")
        tap("Undo")
        expect("the old paper is back, the ink stays") { $0.paper == "ruledWide" && $0.strokes == 1 }
        tap("Redo")
        expect("the new paper is back") { $0.paper == "weeklyPlanner" }
        restart()
        waitForEditor()
        expect("the paper was saved") { $0.paper == "weeklyPlanner" && $0.strokes == 1 }
    }

    func testDarkPaperUnderInk() {
        startDemo("writing")
        expect("the sample has ink") { $0.strokes > 3 && !$0.isDarkPaper }
        for (color, isDark) in [("Dark", true), ("Cream", false), ("Dark", true)] {
            openChange()
            tap(color)
            shoot("sheet-\(color)")
            close("Apply")
            expect("\(color) paper") { $0.isDarkPaper == isDark && $0.strokes > 3 }
        }
        shoot("ink-on-dark")
        tap("Undo")
        expect("light again") { !$0.isDarkPaper && $0.strokes > 3 }
        tap("Redo")
        expect("dark again") { $0.isDarkPaper }
    }

    func testOwnColoursAndMarks() {
        startInNotebook()
        openChange()
        let line = app.buttons["Automatic"].firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        // VoiceOver has to say which colours are chosen.
        XCTAssertTrue(app.buttons["White"].isSelected, "White is marked as chosen")
        XCTAssertTrue(line.isSelected, "Automatic is marked as chosen")
        tap("Cream")
        XCTAssertTrue(app.buttons["Cream"].isSelected, "Cream is marked as chosen")
        // The first line colour is right of Automatic.
        line.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: 26, dy: 0)).tap()
        shoot("coloured-lines")

        let own = app.descendants(matching: .any)["Own paper colour"].firstMatch
        XCTAssertTrue(app.descendants(matching: .any)["Own line colour"].firstMatch.exists)
        guard own.waitForExistence(timeout: 3) else { return XCTFail("there is no own paper colour") }
        own.center.tap()
        pause(3)
        shoot("own-colour-picker")
        print("OWN COLOUR \(own.frame) \(own.elementType.rawValue)")
        let sliders = app.buttons["Sliders"].firstMatch
        if !sliders.waitForExistence(timeout: 25) { own.tap() }
        guard sliders.waitForExistence(timeout: 25) else {
            printScreen()
            return XCTFail("the colour picker does not open")
        }
        // Black is at the right end of the first row, below the three tabs.
        sliders.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -12, dy: 32)).tap()
        shoot("own-colour")
        // Beside the sheet, because the picker lies over its title.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.95)).tap()
        pause(1)
        close("Apply")
        expect("the page is dark in the own colour") { $0.isDarkPaper }
        shoot("own-dark-page")
        tap("Undo")
        expect("white again") { !$0.isDarkPaper }
    }

    func testChangingPaperOnATurnedPage() {
        startInNotebook()
        tap("Page panel")
        let page = app.buttons["Page 1"].firstMatch
        guard page.waitForExistence(timeout: 5) else { return XCTFail("page 1 is not in the panel") }
        page.hold(for: 1.2)
        tap("Turn right")
        expect("the page lies on its side") { $0.pageWidth > $0.pageHeight && !$0.canUndo }
        tap("Page panel")
        shoot("turned")
        openChange()
        close("Apply")
        pause(1)
        shoot("applied-unchanged")
        expect("applying the same paper changes nothing, so there is nothing to undo") {
            !$0.canUndo && $0.pageWidth > $0.pageHeight
        }
        openChange()
        bring("Cornell", in: "Change template")
        close("Apply")
        expect("the paper changes and the page keeps its shape") { $0.paper == "cornell" && $0.pageWidth > $0.pageHeight }
        shoot("turned-cornell")
    }

    // MARK: New pages

    func testSizesOfNewPages() {
        startInNotebook()
        openNew()
        chooseSize("A5", now: "Same as this page")
        tap("Landscape")
        tap("Dotted")
        shoot("a5-landscape")
        close("Add")
        expect("an A5 page on its side follows") {
            $0.pages == 2 && $0.page == 1 && $0.paper == "dotted" && isAbout($0, 595.28, 419.53)
        }
        openNew("Before")
        tap("Portrait")
        chooseSize("Custom", now: "Same as this page")
        type("150", into: "Width")
        type("250", into: "Height")
        shoot("custom")
        close("Add")
        expect("a page of 150 by 250 mm comes before it") {
            $0.pages == 3 && $0.page == 1 && isAbout($0, 425.2, 708.66)
        }
        openNew("Last")
        close("Cancel")
        expect("cancelling adds nothing") { $0.pages == 3 && $0.page == 1 }
    }

    /// Marks follow a moment after the tap.
    private func isMarked(_ label: String) -> Bool {
        for _ in 0..<15 {
            if app.buttons.matching(identifier: label).allElementsBoundByIndex.contains(where: { $0.isSelected }) { return true }
            pause(0.3)
        }
        return false
    }

    func testRecentPapersAndPlaces() {
        startInNotebook()
        openNew()
        chooseSize("A5", now: "Same as this page")
        tap("Cream")
        bring("Cornell", in: "Add page")
        close("Add")
        expect("a Cornell page") { $0.pages == 2 && $0.paper == "cornell" }
        openNew()
        bring("Cornell", in: "Add page", taps: false)
        XCTAssertTrue(isMarked("Cornell"), "the last paper is offered again")
        // Back to the top, where the basic papers are.
        let bar = app.navigationBars["Add page"].frame
        let top = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: bar.midX, dy: bar.maxY + 60))
        for _ in 0..<2 { top.press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 400))) }
        bring("Dotted", in: "Add page")
        close("Add")
        expect("a dotted page") { $0.pages == 3 && $0.page == 2 && $0.paper == "dotted" }
        openPopover()
        shoot("recent")
        tap("Before")
        tap("Add page: Cornell")
        expect("the recent paper comes with its size, before this page") {
            $0.pages == 4 && $0.page == 2 && $0.paper == "cornell" && isAbout($0, 419.53, 595.28)
        }
        openPopover()
        tap("Last")
        tap("Add page: Like this page")
        expect("the same paper at the end") { $0.pages == 5 && $0.page == 4 && $0.paper == "cornell" }
        restart()
        waitForEditor()
        openPopover()
        XCTAssertTrue(app.buttons["Add page: Dotted"].exists, "recent papers outlive the app")
        tap("Add page: Dotted")
        expect("a dotted page") { $0.pages == 6 && $0.paper == "dotted" }
    }

    func testTwoQuickTapsAddOnePage() {
        startInNotebook()
        openPopover()
        app.buttons["Add page: Like this page"].firstMatch.doubleTap()
        pause(1)
        expect("two quick taps in the popover add one page") { $0.pages == 2 }
        let before = (try? state.pages) ?? 0
        openNew()
        app.buttons["Add"].firstMatch.doubleTap()
        pause(1)
        expect("two quick taps in the sheet add one page") { $0.pages == before + 1 }
    }
}
