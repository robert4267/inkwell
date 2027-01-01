import CoreContracts
import CoreGraphics
@testable import UI
import UIKit
import XCTest

/// Toolbar, tabs and timer.
@MainActor
final class FixChromeTests: XCTestCase {
    private func makeModel() throws -> EditorModel {
        let model = try EditorModel()
        model.layout(in: CGSize(width: 820, height: 1046))
        return model
    }

    private func stroke(_ tool: InkTool) -> Stroke {
        let points = (0...10).map { i in
            StrokePoint(x: 100 + Float(i) * 5, y: 200, force: 0.5, altitude: 1, azimuth: 0, rollAngle: 0,
                        timestamp: Double(i) / 60)
        }
        return Stroke(style: InkStyle(tool: tool, color: .black, width: 2), points: points)
    }

    func testAToolChosenWhileDraggingLeavesNoOutline() throws {
        let model = try makeModel()
        let path = [CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 180)]
        model.send(.select(.lasso))
        model.inkInput(didTrace: path, phase: .began)
        XCTAssertFalse(model.trace.lasso.isEmpty)
        model.send(.select(.pen))
        model.inkInput(didTrace: [], phase: .ended)
        XCTAssertTrue(model.trace.lasso.isEmpty)

        model.send(.select(.shapes))
        model.inkInput(didTrace: path, phase: .began)
        XCTAssertNotNil(model.trace.draft)
        model.send(.select(.pen))
        model.inkInput(didTrace: [], phase: .cancelled)
        XCTAssertNil(model.trace.draft)
        XCTAssertTrue(model.page.items.isEmpty)
    }

    func testCloseOthersKeepsTheOneInFront() throws {
        let model = try makeModel()
        model.open(.temporary(title: "Two"))
        let front = model.document
        model.open(.temporary(title: "Three"))
        model.open(front)
        model.closeOthers()
        XCTAssertEqual(model.workspace.documents.map(\.title), ["Two"])
        XCTAssertTrue(model.document === front)
    }

    func testClearingOnlyOneKind() throws {
        let model = try makeModel()
        model.perform(model.page.appending(PageItem(frame: CGRect(x: 10, y: 10, width: 50, height: 50),
                                                    content: .shape(ShapeItem(kind: .rectangle)))))
        for tool in [InkTool.ballPen, .highlighter, .ballPen] { model.perform(model.page.appending(stroke(tool))) }
        model.clearPage(.highlighter)
        XCTAssertEqual(model.page.strokes.map(\.style.tool), [.ballPen, .ballPen])
        model.undo()
        XCTAssertEqual(model.page.strokes.map(\.style.tool), [.ballPen, .highlighter, .ballPen])
        model.clearPage(.writing)
        XCTAssertTrue(model.page.strokes.isEmpty)
        XCTAssertEqual(model.page.items.count, 1)
    }

    func testPastingNothingSaysSo() throws {
        let model = try makeModel()
        UIPasteboard.general.items = []
        try XCTSkipIf(model.canPaste, "another test copied something")
        model.pasteNewest()
        XCTAssertEqual(model.media.problem, MediaSession.nothingToPaste)
    }

    func testTimerGoesOnWithoutItsPanelAndEnds() async throws {
        let model = try makeModel()
        model.showsTimer = true
        model.timer.change {
            $0.setDuration(.seconds(1))
            $0.start(at: .now)
        }
        model.showsTimer = false
        XCTAssertTrue(model.timer.clock.isRunning)
        try await Task.sleep(for: .seconds(3))
        XCTAssertTrue(model.timer.hasEnded)
        XCTAssertEqual(model.timer.endings, 1)
        XCTAssertFalse(model.timer.clock.isRunning)
        model.timer.change { $0.reset() }
        XCTAssertFalse(model.timer.hasEnded)
    }

    func testAPausedTimerDoesNotEnd() async throws {
        let timer = PageTimer()
        timer.change {
            $0.setDuration(.seconds(1))
            $0.start(at: .now)
        }
        timer.change { $0.pause(at: .now) }
        try await Task.sleep(for: .seconds(2))
        XCTAssertFalse(timer.hasEnded)
        XCTAssertEqual(timer.endings, 0)
    }
}
