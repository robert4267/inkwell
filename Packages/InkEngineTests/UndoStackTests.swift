import CoreContracts
import CoreGraphics
import XCTest
@testable import InkEngine

final class UndoStackTests: XCTestCase {
    private func stroke(id: StrokeID = StrokeID(), force: Float = 0.5, pointCount: Int = 2) -> Stroke {
        Stroke(id: id, style: InkStyle(tool: .ballPen, color: .black, width: 2),
               points: (0..<pointCount).map {
                   StrokePoint(x: Float($0), y: 0, force: force, altitude: 1, azimuth: 0,
                               rollAngle: 0, timestamp: Double($0) / 240)
               })
    }

    private let empty = PageDocument(size: CGSize(width: 100, height: 100))

    private func apply(_ edits: [PageEdit], to page: PageDocument) -> PageDocument {
        edits.reduce(page) { $0.applying($1) }
    }

    func testUndoAndRedoWalkThroughHistory() {
        var history = UndoStack()
        var pages = [empty]
        for _ in 0..<3 {
            let edit = pages[pages.count - 1].appending(stroke())
            history.record(edit)
            pages.append(pages[pages.count - 1].applying(edit))
        }
        var page = pages[3]
        for expected in [pages[2], pages[1], pages[0]] {
            page = apply(history.undo(), to: page)
            XCTAssertEqual(page, expected)
        }
        XCTAssertFalse(history.canUndo)
        XCTAssertEqual(history.undo(), [])
        for expected in [pages[1], pages[2], pages[3]] {
            page = apply(history.redo(), to: page)
            XCTAssertEqual(page, expected)
        }
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.redo(), [])
    }

    func testRecordingClearsRedoAndIgnoresEmptyEdits() {
        var history = UndoStack()
        history.record(PageEdit())
        XCTAssertFalse(history.canUndo)
        history.record(empty.appending(stroke()))
        _ = history.undo()
        XCTAssertTrue(history.canRedo)
        history.record(PageEdit())
        XCTAssertTrue(history.canRedo)
        history.record(empty.appending(stroke()))
        XCTAssertFalse(history.canRedo)
    }

    func testGroupIsOneStep() {
        let original = stroke(), left = stroke(), right = stroke()
        let start = PageDocument(size: empty.size, strokes: [original, stroke()])
        let split = PageEdit(removals: [.init(index: 0, stroke: original)],
                             insertions: [.init(index: 0, stroke: left), .init(index: 1, stroke: right)])
        let trim = PageEdit(removals: [.init(index: 1, stroke: right)])
        let finish = start.applying(split).applying(trim)

        var history = UndoStack()
        history.beginGroup()
        history.record(split)
        history.record(trim)
        XCTAssertTrue(history.canUndo)
        history.endGroup()

        XCTAssertEqual(apply(history.undo(), to: finish), start)
        XCTAssertFalse(history.canUndo)
        XCTAssertEqual(apply(history.redo(), to: start), finish)
    }

    func testEmptyGroupLeavesNoStepAndUndoClosesAnOpenGroup() {
        var history = UndoStack()
        history.beginGroup()
        history.endGroup()
        XCTAssertFalse(history.canUndo)

        history.beginGroup()
        history.record(empty.appending(stroke()))
        XCTAssertEqual(history.undo().count, 1)
        XCTAssertFalse(history.canUndo)
        XCTAssertTrue(history.canRedo)
    }

    func testByteCapDropsOldestButKeepsNewest() {
        let pointCount = 1000
        let strokeBytes = pointCount * MemoryLayout<StrokePoint>.stride
        var history = UndoStack(byteLimit: strokeBytes * 5 / 2)
        let strokes = (0..<4).map { _ in stroke(pointCount: pointCount) }
        for s in strokes { history.record(empty.appending(s)) }
        XCTAssertEqual(history.undo().first?.removals.first?.stroke.id, strokes[3].id)
        XCTAssertEqual(history.undo().first?.removals.first?.stroke.id, strokes[2].id)
        XCTAssertFalse(history.canUndo)

        var tiny = UndoStack(byteLimit: 1)
        tiny.record(empty.appending(strokes[0]))
        tiny.record(empty.appending(strokes[1]))
        XCTAssertEqual(tiny.undo().first?.removals.first?.stroke.id, strokes[1].id)
        XCTAssertFalse(tiny.canUndo)
    }

    func testReplaceStrokeUpdatesBothDirections() {
        let draft = stroke(force: 0.3)
        let revised = stroke(id: draft.id, force: 0.9)
        var history = UndoStack()
        history.record(empty.appending(draft))
        history.replaceStroke(revised)
        XCTAssertEqual(history.undo().first?.removals.first?.stroke, revised)

        let again = stroke(id: draft.id, force: 0.7)
        history.replaceStroke(again)
        XCTAssertEqual(apply(history.redo(), to: empty).strokes, [again])
    }
}
