import XCTest

/// What `TapProbe` in the app reports about the open page.
struct AppState: Decodable {
    let tool, pen, color, paper: String
    let width, zoom, pageWidth, pageHeight: Double
    let page, pages, strokes, items, selectedStrokes, selectedItems, bookmarks, deleted: Int
    let kinds, tabs: [String]
    let isEditingText, canUndo, canRedo, isDarkPaper: Bool
    let pageFrame: [Double]
}

/// Presses the buttons of the running app. Every test starts the app anew, with nothing in it.
@MainActor
class TapCase: XCTestCase {
    let app = XCUIApplication()
    private var shots = 0

    override func setUp() async throws {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() async throws {
        if (testRun?.failureCount ?? 0) > 0 { shoot("failed") }
        app.terminate()
    }

    // MARK: Starting

    /// Opens the library with nothing in it.
    func startEmpty(_ more: [String] = []) {
        app.launchArguments = ["-reset", "YES", "-probe", "YES", "-finger", "YES",
                               "-ApplePersistenceIgnoreState", "YES"] + more
        app.launch()
        XCTAssertTrue(app.staticTexts["Documents"].waitForExistence(timeout: 20) || app.buttons["Documents"].exists)
    }

    /// Opens sample content, see `EditorDemo` and `LibraryDemo`. Nothing is saved then.
    func startDemo(_ name: String, _ more: [String] = []) {
        app.launchArguments = ["-demo", name, "-probe", "YES", "-finger", "YES"] + more
        app.launch()
        if !name.hasPrefix("library") { waitForEditor() }
    }

    /// Closes the app as a user would, with time to save, and opens it again with what was in it.
    func restart() {
        XCUIDevice.shared.press(.home)
        sleep(6)
        app.terminate()
        app.launchArguments = ["-probe", "YES", "-finger", "YES"]
        app.launch()
    }

    /// Makes a notebook from the empty library and opens it.
    func startInNotebook(named name: String = "Taps") {
        startEmpty()
        app.buttons["New notebook"].firstMatch.tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        app.buttons["Create"].tap()
        waitForEditor()
    }

    // MARK: Looking

    var probe: XCUIElement { app.descendants(matching: .any)["probe"].firstMatch }

    func waitForEditor() { XCTAssertTrue(probe.waitForExistence(timeout: 20), "the editor opens") }

    /// The state inside the app right now.
    var state: AppState {
        get throws {
            // Asking a missing element for its label would fail the test at once.
            guard probe.exists else { throw CocoaError(.featureUnsupported) }
            return try JSONDecoder().decode(AppState.self, from: Data(probe.label.utf8))
        }
    }

    /// Waits until the state is as expected, and fails when it does not get there.
    func expect(_ what: String, within seconds: Double = 5, file: StaticString = #filePath, line: UInt = #line,
                _ condition: (AppState) -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if let state = try? state, condition(state) { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < end
        XCTFail("\(what). The app says: \(probe.exists ? probe.label : "no page is open")", file: file, line: line)
    }

    /// The middle of the page area, for gestures with several fingers.
    var middle: XCUIElement { app.descendants(matching: .any)["middle"].firstMatch }

    /// The button with this label that has a place on screen. The buttons that only carry keyboard
    /// shortcuts have the same labels and no size. Waits up to five seconds.
    func shown(_ label: String) -> XCUIElement {
        let end = Date().addingTimeInterval(5)
        repeat {
            let first = app.buttons[label].firstMatch
            if first.waitForExistence(timeout: 1) {
                if first.frame.width > 0 { return first }
                let all = app.buttons.matching(identifier: label).allElementsBoundByIndex
                if let match = all.first(where: { $0.frame.width > 0 }) { return match }
            }
        } while Date() < end
        return app.buttons[label].firstMatch
    }

    /// The highest or lowest on screen of several buttons with the same label.
    func button(_ label: String, lowest: Bool) -> XCUIElement? {
        guard app.buttons[label].firstMatch.waitForExistence(timeout: 5) else { return nil }
        let seen = app.buttons.matching(identifier: label).allElementsBoundByIndex
            .map { ($0, $0.frame) }.filter { $0.1.width > 0 && $0.1.minY.isFinite }
            .sorted { $0.1.minY < $1.1.minY }
        return (lowest ? seen.last : seen.first)?.0
    }

    /// Waits until a button with this label can be seen, or none can any more.
    func waits(for label: String, toShow wanted: Bool = true) -> Bool {
        let end = Date().addingTimeInterval(8)
        repeat {
            let isThere = app.buttons.matching(identifier: label).allElementsBoundByIndex.contains { $0.exists && $0.frame.width > 0 }
            if isThere == wanted { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        } while Date() < end
        return false
    }

    /// Finds a button by its label, waits for it, and taps it.
    func tap(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = shown(label)
        guard button.exists else {
            return XCTFail("there is no button \u{201C}\(label)\u{201D}", file: file, line: line)
        }
        XCTAssertTrue(button.isEnabled, "\u{201C}\(label)\u{201D} is off", file: file, line: line)
        button.hit()
    }

    /// Scrolls the open sheet, and the row inside it, until the button is in full view, and taps it.
    /// Works from top to bottom, because the sheet only moves on.
    func bring(_ label: String, in bar: String, taps: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        let title = app.navigationBars[bar]
        guard title.waitForExistence(timeout: 5) else {
            return XCTFail("the sheet \u{201C}\(bar)\u{201D} is not open", file: file, line: line)
        }
        let window = app.windows.firstMatch, all = window.frame, sheet = title.frame
        // Sheets stand in the middle of the window.
        let bottom = all.maxY - (sheet.minY - all.minY)
        func place(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x - all.minX, dy: y - all.minY))
        }
        for _ in 0..<16 {
            let found = app.buttons.matching(identifier: label).allElementsBoundByIndex.map { $0.frame }
                .first { $0.width > 0 && $0.midY > sheet.maxY && $0.midY < bottom - 8 }
            let from, to: XCUICoordinate
            if let found {
                if found.minX >= sheet.minX, found.maxX <= sheet.maxX {
                    if taps { place(found.midX, found.midY).tap() }
                    return
                }
                from = place(sheet.midX, found.midY)
                to = from.withOffset(CGVector(dx: found.maxX > sheet.maxX ? -180 : 180, dy: 0))
            } else {
                from = place(sheet.midX, bottom - 50)
                to = from.withOffset(CGVector(dx: 0, dy: -200))
            }
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .default, thenHoldForDuration: 0.1)
        }
        XCTFail("\u{201C}\(label)\u{201D} cannot be reached in \u{201C}\(bar)\u{201D}", file: file, line: line)
    }

    /// Everything on screen that can be read or pressed, for finding labels. Shows in the log.
    func printScreen() { print(app.debugDescription) }

    /// Saves a picture. It arrives with the results as `<class>-<test>-<number>-<name>.png`.
    func shoot(_ name: String) {
        shots += 1
        guard let folder = ProcessInfo.processInfo.environment["INKWELL_PREVIEWS"] else { return }
        let test = self.name.filter { $0.isLetter || $0.isNumber || $0 == " " }.replacingOccurrences(of: " ", with: "-")
        let url = URL(filePath: folder).appending(path: "\(test)-\(shots)-\(name).png")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }

    // MARK: Drawing

    /// A place on the open page, from 0,0 at its top left to 1,1 at its bottom right.
    func onPage(_ x: Double, _ y: Double) -> XCUICoordinate {
        let frame = (try? state.pageFrame) ?? [0, 0, 800, 1000]
        return app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame[0] + x * frame[2], dy: frame[1] + y * frame[3]))
    }

    /// Draws a straight line on the page with a finger.
    func draw(from start: (Double, Double), to end: (Double, Double)) {
        onPage(start.0, start.1).press(forDuration: 0.05, thenDragTo: onPage(end.0, end.1))
    }
}

/// XCTest does not count menus of the toolbar and small pages as reachable. Their places are.
@MainActor
extension XCUIElement {
    var center: XCUICoordinate { coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)) }

    func hit() { if isHittable { tap() } else { center.tap() } }

    func hold(for seconds: TimeInterval) { center.press(forDuration: seconds) }
}
