import XCTest

/// Zooming, moving around, reading only, and the zoom window.
final class TapsZoom: TapCase {
    // MARK: The page

    func testPinchLimitsAndDrawingWhenClose() throws {
        startInNotebook()
        let whole = try state.zoom
        pinch(0.4)
        expect("a page shown whole springs back") { abs($0.zoom - whole) < 0.01 }
        for _ in 0..<4 where try state.pageFrame[2] / state.pageWidth < 7.9 { spread() }
        expect("the page stops at 800%") { abs($0.pageFrame[2] / $0.pageWidth - 8) < 0.05 }
        expect("pinching writes nothing") { $0.strokes == 0 && !$0.canUndo }
        shoot("closest")

        // A short line in the middle of the screen has to be in the same place of the page afterwards.
        let spot = try pagePoint(at: canvasCentre)
        let half = try 60 / state.pageFrame[2]
        draw(from: (spot.x - half, spot.y), to: (spot.x + half, spot.y))
        expect("the line is on the page") { $0.strokes == 1 }
        for _ in 0..<3 where try state.zoom > whole + 0.01 { pinch(0.15) }
        expect("the page shows whole again") { abs($0.zoom - whole) < 0.01 }
        shoot("line-drawn-close")
        tap("Eraser")
        draw(from: (spot.x + 0.08, spot.y - 0.05), to: (spot.x + 0.08, spot.y + 0.05))
        expect("erasing beside the line leaves it") { $0.strokes == 1 }
        draw(from: (spot.x, spot.y - 0.05), to: (spot.x, spot.y + 0.05))
        expect("the line is where it was drawn") { $0.strokes != 1 }
    }

    func testRotationKeepsZoomAndPlace() throws {
        startInNotebook()
        spread()
        settle()
        let before = try state
        let middle = try pagePoint(at: canvasCentre)
        XCTAssertGreaterThan(before.zoom, 1.2, "the pinch zoomed in")
        turn(to: .landscapeLeft)
        let after = try pagePoint(at: canvasCentre)
        expect("the size stays when the iPad turns") { abs($0.pageFrame[2] - before.pageFrame[2]) < 3 }
        XCTAssertEqual(after.x, middle.x, accuracy: 0.04, "the same part stays in the middle")
        XCTAssertEqual(after.y, middle.y, accuracy: 0.04, "the same part stays in the middle")
        shoot("zoomed-landscape")
        let spot = after
        draw(from: (spot.x - 0.05, spot.y), to: (spot.x + 0.05, spot.y))
        expect("drawing works after turning") { $0.strokes == 1 }
        turn(to: .portrait)
        expect("and back again") { abs($0.pageFrame[2] - before.pageFrame[2]) < 3 && $0.strokes == 1 }
    }

    func testDoubleTapScrollAndTurnWhileReading() throws {
        startDemo("pages", ["-reset", "YES"])
        tap("Page panel")
        tap("Read only")
        XCTAssertTrue(app.buttons["Read only"].firstMatch.isSelected)
        let start = try state
        XCTAssertEqual(start.page, 0)
        dragScreen(from: (0.3, 0.5), to: (0.7, 0.5))
        expect("there is nothing before the first page") { $0.page == 0 && $0.strokes == start.strokes }

        // Double tap goes closer to the point under the finger, and back.
        let place = screen(0.6, 0.6)
        let under = try pagePoint(at: place)
        coordinate(place).doubleTap()
        expect("double tap goes closer") { $0.zoom > start.zoom * 1.5 }
        settle()
        XCTAssertEqual(try pagePoint(at: place).x, under.x, accuracy: 0.02)
        XCTAssertEqual(try pagePoint(at: place).y, under.y, accuracy: 0.02)
        shoot("double-tap")
        coordinate(place).doubleTap()
        expect("a second double tap shows the page whole") { abs($0.zoom - start.zoom) < 0.01 }

        // Zoomed in, a finger first scrolls and turns the page only at its edge.
        coordinate(screen(0.5, 0.5)).doubleTap()
        expect("closer again") { $0.zoom > start.zoom * 1.5 }
        settle()
        let zoomed = try state
        dragScreen(from: (0.6, 0.5), to: (0.45, 0.5))
        expect("the page scrolls") { $0.page == 0 && $0.pageFrame[0] < zoomed.pageFrame[0] - 40 }
        for _ in 0..<4 where try state.page == 0 { dragScreen(from: (0.85, 0.5), to: (0.15, 0.5)) }
        expect("past the edge comes the next page, as close as before") {
            $0.page == 1 && abs($0.zoom - zoomed.zoom) < 0.02 && $0.pageFrame[0] > -20
        }
        shoot("turned-while-zoomed")
        coordinate(screen(0.5, 0.5)).doubleTap()
        expect("whole again") { abs($0.zoom - start.zoom) < 0.02 }
        dragScreen(from: (0.2, 0.5), to: (0.8, 0.5))
        expect("a whole page turns back at once") { $0.page == 0 && $0.strokes == start.strokes }
    }

    func testReadOnlyChangesNothing() throws {
        startInNotebook()
        draw(from: (0.2, 0.4), to: (0.7, 0.42))
        expect("one stroke") { $0.strokes == 1 }
        middle.twoFingerTap()
        expect("two fingers undo") { $0.strokes == 0 }
        tap("Redo")
        expect("and it comes back") { $0.strokes == 1 }

        tap("Read only")
        draw(from: (0.2, 0.6), to: (0.7, 0.65))
        expect("nothing is drawn while reading") { $0.strokes == 1 }
        dragScreen(from: (0.9, 0.5), to: (0.1, 0.5))
        expect("reading past the end adds no page") { $0.pages == 1 }
        shoot("read-only")
        middle.twoFingerTap()
        settle()
        expect("two fingers undo nothing while reading") { $0.strokes == 1 }
        tap("Pen")
        XCTAssertFalse(app.buttons["Read only"].firstMatch.isSelected, "choosing a tool ends reading")
        draw(from: (0.2, 0.6), to: (0.7, 0.65))
        expect("the pen writes again") { $0.strokes == 2 }
    }

    func testPullAddsAPage() throws {
        startInNotebook()
        toggleFinger()
        dragScreen(from: (0.6, 0.5), to: (0.52, 0.5))
        expect("a short pull adds nothing") { $0.pages == 1 }
        dragScreen(from: (0.9, 0.5), to: (0.1, 0.5))
        expect("a long pull adds a page and goes there") { $0.pages == 2 && $0.page == 1 }
    }

    func testDrawingBesideThePageWritesNothing() throws {
        startInNotebook()
        turn(to: .landscapeLeft)
        draw(from: (-0.3, 0.4), to: (-0.3, 0.6))
        settle()
        expect("nothing is kept beside the page") { $0.strokes == 0 && !$0.canUndo }
        draw(from: (0.3, 0.4), to: (0.6, 0.4))
        expect("on the page the pen writes") { $0.strokes == 1 }
        turn(to: .portrait)
    }

    // MARK: The zoom window

    func testZoomWindowArrowsAndLevels() throws {
        startInNotebook()
        openWindow()
        shoot("window")
        XCTAssertFalse(button("Line up").isEnabled, "it starts at the first line")
        press("Move left", until: { !self.button("Move left").isEnabled })
        XCTAssertFalse(button("Move left").isEnabled, "the left edge ends it")
        press("Move right", until: { !self.button("Move right").isEnabled })
        XCTAssertFalse(button("Move right").isEnabled, "the right edge ends it")
        tap("New line")
        XCTAssertTrue(button("Move right").isEnabled, "a new line starts at the left")
        XCTAssertTrue(button("Line up").isEnabled)
        tap("Line up")
        XCTAssertFalse(button("Line up").isEnabled, "one step up is one line")

        for level in ["800%", "200%"] {
            setLevel(level)
            XCTAssertEqual(button("Zoom level and options").value as? String, level)
        }
        for _ in 0..<6 where !app.staticTexts["End of page"].exists {
            button("New line").tap(withNumberOfTaps: 10, numberOfTouches: 1)
        }
        XCTAssertTrue(app.staticTexts["End of page"].waitForExistence(timeout: 3), "the last line says so")
        shoot("end-of-page")
        writeInWindow(from: 0.2, to: 0.5)
        expect("writing on the last line works") { $0.strokes == 1 }
        XCTAssertTrue(app.staticTexts["End of page"].waitForNonExistence(timeout: 3), "the message goes when writing goes on")

        // The place is kept while the window is closed.
        tap("Close zoom window")
        XCTAssertTrue(button("New line").waitForNonExistence(timeout: 5))
        openWindow()
        XCTAssertTrue(button("Line up").isEnabled, "the window opens where it was")
        tap("Undo")
        expect("undo works with the window open") { $0.strokes == 0 }
    }

    func testWritingInWindowLandsOnPage() throws {
        startInNotebook()
        openWindow()
        writeInWindow(from: 0.2, to: 0.6)
        expect("one stroke") { $0.strokes == 1 }
        shoot("written")
        tap("Close zoom window")
        XCTAssertTrue(button("New line").waitForNonExistence(timeout: 5))
        tap("Eraser")
        // The window shows about 26 to 260 of 595 points across, so the line's middle lies near 0.2.
        draw(from: (0.35, 0.2), to: (0.35, 0.03))
        expect("the line is not further right") { $0.strokes == 1 }
        draw(from: (0.2, 0.2), to: (0.2, 0.03))
        expect("the line is where the window showed it") { $0.strokes != 1 }
    }

    func testAutoAdvanceAndZone() throws {
        startInNotebook()
        openWindow()
        setLevel("200%")
        writeInWindow(from: 0.3, to: 0.6)
        settle()
        XCTAssertTrue(button("Move right").isEnabled, "writing before the zone moves nothing")
        writeInWindow(from: 0.90, to: 0.97)
        XCTAssertTrue(waits { !self.button("Move right").isEnabled }, "writing in the zone moves on to the end of the line")
        writeInWindow(from: 0.90, to: 0.97)
        XCTAssertTrue(waits { self.button("Line up").isEnabled }, "the end of the line leads to the next")
        XCTAssertTrue(button("Move right").isEnabled, "which starts at the left")
        expect("three strokes") { $0.strokes == 3 }

        // A wider zone. Dragging its edge writes nothing.
        inWindow(0.85, 0.5).press(forDuration: 0.05, thenDragTo: inWindow(0.55, 0.5))
        expect("the edge is dragged, not drawn on") { $0.strokes == 3 }
        shoot("wide-zone")
        writeInWindow(from: 0.70, to: 0.80)
        XCTAssertTrue(waits { !self.button("Move right").isEnabled }, "the wider zone counts")

        tap("New line")
        tap("Zoom level and options")
        tap("Move on automatically")
        writeInWindow(from: 0.90, to: 0.97)
        settle()
        XCTAssertTrue(button("Move right").isEnabled, "switched off, nothing moves by itself")
        restart()
        waitForEditor()
        openWindow()
        setLevel("200%")
        writeInWindow(from: 0.90, to: 0.97)
        settle()
        XCTAssertTrue(button("Move right").isEnabled, "the switch is remembered")
        expect("all strokes were saved") { $0.strokes == 6 }
    }

    func testFrameOnPageAndHeight() throws {
        startInNotebook()
        openWindow()
        let place = button("New line").frame.minY
        XCTAssertGreaterThan(place, app.windows.firstMatch.frame.height * 0.7, "nothing is left empty below the window")
        toggleFinger()
        settle()
        XCTAssertEqual(button("New line").frame.minY, place, accuracy: 2, "a menu leaves the window where it is")
        let before = try state
        XCTAssertFalse(button("Line up").isEnabled)
        onPage(0.24, 0.075).press(forDuration: 0.05, thenDragTo: onPage(0.4, 0.5))
        XCTAssertTrue(waits { self.button("Line up").isEnabled }, "dragging the frame moves the window down")
        expect("the page itself stays") { $0.pageFrame == before.pageFrame && $0.strokes == 0 }
        shoot("frame-moved")

        // The bar of the window changes its height.
        let middle = (button("New line").frame.maxX + button("Zoom level and options").frame.minX) / 2
        func pull(_ distance: CGFloat) {
            let start = CGPoint(x: middle, y: button("New line").frame.midY)
            coordinate(start).press(forDuration: 0.05, thenDragTo: coordinate(CGPoint(x: start.x, y: start.y + distance)))
            settle()
        }
        let first = button("New line").frame.minY
        pull(-150)
        let high = button("New line").frame.minY
        XCTAssertLessThan(high, first - 80, "the window grows")
        shoot("high-window")
        pull(500)
        let low = button("New line").frame.minY
        XCTAssertGreaterThan(low, high + 80, "the window shrinks")
        XCTAssertLessThan(low, app.windows.firstMatch.frame.maxY - 130, "and keeps room to write")
    }

    func testWindowWithKeyboardPanelAndRotation() throws {
        startInNotebook()
        openWindow()
        tap("Text")
        onPage(0.6, 0.2).tap()
        expect("typing starts") { $0.isEditingText }
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        settle()
        XCTAssertLessThan(button("New line").frame.maxY + 60, keyboard.frame.minY, "the window stays above the keyboard")
        shoot("keyboard")
        app.typeText("above")
        tap("New line")
        tap("Pen")
        expect("the text stays") { !$0.isEditingText && $0.items == 1 }
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))

        turn(to: .landscapeLeft)
        tap("Page panel")
        XCTAssertTrue(waits { self.button("Move left").frame.minX >= 260 }, "the window makes room for the panel")
        writeInWindow(from: 0.2, to: 0.5)
        expect("writing works beside the panel") { $0.strokes == 1 }
        shoot("landscape-panel")
        tap("Page panel")
        XCTAssertTrue(waits { self.button("Move left").frame.minX < 20 }, "and takes the room back")
        turn(to: .portrait)
        writeInWindow(from: 0.2, to: 0.5)
        expect("and after turning back") { $0.strokes == 2 }
        // Twice fast: the second tap must not reach the page behind.
        button("Close zoom window").doubleTap()
        XCTAssertTrue(button("New line").waitForNonExistence(timeout: 5))
        expect("nothing else happened") { $0.strokes == 2 }
    }

    // MARK: Helpers

    private func button(_ label: String) -> XCUIElement { app.buttons[label].firstMatch }

    /// Lets a movement or a delay in the app run out.
    private func settle() { RunLoop.current.run(until: Date().addingTimeInterval(0.8)) }

    private func waits(_ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(5)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < end
        return condition()
    }

    /// Zooms in a good deal. The fingers of a test start only six points apart on iPadOS 27, closer than any hand,
    /// and the page does not follow until they are further apart.
    private func spread() {
        middle.pinch(withScale: 30, velocity: 25)
        settle()
    }

    private func pinch(_ scale: CGFloat) {
        middle.pinch(withScale: scale, velocity: scale > 1 ? 3 : -3)
        settle()
    }

    private func turn(to orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        let isWide = orientation.isLandscape
        XCTAssertTrue(waits {
            let frame = self.app.windows.firstMatch.frame
            return (frame.width > frame.height) == isWide
        }, "the iPad turned")
        settle()
    }

    private func toggleFinger() {
        tap("More")
        tap("Draw with finger")
        settle()
    }

    // MARK: Places

    /// The page's area below the two rows of buttons, in the window.
    private var canvas: CGRect {
        let window = app.windows.firstMatch.frame
        let top = button("More").frame.midY + 27
        return CGRect(x: 0, y: top, width: window.width, height: window.height - top)
    }

    private func screen(_ x: Double, _ y: Double) -> CGPoint {
        let area = canvas
        return CGPoint(x: area.width * CGFloat(x), y: area.minY + area.height * CGFloat(y))
    }

    private var canvasCentre: CGPoint { screen(0.5, 0.5) }

    private func coordinate(_ point: CGPoint) -> XCUICoordinate {
        app.windows.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y))
    }

    private func dragScreen(from start: (Double, Double), to end: (Double, Double)) {
        coordinate(screen(start.0, start.1)).press(forDuration: 0.05, thenDragTo: coordinate(screen(end.0, end.1)))
        settle()
    }

    /// Which part of the page lies at a point of the window, from 0 to 1.
    private func pagePoint(at point: CGPoint) throws -> (x: Double, y: Double) {
        let frame = try state.pageFrame
        return ((Double(point.x) - frame[0]) / frame[2], (Double(point.y) - frame[1]) / frame[3])
    }

    // MARK: Zoom window

    private func openWindow() {
        tap("Accessories")
        tap("Zoom window")
        XCTAssertTrue(button("New line").waitForExistence(timeout: 5), "the zoom window opens")
        settle()
    }

    private func setLevel(_ level: String) {
        tap("Zoom level and options")
        tap(level)
        settle()
    }

    private func press(_ label: String, until isDone: () -> Bool) {
        for _ in 0..<10 where !isDone() { button(label).tap() }
    }

    /// A place in the writing area, from 0,0 to 1,1.
    private func inWindow(_ x: Double, _ y: Double) -> XCUICoordinate {
        let left = button("Move left").frame.minX - 4, top = button("New line").frame.maxY + 1
        let window = app.windows.firstMatch.frame
        return coordinate(CGPoint(x: left + (window.width - left) * CGFloat(x), y: top + (window.height - 20 - top) * CGFloat(y)))
    }

    /// Above the handle of the zone, which takes a finger in the middle.
    private func writeInWindow(from start: Double, to end: Double) {
        inWindow(start, 0.25).press(forDuration: 0.05, thenDragTo: inWindow(end, 0.25))
    }
}
