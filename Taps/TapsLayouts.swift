import XCTest

/// Every screen upright and sideways, light and dark, and with very large text.
/// Measures the buttons: large enough, inside the window, named, and not on top of each other.
final class TapsLayouts: TapCase {
    private static let hugeText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    override func tearDown() async throws {
        try await super.tearDown()
        ask(for: "light")
    }

    // MARK: Library

    func testLibraryUprightAndSideways() {
        openDemo("library")
        XCTAssertTrue(app.buttons["New"].firstMatch.waitForExistence(timeout: 20))
        measure("library grid, portrait")
        turn(sideways: true)
        measure("library grid, landscape")
        shoot("library-landscape")
        tap("List")
        measure("library list, landscape")
        tap("Select")
        XCTAssertTrue(app.buttons["Duplicate"].firstMatch.waitForExistence(timeout: 5))
        measure("library select mode, landscape")
        turn(sideways: false)
        measure("library select mode, portrait")
        tap("Done")
        for tab in ["Favourites", "Trash", "Settings"] {
            tap(tab)
            measure("library \(tab), portrait")
        }
    }

    func testLibrarySheets() {
        for name in ["library-new", "library-folder"] {
            openDemo(name)
            XCTAssertTrue(app.buttons["Create"].firstMatch.waitForExistence(timeout: 20))
            measureSizes("\(name), portrait")
            turn(sideways: true)
            measureSizes("\(name), landscape")
            XCTAssertTrue(app.buttons["Create"].firstMatch.isHittable, "\(name): Create can be reached sideways")
            shoot("\(name)-landscape")
            app.terminate()
            turn(sideways: false)
        }
    }

    /// The welcome button is white on light blue in dark appearance.
    func testLibraryInDark() throws {
        startEmpty()
        XCTAssertTrue(app.buttons["New notebook"].firstMatch.waitForExistence(timeout: 5))
        turnDark()
        shoot("welcome-dark")
        let weak = try audit(.contrast, "welcome, dark")
        XCTAssertFalse(weak.contains { $0.contains("New notebook") }, "the welcome button is readable in dark: \(weak)")
        app.terminate()
        openDemo("library")
        XCTAssertTrue(app.buttons["New"].firstMatch.waitForExistence(timeout: 20))
        turnDark()
        shoot("library-dark")
        _ = try audit(.contrast, "library, dark")
    }

    func testLibraryWithHugeText() {
        openDemo("library", Self.hugeText)
        XCTAssertTrue(app.buttons["New"].firstMatch.waitForExistence(timeout: 20))
        measureInside("library, huge text")
        shoot("library-huge")
        tap("Trash")
        let name = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Old notes, notebook'")).firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        shoot("trash-huge")
        // 58 of these are the picture and its gap.
        XCTAssertGreaterThan(name.frame.width, 200, "the name in the trash has room beside Restore and Delete")
        measureInside("trash, huge text")
        tap("Settings")
        XCTAssertTrue(app.buttons["Back up"].firstMatch.waitForExistence(timeout: 5))
        shoot("settings-huge")
        measureInside("settings, huge text")
    }

    // MARK: Editor

    func testEveryToolUprightAndSideways() {
        openDemo("writing")
        let tools = ["Lasso", "Pen", "Eraser", "Text", "Elements", "Shapes", "Image", "Sticky note", "Laser pointer"]
        for isSideways in [false, true] {
            turn(sideways: isSideways)
            let side = isSideways ? "landscape" : "portrait"
            for tool in tools {
                tap(tool)
                settle()
                XCTAssertTrue(app.buttons[tool].firstMatch.isSelected, "\(tool) is marked, \(side)")
                measure("\(tool), \(side)")
                if tool == "Text" { shoot("text-\(side)") }
            }
        }
    }

    func testPanelAndZoomWindowWhenTurned() {
        openDemo("pages")
        XCTAssertTrue(app.buttons["Page overview"].firstMatch.waitForExistence(timeout: 5))
        measureSizes("page panel, portrait")
        shoot("panel-portrait")
        turn(sideways: true)
        XCTAssertGreaterThanOrEqual(shown("Undo").frame.minX, 264, "the undo buttons make room for the panel")
        measure("page panel, landscape")
        choose("Zoom window", from: "Accessories")
        XCTAssertTrue(app.buttons["Close zoom window"].firstMatch.waitForExistence(timeout: 5))
        settle()
        measure("page panel and zoom window, landscape")
        shoot("panel-zoom-landscape")
        turn(sideways: false)
        tap("Page panel")
        settle()
        measure("zoom window, portrait")
        tap("Close zoom window")
        XCTAssertTrue(app.buttons["Close zoom window"].firstMatch.waitForNonExistence(timeout: 5))
    }

    func testDarkPaperAndPalette() throws {
        openDemo("dark")
        expect("the paper is dark") { $0.isDarkPaper }
        XCTAssertTrue(app.buttons["Close"].firstMatch.waitForExistence(timeout: 5), "the squeeze palette is open")
        measureSizes("squeeze palette, dark")
        shoot("palette-dark")
        tap("Close")
        tap("Pen")
        settle()
        measure("pen, dark")
        shoot("pen-dark")
        _ = try audit(.contrast, "editor, dark")
    }

    /// The timer does not limit its text size, unlike the other pills.
    func testEditorWithHugeText() {
        openDemo("writing", Self.hugeText)
        measure("editor, huge text")
        choose("Timer", from: "Accessories")
        let start = app.buttons["Start"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        settle()
        shoot("timer-huge")
        for button in [start, app.buttons["Reset"].firstMatch] {
            XCTAssertLessThan(button.frame.height, 100, "\u{201C}\(button.label)\u{201D} stays on one line")
        }
        measureInside("timer, huge text")
    }

    /// With the pen the options lie in a second row upright, which is where the menu goes near the top of the page.
    func testPageMenuIsNotUnderTheOptions() {
        // Without the finger drawing, so that holding it opens the menu.
        app.launchArguments = ["-demo", "writing", "-reset", "YES", "-probe", "YES"]
        app.launch()
        waitForEditor()
        let top = shown("Undo").frame.minY - 16
        app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.windows.firstMatch.frame.midX, dy: top + 145))
            .press(forDuration: 1)
        let all = app.buttons["Select all"].firstMatch
        guard all.waitForExistence(timeout: 5) else { return XCTFail("holding a finger opens the menu") }
        shoot("page-menu")
        let menu = all.frame.insetBy(dx: 1, dy: 1)
        let covering = spots().filter { $0.label != "Select all" && $0.label != "Paste" && $0.visible.intersects(menu) }
        XCTAssertEqual(covering.map(\.label), [], "nothing lies over the menu")
        all.tap()
        expect("everything is selected") { $0.selectedStrokes > 0 }
    }

    /// The keyboard takes half of the window here.
    func testTextPopoversSideways() {
        openDemo("typing")
        turn(sideways: true)
        expect("the text is still being edited") { $0.isEditingText }
        tap("Box style")
        let last = app.buttons["Save current"].firstMatch
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        settle()
        shoot("box-style-landscape")
        let keyboard = app.keyboards.firstMatch
        let bottom = keyboard.exists ? keyboard.frame.minY : app.windows.firstMatch.frame.maxY
        XCTAssertLessThanOrEqual(last.frame.maxY, bottom, "the end of the box style can be reached")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.4)).tap()
        XCTAssertTrue(last.waitForNonExistence(timeout: 5))
        tap("Link")
        let set = app.buttons["Set"].firstMatch
        XCTAssertTrue(set.waitForExistence(timeout: 5))
        shoot("link-landscape")
        XCTAssertGreaterThanOrEqual(set.frame.height, 43.5, "Set is large enough to hit")
    }

    // MARK: Names and keys

    func testEverythingHasAName() throws {
        openDemo("library")
        XCTAssertTrue(app.buttons["New"].firstMatch.waitForExistence(timeout: 20))
        checkNames("library")
        let library = try audit(.sufficientElementDescription, "library")
        XCTAssertEqual(library, [], "everything in the library has a name")
        app.terminate()
        openDemo("pages")
        for tool in ["Text", "Shapes", "Image", "Pen"] {
            tap(tool)
            settle()
            checkNames(tool)
        }
        let editor = try audit(.sufficientElementDescription, "editor")
        XCTAssertEqual(editor, [], "everything in the editor has a name")
    }

    func testKeyboardShortcuts() {
        startInNotebook()
        draw(from: (0.2, 0.4), to: (0.7, 0.42))
        expect("one stroke") { $0.strokes == 1 }
        app.typeKey("z", modifierFlags: .command)
        expect("Command Z undoes") { $0.strokes == 0 }
        app.typeKey("z", modifierFlags: [.command, .shift])
        expect("Shift Command Z redoes") { $0.strokes == 1 }
        for (key, tool) in [("1", "lasso"), ("3", "eraser"), ("9", "laser"), ("2", "pen")] {
            app.typeKey(key, modifierFlags: .command)
            expect("Command \(key) picks the \(tool)") { $0.tool == tool }
        }
        app.typeKey("n", modifierFlags: [.command, .shift])
        expect("Shift Command N adds a page") { $0.pages == 2 && $0.page == 1 }
        app.typeKey("[", modifierFlags: .command)
        expect("Command [ goes back") { $0.page == 0 }
        app.typeKey("]", modifierFlags: .command)
        expect("Command ] goes on") { $0.page == 1 }
        // Keys without Command have not worked in a test so far. The log shows if they do.
        app.typeKey(XCUIKeyboardKey.pageUp, modifierFlags: [])
        settle()
        print("PAGE UP gives page \((try? state.page) ?? -1)")

        // The same with something selected.
        app.typeKey("1", modifierFlags: .command)
        app.typeKey("[", modifierFlags: .command)
        tap("Rectangle")
        draw(from: (0.1, 0.35), to: (0.8, 0.5))
        expect("the line is selected") { $0.selectedStrokes == 1 }
        app.typeKey("d", modifierFlags: .command)
        expect("Command D duplicates the line") { $0.strokes == 2 }
        app.typeKey(XCUIKeyboardKey.delete, modifierFlags: [])
        settle()
        print("DELETE leaves \((try? state.strokes) ?? -1) strokes")
    }

    // MARK: Helpers

    /// Without choices that other tests left behind, such as moved options.
    private func openDemo(_ name: String, _ more: [String] = []) { startDemo(name, ["-reset", "YES"] + more) }

    private struct Spot {
        let label: String
        let frame: CGRect
        /// The part that no scroll view cuts off.
        let visible: CGRect
        let isScrolled: Bool
    }

    /// All buttons of the app itself, read in one go. System bars, segments and keys are left out.
    private func spots() -> [Spot] {
        guard let root = try? app.snapshot() else {
            XCTFail("the screen cannot be read")
            return []
        }
        var found: [Spot] = []
        collect(root, clip: .infinite, isScrolled: false, into: &found)
        return found
    }

    private func collect(_ element: any XCUIElementSnapshot, clip: CGRect, isScrolled: Bool, into found: inout [Spot]) {
        switch element.elementType {
        case .navigationBar, .segmentedControl, .keyboard, .statusBar, .switch, .slider, .stepper: return
        case .button, .popUpButton, .menuButton:
            let visible = element.frame.intersection(clip)
            let isSystem = ["PopoverDismissRegion", "dismiss popup", "Sheet Grabber"].contains {
                element.label == $0 || element.identifier == $0
            }
            if !isSystem, !visible.isNull, visible.width > 1, visible.height > 1 {
                found.append(Spot(label: element.label, frame: element.frame, visible: visible, isScrolled: isScrolled))
            }
        default:
            let scrolls = element.elementType == .scrollView
            for child in element.children {
                collect(child, clip: scrolls ? clip.intersection(element.frame) : clip,
                        isScrolled: isScrolled || scrolls, into: &found)
            }
        }
    }

    private func measure(_ screen: String, line: UInt = #line) {
        let all = spots()
        report(small(all), "are under 44 pt", screen, line)
        report(outside(all), "are cut off by the window", screen, line)
        report(overlapping(all), "lie on top of each other", screen, line)
    }

    private func measureSizes(_ screen: String, line: UInt = #line) { report(small(spots()), "are under 44 pt", screen, line) }

    private func measureInside(_ screen: String, line: UInt = #line) {
        report(outside(spots()), "are cut off by the window", screen, line)
    }

    private func report(_ faults: [String], _ what: String, _ screen: String, _ line: UInt) {
        XCTAssertTrue(faults.isEmpty, "\(screen): these \(what): \(faults.joined(separator: "; "))", line: line)
    }

    private func small(_ all: [Spot]) -> [String] {
        // The size of the paste button belongs to iPadOS.
        all.filter { ($0.frame.width < 43.5 || $0.frame.height < 43.5) && $0.label != "Paste" }.map(describe)
    }

    private func outside(_ all: [Spot]) -> [String] {
        let window = app.windows.firstMatch.frame.insetBy(dx: -1, dy: -1)
        return all.filter { !$0.isScrolled && !window.contains($0.frame) }.map(describe)
    }

    /// Corners of round arrangements may touch a little.
    private func overlapping(_ all: [Spot]) -> [String] {
        var faults: [String] = []
        for (index, one) in all.enumerated() {
            for other in all[(index + 1)...] {
                let shared = one.visible.intersection(other.visible)
                if !shared.isNull, shared.width > 6, shared.height > 6 {
                    faults.append("\(describe(one)) and \(describe(other))")
                }
            }
        }
        return faults
    }

    private func describe(_ spot: Spot) -> String {
        let frame = spot.frame
        return "\u{201C}\(spot.label)\u{201D} \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
    }

    /// Names that are missing, or that are the name of a symbol.
    private func checkNames(_ screen: String, line: UInt = #line) {
        let faults = spots().filter {
            $0.label.isEmpty || $0.label.range(of: "^[a-z0-9]+(\\.[a-z0-9]+)+$", options: .regularExpression) != nil
        }
        report(faults.map(describe), "have no spoken name", screen, line)
    }

    /// What the system's own check finds. Everything also goes to the log.
    private func audit(_ types: XCUIAccessibilityAuditType, _ screen: String) throws -> [String] {
        var found: [String] = []
        try app.performAccessibilityAudit(for: types) { issue in
            let element = issue.element
            // iPadOS lays its own highlight, without a name, over a button that was just pressed.
            if element?.label.isEmpty != false, let frame = element?.frame,
               self.app.buttons.allElementsBoundByIndex.contains(where: { !$0.label.isEmpty && $0.frame == frame }) {
                return true
            }
            found.append("\(issue.compactDescription): \(element?.label ?? "unknown") \(element?.identifier ?? "") \(element?.frame ?? .zero)")
            return true
        }
        print("AUDIT \(screen): \(found.isEmpty ? "nothing" : found.joined(separator: " | "))")
        return found
    }

    /// `XCUIDevice.appearance` changes nothing here, so this leaves a note that taps.yml acts on.
    private func ask(for appearance: String) {
        guard let folder = ProcessInfo.processInfo.environment["INKWELL_PREVIEWS"] else { return }
        try? Data().write(to: URL(filePath: folder).appending(path: "ask-\(appearance)"))
    }

    private func turnDark(line: UInt = #line) {
        ask(for: "dark")
        for _ in 0..<15 {
            sleep(1)
            if isDark { return }
        }
        XCTFail("the library does not turn dark", line: line)
    }

    /// Looks at the empty bottom right corner of the library.
    private var isDark: Bool {
        guard let image = XCUIScreen.main.screenshot().image.cgImage,
              let corner = image.cropping(to: CGRect(x: image.width - 60, y: image.height - 160, width: 20, height: 20))
        else { return false }
        var pixel = [UInt8](repeating: 255, count: 4)
        let drawn = pixel.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(corner, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        return drawn && pixel[0] < 60 && pixel[1] < 60 && pixel[2] < 60
    }

    private func choose(_ item: String, from menu: String) {
        tap(menu)
        tap(item)
    }

    private func turn(sideways: Bool, line: UInt = #line) {
        XCUIDevice.shared.orientation = sideways ? .landscapeLeft : .portrait
        guard app.state == .runningForeground else { return }
        let end = Date().addingTimeInterval(5)
        while Date() < end {
            let size = app.windows.firstMatch.frame.size
            if (size.width > size.height) == sideways { return settle() }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTFail("the app turns with the iPad", line: line)
    }

    /// Lets a movement on screen come to rest.
    private func settle() { RunLoop.current.run(until: Date().addingTimeInterval(0.7)) }
}
