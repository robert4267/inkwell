import CoreContracts
@testable import InkEngine
@testable import UI
import XCTest

/// Scribbling over items, erasing shapes, turning with undo, loops, order and lining up while resizing.
@MainActor
final class FixSelectionTests: XCTestCase {
    private func makeModel() throws -> EditorModel {
        let model = try EditorModel()
        model.layout(in: CGSize(width: 820, height: 1046))
        return model
    }

    /// Fourteen passes, 70 wide and 28 high, in a little over two seconds.
    private func scribble(x: Float, y: Float) -> Stroke {
        let points = (0..<280).map { i in
            let pass = i / 20, t = Float(i % 20) / 19
            let along = pass.isMultiple(of: 2) ? t : 1 - t
            return StrokePoint(x: x - 35 + along * 70, y: y - 14 + Float(i) / 279 * 28, force: 0.5, altitude: 1,
                               azimuth: 0, rollAngle: 0, timestamp: Double(i) / 120)
        }
        return Stroke(style: InkStyle(tool: .ballPen, color: .black, width: 2), points: points)
    }

    // MARK: Scribble

    func testScribbleTakesInkAndItemsInOneStep() throws {
        let model = try makeModel()
        let word = RichInk.line(180, 200, 220, 203)
        let shape = RichInk.shape(.ellipse, CGRect(x: 180, y: 192, width: 40, height: 16))
        let arrow = RichInk.arrow(from: CGPoint(x: 220, y: 200), to: CGPoint(x: 400, y: 300), shape.id)
        model.perform(model.page.appending(word))
        for item in [shape, arrow] { model.perform(model.page.appending(item)) }
        let before = model.page

        model.inkInput(didFinish: scribble(x: 200, y: 200))
        XCTAssertTrue(model.page.strokes.isEmpty)
        XCTAssertEqual(model.page.items.map(\.id), [arrow.id], "the arrow only lets go")
        guard case .shape(let line)? = model.page.items.first?.content else { return XCTFail("no arrow") }
        XCTAssertNil(line.startItem)
        model.undo()
        XCTAssertEqual(model.page, before)
    }

    // MARK: Eraser

    func testWholeStrokeEraserTakesShapesByTheirLine() {
        let box = RichInk.shape(.rectangle, CGRect(x: 100, y: 100, width: 100, height: 60))
        let arrow = RichInk.arrow(from: CGPoint(x: 200, y: 130), to: CGPoint(x: 400, y: 130), box.id)
        let text = RichInk.text(CGRect(x: 80, y: 110, width: 60, height: 40))
        let page = RichInk.page(items: [box, arrow, text])
        let eraser = StrokeEraser(shaper: StrokeShaper())
        func left(_ path: [CGPoint], _ mode: EraserSettings.Mode, _ target: EraserSettings.Target = .everything) -> [ItemID] {
            let edit = eraser.erase(page, along: path, settings: EraserSettings(mode: mode, radius: 5, target: target))
            return RichInk.apply(edit, to: page).items.map(\.id)
        }
        let across = [CGPoint(x: 90, y: 130), CGPoint(x: 110, y: 130)]
        XCTAssertEqual(left(across, .stroke), [arrow.id, text.id])
        XCTAssertEqual(left(across, .standard), page.items.map(\.id), "only whole strokes")
        XCTAssertEqual(left(across, .stroke, .highlighter), page.items.map(\.id))
        XCTAssertEqual(left([CGPoint(x: 150, y: 130)], .stroke), page.items.map(\.id), "inside is not on the line")
        XCTAssertEqual(left([CGPoint(x: 300, y: 133)], .stroke), [box.id, text.id])
    }

    // MARK: Turning

    func testUndoWorksAfterTurningThePage() throws {
        let model = try makeModel()
        let box = RichInk.shape(.rectangle, CGRect(x: 100, y: 100, width: 80, height: 40))
        let arrow = RichInk.arrow(from: CGPoint(x: 180, y: 120), to: CGPoint(x: 400, y: 300), box.id)
        model.perform(model.page.appending(RichInk.line(50, 60, 150, 80)))
        model.perform(model.page.appending(box))
        model.perform(model.page.appending(arrow))
        model.replace(box.with(frame: box.frame.offsetBy(dx: 30, dy: 20)))
        let full = PageTurner.turned(model.page)
        model.undo()
        let less = PageTurner.turned(model.page)
        model.redo()

        model.turnPages([model.page.id])
        XCTAssertTrue(model.canUndo)
        assertSamePlaces(model.page, full)
        model.undo()
        assertSamePlaces(model.page, less)
        model.redo()
        assertSamePlaces(model.page, full)
        for _ in 0..<4 { model.undo() }
        XCTAssertTrue(model.page.strokes.isEmpty && model.page.items.isEmpty)
        XCTAssertEqual(model.page.size, full.size)
        XCTAssertFalse(model.canUndo)
    }

    private func assertSamePlaces(_ page: PageDocument, _ other: PageDocument, line: UInt = #line) {
        XCTAssertEqual(page.size, other.size, line: line)
        XCTAssertEqual(page.paper, other.paper, line: line)
        XCTAssertEqual(page.strokes, other.strokes, line: line)
        XCTAssertEqual(page.items.map(\.id), other.items.map(\.id), line: line)
        for (a, b) in zip(page.items, other.items) {
            XCTAssertEqual(a.frame.minX, b.frame.minX, accuracy: 0.01, line: line)
            XCTAssertEqual(a.frame.minY, b.frame.minY, accuracy: 0.01, line: line)
            XCTAssertEqual(a.frame.width, b.frame.width, accuracy: 0.01, line: line)
            XCTAssertEqual(a.frame.height, b.frame.height, accuracy: 0.01, line: line)
        }
    }

    // MARK: Loop

    func testRestingOnTheLineOfALoopSelects() throws {
        let model = try makeModel()
        let word = RichInk.line(180, 200, 240, 205)
        model.inkInput(didFinish: word)
        model.inkInput(didFinish: RichInk.stroke(RichInk.ellipse(SIMD2(210, 200), 60, 30)))
        let now = ProcessInfo.processInfo.systemUptime
        XCTAssertEqual(model.input.takesRest?(CGPoint(x: 272, y: 200), now), true)
        XCTAssertEqual(model.selection?.strokes, [word.id])
        XCTAssertEqual(model.page.strokes.map(\.id), [word.id])
        XCTAssertEqual(model.input.takesRest?(CGPoint(x: 210, y: 200), now), false, "the loop is used up")
    }

    func testALateOrDistantRestDoesNotSelect() throws {
        for (x, delay) in [(210.0, 3.0), (330.0, 0.0)] {
            let model = try makeModel()
            model.inkInput(didFinish: RichInk.line(180, 200, 240, 205))
            model.inkInput(didFinish: RichInk.stroke(RichInk.ellipse(SIMD2(210, 200), 60, 30)))
            let landed = ProcessInfo.processInfo.systemUptime + delay
            XCTAssertEqual(model.input.takesRest?(CGPoint(x: x, y: 200), landed), false)
            XCTAssertNil(model.selection)
            XCTAssertEqual(model.page.strokes.count, 2)
        }
    }

    // MARK: Order

    func testOrderIsOfferedOnlyWhenItChangesSomething() throws {
        let model = try makeModel()
        let boxes = [100.0, 200, 300].map { RichInk.shape(.rectangle, CGRect(x: $0, y: 100, width: 50, height: 50)) }
        for box in boxes { model.perform(model.page.appending(box)) }
        XCTAssertFalse(model.canReorderSelection(toFront: true), "nothing is selected")
        model.select(items: [boxes[2].id])
        XCTAssertFalse(model.canReorderSelection(toFront: true))
        XCTAssertTrue(model.canReorderSelection(toFront: false))
        model.reorderSelection(toFront: false)
        XCTAssertTrue(model.canReorderSelection(toFront: true))
        XCTAssertFalse(model.canReorderSelection(toFront: false))
    }

    // MARK: Hand beside the pencil

    func testAPencilOnTheSelectionKeepsFingersAway() throws {
        let input = try makeModel().input
        XCTAssertFalse(input.isRejectingFingers)
        input.overlayPencil(isDown: true)
        XCTAssertTrue(input.isRejectingFingers)
        input.overlayPencil(isDown: false)
        XCTAssertTrue(input.isRejectingFingers, "the hand leaves a little later")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
        XCTAssertFalse(input.isRejectingFingers)
    }

    // MARK: Lining up

    func testResizingMeetsTheEdgeOfAnotherItem() throws {
        let frame = SelectionFrame(rect: CGRect(x: 100, y: 100, width: 100, height: 50))
        let other = CGRect(x: 250, y: 400, width: 60, height: 60)
        func pull(_ handle: SelectionHandle, _ dx: CGFloat, _ dy: CGFloat) -> (rect: CGRect, guides: [SnapGuide]) {
            let snap = Snapping.resize(frame, handle, by: CGVector(dx: dx, dy: dy), minimum: 16, with: [other],
                                       page: CGSize(width: 1000, height: 1000), reach: 6)
            return (frame.rect.applying(frame.resizing(handle, by: snap.delta, minimum: 16)), snap.guides)
        }
        let side = pull(.right, 47, 9)
        XCTAssertEqual(side.rect.maxX, 250, accuracy: 0.01)
        XCTAssertEqual(side.rect.height, 50, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(side.guides.first).from.x, 250)

        let corner = pull(.bottomRight, 48, 24)
        XCTAssertEqual(corner.rect.maxX, 250, accuracy: 0.01)
        XCTAssertEqual(corner.rect.width / corner.rect.height, 2, accuracy: 0.001, "it keeps its proportions")

        let free = pull(.right, 20, 0)
        XCTAssertEqual(free.rect.maxX, 220, accuracy: 0.01)
        XCTAssertTrue(free.guides.isEmpty)
    }
}
