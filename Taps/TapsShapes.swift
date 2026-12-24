import XCTest

/// The shapes tool, changing shapes that are on the page, the shape pen, and draw and hold.
///
/// A test finger only draws straight lines, so of the recogniser only lines can be tried here.
final class TapsShapes: TapCase {
    private let closedKinds = ["Rectangle", "Ellipse", "Triangle", "Diamond"]
    private let lineKinds = ["Line", "Arrow", "Curved arrow"]
    private let thicknesses = ["0.75 pt", "1.5 pt", "2.5 pt", "4 pt", "6 pt"]
    /// The outline of a closed selection includes its turning handle below.
    private let turnRoom: CGFloat = 32

    // MARK: Placing

    func testEveryShape() throws {
        startShapes()
        XCTAssertTrue(isOn("Rectangle"), "the rectangle is chosen at first")
        var count = 0
        for kind in closedKinds + lineKinds {
            tap(kind)
            XCTAssertTrue(isOn(kind), "\(kind) is marked as chosen")
            let x = count % 2 == 0 ? 0.1 : 0.6, y = 0.25 + Double(count / 2) * 0.16
            draw(from: (x, y), to: (x + 0.25, y + 0.06))
            count += 1
            expect("\(kind) is placed and selected") { $0.items == count && $0.selectedItems == 1 && $0.strokes == 0 }
            let own = closedKinds.contains(kind) ? "Edit text" : "Line style"
            XCTAssertTrue(app.buttons[own].firstMatch.waitForExistence(timeout: 3), "the menu of \(kind) has \(own)")
        }
        XCTAssertFalse(isOn("Rectangle"), "only one kind is marked")
        shoot("all-kinds")
        tap("Undo")
        expect("undo takes the last one") { $0.items == 6 && $0.selectedItems == 0 }
        tap("Redo")
        expect("redo brings it back") { $0.items == 7 }
        restart()
        waitForEditor()
        expect("all shapes were saved") { $0.items == 7 && $0.kinds.allSatisfy { $0 == "shape" } }
    }

    func testTinyAndBackwardsDrags() throws {
        startShapes()
        pull(place(0.5, 0.5), by: CGVector(dx: 7, dy: 3))
        expect("a tiny drag places nothing") { $0.items == 0 && !$0.canUndo }
        let start = place(0.7, 0.55), end = place(0.4, 0.4)
        pull(start, by: CGVector(dx: end.x - start.x, dy: end.y - start.y))
        expect("a drag up and to the left places one") { $0.items == 1 && $0.selectedItems == 1 }
        waitForSelection("it starts where the drag ended") { abs($0.minX - end.x) < 12 && abs($0.minY - end.y) < 12 }
        let bottom = start.y + turnRoom
        waitForSelection("it ends where the drag began") { abs($0.maxX - start.x) < 12 && abs($0.maxY - bottom) < 12 }
        shoot("backwards")
        onPage(0.2, 0.75).tap()
        expect("a tap beside it only lets go") { $0.items == 1 && $0.selectedItems == 0 }
        tap("Read only")
        draw(from: (0.2, 0.7), to: (0.4, 0.8))
        expect("nothing is placed while reading") { $0.items == 1 }
    }

    func testTapPlacesAShapeOnThePage() throws {
        startShapes()
        onPage(0.5, 0.5).tap()
        expect("a tap places a shape") { $0.items == 1 && $0.selectedItems == 1 }
        tap("Delete")
        expect("it is gone") { $0.items == 0 }
        onPage(0.01, 0.5).tap()
        expect("a tap at the edge places one too") { $0.items == 1 && $0.selectedItems == 1 }
        let left = CGFloat(try state.pageFrame[0])
        shoot("at-the-edge")
        waitForSelection("all of it lies on the page") { $0.minX >= left - 1 }
        XCUIDevice.shared.orientation = .landscapeLeft
        expect("turning the iPad keeps it selected", within: 8) { $0.items == 1 && $0.selectedItems == 1 }
        shoot("landscape")
    }

    // MARK: Changing

    func testLookOfAPlacedShape() throws {
        startShapes()
        draw(from: (0.3, 0.45), to: (0.7, 0.6))
        expect("a shape is there") { $0.items == 1 && $0.selectedItems == 1 }
        choose("Colour 10", in: "Line colour")
        choose("Colour 8", in: "Fill")
        shoot("filled")
        pickLine("4 pt")
        pickLine("Dashed")
        shoot("thick-dashes")
        openLineMenu()
        XCTAssertTrue(menuItem("4 pt").isSelected, "4 pt is ticked")
        XCTAssertFalse(menuItem("1.5 pt").isSelected, "1.5 pt is not ticked any more")
        XCTAssertTrue(menuItem("Dashed").isSelected, "Dashed is ticked")
        closePopover()
        for _ in 0..<4 { tap("Undo") }
        expect("each change was one step, and the shape is still there") { $0.items == 1 && $0.canUndo }
        tap("Undo")
        expect("the fifth takes the shape itself") { $0.items == 0 && !$0.canUndo }
    }

    func testFillCanBeTakenAway() throws {
        startShapes()
        choose("Colour 8", in: "Fill")
        tap("Fill")
        XCTAssertTrue(app.buttons["Colour 8"].firstMatch.waitForExistence(timeout: 5), "the palette opens")
        XCTAssertTrue(app.buttons["Colour 8"].firstMatch.isSelected, "the fill is marked")
        tap("None")
        XCTAssertFalse(app.buttons["Colour 8"].firstMatch.isSelected, "no fill is marked after None")
        closePopover()
        expect("choosing colours changes nothing on the page") { $0.items == 0 && !$0.canUndo }
    }

    func testSettingsStay() throws {
        startShapes()
        tap("Diamond")
        pickLine("6 pt")
        pickLine("Dotted")
        choose("Colour 4", in: "Line colour")
        restart()
        waitForEditor()
        tap("Shapes")
        XCTAssertTrue(app.buttons["Diamond"].firstMatch.waitForExistence(timeout: 5), "the shapes are offered")
        XCTAssertTrue(isOn("Diamond"), "the kind is remembered")
        openLineMenu()
        XCTAssertTrue(menuItem("6 pt").isSelected, "the thickness is remembered")
        XCTAssertTrue(menuItem("Dotted").isSelected, "the dots are remembered")
        closePopover()
        tap("Line colour")
        XCTAssertTrue(app.buttons["Colour 4"].firstMatch.waitForExistence(timeout: 5), "the palette opens")
        XCTAssertTrue(app.buttons["Colour 4"].firstMatch.isSelected, "the colour is remembered")
    }

    func testMoveStretchResizeAndTurn() throws {
        startShapes()
        draw(from: (0.3, 0.35), to: (0.6, 0.45))
        waitForSelection("a shape is selected") { $0.width > 100 }
        let first = selection.frame
        pull(CGPoint(x: first.midX, y: middle(first)), by: CGVector(dx: 0, dy: 130))
        waitForSelection("it moved down") { abs($0.minY - first.minY - 130) < 15 && abs($0.width - first.width) < 5 }

        let moved = selection.frame
        pull(CGPoint(x: moved.maxX, y: middle(moved)), by: CGVector(dx: 80, dy: 0))
        waitForSelection("only its width grew") {
            abs($0.width - moved.width - 80) < 15 && abs($0.height - moved.height) < 5
        }

        let wide = selection.frame
        pull(CGPoint(x: wide.midX, y: wide.maxY), by: CGVector(dx: -200, dy: middle(wide) - wide.maxY))
        waitForSelection("it stands upright after a quarter turn") { abs($0.height - wide.width) < 15 }
        shoot("turned")
        tap("Undo")
        onPage(0.45, 0.5).tap()
        waitForSelection("undo turned it back") { abs($0.width - wide.width) < 5 }

        let flat = selection.frame
        pull(CGPoint(x: flat.maxX, y: flat.maxY - turnRoom), by: CGVector(dx: 90, dy: 40))
        waitForSelection("the corner makes it larger") { $0.width > flat.width + 40 && $0.height > flat.height + 10 }
        openLineMenu()
        XCTAssertEqual(thicknesses.filter { menuItem($0).isSelected }.count, 1, "the menu still shows the thickness")
        shoot("thickness-after-resizing")
    }

    func testTextInAShape() throws {
        startShapes()
        draw(from: (0.2, 0.3), to: (0.55, 0.42))
        expect("a shape is selected") { $0.items == 1 && $0.selectedItems == 1 }
        onPage(0.37, 0.36).tap()
        expect("a tap on the selected shape types into it") { $0.isEditingText }
        app.typeText("Hello")
        shoot("typing")
        onPage(0.85, 0.45).tap()
        expect("a tap beside it ends typing and places nothing") { !$0.isEditingText && $0.items == 1 }
        tap("Undo")
        expect("undo takes the text, not the shape") { $0.items == 1 && $0.canUndo }
        tap("Undo")
        expect("the next undo takes the shape") { $0.items == 0 }
    }

    // MARK: Lines between shapes

    func testArrowFollowsItsShapes() throws {
        startShapes()
        draw(from: (0.1, 0.3), to: (0.3, 0.36))
        draw(from: (0.65, 0.3), to: (0.85, 0.36))
        expect("two shapes are there") { $0.items == 2 }
        tap("Arrow")
        draw(from: (0.305, 0.332), to: (0.645, 0.328))
        expect("the arrow is there") { $0.items == 3 && $0.selectedItems == 1 }
        waitForSelection("it caught the middle of both sides") { $0.height < 3 }
        shoot("attached")
        XCTAssertFalse(app.buttons["Fill"].firstMatch.isEnabled, "a line has nothing to fill")

        onPage(0.2, 0.33).tap()
        XCTAssertTrue(app.buttons["Edit text"].firstMatch.waitForExistence(timeout: 5), "the first shape is selected")
        pull(place(0.2, 0.33), by: CGVector(dx: 0, dy: 300))
        waitForSelection("the shape moved") { $0.minY > self.place(0.2, 0.3).y + 250 }
        let middle = place(0.475, 0.33)
        screen(CGPoint(x: middle.x, y: middle.y + 150)).tap()
        waitForSelection("the arrow went along") { abs($0.height - 300) < 20 }

        tap("Line style")
        menuItem("Curved arrow").tap()
        expect("the arrow is still selected") { $0.items == 3 && $0.selectedItems == 1 }
        tap("Line style")
        XCTAssertTrue(menuItem("Curved arrow").isSelected, "it is a curved arrow now")
        closePopover()
        shoot("curved")
        let old = selection.frame
        pull(CGPoint(x: old.maxX, y: old.minY), by: CGVector(dx: -70, dy: 90))
        waitForSelection("its end can be dragged away") { $0.height < old.height - 60 && $0.width < old.width - 40 }
    }

    func testShortLineBesideAShape() throws {
        startShapes()
        draw(from: (0.2, 0.4), to: (0.5, 0.5))
        expect("a shape is there") { $0.items == 1 && $0.selectedItems == 1 }
        onPage(0.8, 0.75).tap()
        tap("Line")
        // Both ends are near the middle of the same side.
        let side = place(0.5, 0.45)
        pull(CGPoint(x: side.x, y: side.y - 9), by: CGVector(dx: 0, dy: 19))
        expect("the line is placed") { $0.items == 2 }
        waitForSelection("it has a length") { max($0.width, $0.height) > 8 }
    }

    // MARK: Ink that becomes a shape

    func testDrawAndHold() throws {
        startInNotebook()
        XCTAssertLessThan(tiltAfterDrawing(holding: 1.2), 8, "a held line becomes level")
        shoot("held")
        tap("Undo")
        expect("undo takes the line at once") { $0.strokes == 0 }
        tap("Pen")
        tap("Fountain pen")
        let toggle = app.switches["Draw and hold for shapes"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "the switch is in the pen settings")
        XCTAssertEqual(toggle.value as? String, "1", "it is on at first")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "0", "it is off")
        closePopover()
        XCTAssertGreaterThan(tiltAfterDrawing(holding: 1.2), 14, "with the switch off the line stays as drawn")
    }

    func testShapePen() throws {
        startInNotebook()
        tap("Shape pen")
        XCTAssertTrue(isOn("Shape pen"), "the shape pen is marked")
        XCTAssertFalse(isOn("Ball pen"), "the ball pen is not")
        XCTAssertLessThan(tiltAfterDrawing(holding: 0), 8, "the shape pen makes the line level without holding")
        shoot("shape-pen")
        tap("Undo")
        expect("the line is gone") { $0.strokes == 0 }
        tap("Pen")
        XCTAssertTrue(isOn("Shape pen"), "it is still in hand")
        tap("Ball pen")
        XCTAssertGreaterThan(tiltAfterDrawing(holding: 0), 14, "the ball pen leaves the line as drawn")
        tap("Pen")
        tap("Shape pen")
        restart()
        waitForEditor()
        XCTAssertTrue(app.buttons["Shape pen"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(isOn("Shape pen"), "it is remembered")
    }

    // MARK: Helpers

    private var selection: XCUIElement { app.descendants(matching: .any)["Selection"].firstMatch }

    private func startShapes() {
        startInNotebook()
        tap("Shapes")
        expect("the shapes tool is in hand") { $0.tool == "shapes" }
        XCTAssertTrue(app.buttons["Diamond"].firstMatch.waitForExistence(timeout: 5), "its options show")
    }

    private func isOn(_ label: String) -> Bool { app.buttons[label].firstMatch.isSelected }

    /// Draws a line that falls by 24 points over 330, selects it, and returns how much it falls on the page.
    private func tiltAfterDrawing(holding: TimeInterval) -> CGFloat {
        let start = place(0.2, 0.5), end = CGPoint(x: start.x + 330, y: start.y + 24)
        screen(start).press(forDuration: 0.05, thenDragTo: screen(end), withVelocity: .default,
                            thenHoldForDuration: holding)
        expect("the line is on the page") { $0.strokes == 1 }
        tap("Lasso")
        tap("Rectangle")
        screen(CGPoint(x: start.x - 40, y: start.y - 50))
            .press(forDuration: 0.05, thenDragTo: screen(CGPoint(x: end.x + 40, y: end.y + 50)))
        expect("the line is selected") { $0.selectedStrokes == 1 }
        return selection.exists ? selection.frame.height - turnRoom : .nan
    }

    private func choose(_ color: String, in button: String) {
        tap(button)
        tap(color)
        XCTAssertTrue(app.buttons[color].firstMatch.isSelected, "\(color) is marked under \(button)")
        closePopover()
    }

    private func openLineMenu() {
        tap("Line thickness and dashes")
        XCTAssertTrue(menuItem("4 pt").waitForExistence(timeout: 5), "the line menu opens")
    }

    private func pickLine(_ choice: String) {
        openLineMenu()
        menuItem(choice).tap()
    }

    /// Menus are lists. The pill has buttons with the same names.
    private func menuItem(_ label: String) -> XCUIElement { app.collectionViews.buttons[label].firstMatch }

    /// Taps far away from it.
    private func closePopover() {
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        _ = probe.waitForExistence(timeout: 3)
    }

    /// A place on the page as a point of the window.
    private func place(_ x: Double, _ y: Double) -> CGPoint {
        let frame = (try? state.pageFrame) ?? [0, 0, 800, 1000]
        return CGPoint(x: frame[0] + x * frame[2], y: frame[1] + y * frame[3])
    }

    private func screen(_ point: CGPoint) -> XCUICoordinate {
        app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: point.x, dy: point.y))
    }

    private func pull(_ point: CGPoint, by way: CGVector) {
        screen(point).press(forDuration: 0.1, thenDragTo: screen(CGPoint(x: point.x + way.dx, y: point.y + way.dy)))
    }

    /// Height of the middle of a closed shape.
    private func middle(_ frame: CGRect) -> CGFloat { (frame.minY + frame.maxY - turnRoom) / 2 }

    private func waitForSelection(_ what: String, line: UInt = #line, _ condition: (CGRect) -> Bool) {
        let end = Date().addingTimeInterval(5)
        repeat {
            if selection.exists, condition(selection.frame) { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < end
        XCTFail("\(what). The selection is at \(selection.exists ? "\(selection.frame)" : "no place")", line: line)
    }
}
