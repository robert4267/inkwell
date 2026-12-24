import CoreContracts
@testable import InkEngine
import SwiftUI
@testable import UI
import XCTest

/// The joined editor: page edits, selection, pages and tabs through `EditorModel`.
@MainActor
final class EditorModelTests: XCTestCase {
    private func makeModel() throws -> EditorModel {
        let model = try EditorModel()
        model.layout(in: CGSize(width: 820, height: 1046))
        return model
    }

    private func line(_ x: Float, _ y: Float, to endX: Float, _ endY: Float, tool: InkTool = .ballPen) -> Stroke {
        let points = (0...20).map { i in
            let t = Float(i) / 20
            return StrokePoint(x: x + (endX - x) * t, y: y + (endY - y) * t, force: 0.5, altitude: 1,
                               azimuth: 0, rollAngle: 0, timestamp: Double(i) / 60)
        }
        return Stroke(style: InkStyle(tool: tool, color: .black, width: 2), points: points)
    }

    private func box(_ x: CGFloat, _ y: CGFloat) -> PageItem {
        PageItem(frame: CGRect(x: x, y: y, width: 80, height: 60), content: .shape(ShapeItem(kind: .rectangle)))
    }

    private func dot(_ x: Float, _ y: Float, seconds: Double) -> Stroke {
        let points = (0...10).map { i in
            StrokePoint(x: x, y: y, force: 0.5, altitude: 1, azimuth: 0, rollAngle: 0,
                        timestamp: Double(i) / 10 * seconds)
        }
        return Stroke(style: InkStyle(tool: .ballPen, color: .black, width: 2), points: points)
    }

    func testRestingInsideALoopSelectsItsContent() throws {
        let model = try makeModel()
        let word = line(180, 200, to: 240, 205)
        let loop = RichInk.stroke(RichInk.ellipse(SIMD2(210, 200), 60, 30))
        model.inkInput(didFinish: word)
        model.inkInput(didFinish: loop)
        XCTAssertEqual(model.page.strokes.map(\.id), [word.id, loop.id])
        model.inkInput(didFinish: dot(210, 215, seconds: 0.5))
        XCTAssertEqual(model.page.strokes.map(\.id), [word.id], "the loop and the resting dot are gone")
        XCTAssertEqual(model.selection?.strokes, [word.id])
        XCTAssertEqual(model.tools.kind, .lasso)
    }

    func testAQuickDotInsideALoopStaysInk() throws {
        let model = try makeModel()
        model.inkInput(didFinish: line(180, 200, to: 240, 205))
        model.inkInput(didFinish: RichInk.stroke(RichInk.ellipse(SIMD2(210, 200), 60, 30)))
        model.inkInput(didFinish: dot(210, 215, seconds: 0.1))
        XCTAssertEqual(model.page.strokes.count, 3)
        XCTAssertNil(model.selection)
    }

    func testToolSettingsAreRemembered() throws {
        let name = "EditorModelTests.tools"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let color = InkColor(red: 0.2, green: 0.4, blue: 0.6)
        let model = try EditorModel(defaults: defaults)
        model.send(.selectPen(.brushPen))
        model.send(.editPenWidth(slot: 0, 3.5))
        model.send(.replacePenColor(slot: 1, color))
        model.send(.setEraser(EraserSettings(mode: .stroke, radius: 12, autoDeselect: true)))
        model.send(.setLasso(LassoSettings(shape: .rectangle, filter: [.images, .text])))
        model.setOption(\.scribbleToErase, false)
        model.send(.select(.eraser))

        let next = try EditorModel(defaults: defaults).tools
        XCTAssertEqual(next.preset, model.tools.preset)
        XCTAssertEqual(next.penStyle.color, color)
        XCTAssertEqual(next.preset.colors.count, ToolState.inkColors.count)
        XCTAssertEqual(next.eraser, model.tools.eraser)
        XCTAssertEqual(next.lasso, model.tools.lasso)
        XCTAssertFalse(next.scribbleToErase)
        XCTAssertEqual(next.kind, .pen, "the app opens with the pen in hand")
    }

    func testMovingAndReplacingQuickColors() {
        var tools = ToolState()
        let old = tools.preset.colors, new = InkColor(red: 0.3, green: 0.3, blue: 0.9)
        tools.reduce(.movePenColor(from: 0, to: 2))
        XCTAssertEqual(tools.preset.colors, [old[1], old[2], old[0], old[3]])
        tools.reduce(.replacePenColor(slot: 3, new))
        XCTAssertEqual(tools.preset.colors, [old[1], old[2], old[0], new])
        tools.reduce(.replacePenColor(slot: 0, new))
        XCTAssertEqual(tools.preset.colors[0], old[1], "a colour is never in the row twice")
        XCTAssertEqual(tools.penStyle.color, new)
        tools.reduce(.movePenColor(from: 9, to: 0))
        XCTAssertEqual(tools.preset.colors.count, 4)
    }

    func testAllTapeAtOnce() throws {
        let model = try makeModel()
        let word = line(100, 100, to: 200, 100)
        for stroke in [word, line(100, 200, to: 200, 200, tool: .tape), line(100, 300, to: 200, 300, tool: .tape)] {
            model.inkInput(didFinish: stroke)
        }
        XCTAssertTrue(model.hasTape)
        model.revealAllTape()
        XCTAssertEqual(model.page.strokes.filter(TapeEditor.isRevealed).count, 2)
        model.hideAllTape()
        XCTAssertEqual(model.page.strokes.filter(TapeEditor.isRevealed).count, 0)
        model.removeAllTape()
        XCTAssertEqual(model.page.strokes, [word])
        XCTAssertFalse(model.hasTape)
        model.undo()
        XCTAssertEqual(model.page.strokes.count, 3)
    }

    func testUnreadableToolSettingsKeepTheirDefaults() throws {
        let data = Data(#"{"pen": "?", "fingerDraws": true}"#.utf8)
        let tools = try JSONDecoder().decode(ToolState.self, from: data)
        var expected = ToolState()
        expected.fingerDraws = true
        XCTAssertEqual(tools, expected)
    }

    func testWritingUndoAndRedo() throws {
        let model = try makeModel()
        let first = line(100, 100, to: 300, 100), second = line(100, 200, to: 300, 200)
        model.inkInput(didFinish: first)
        model.inkInput(didFinish: second)
        XCTAssertEqual(model.page.strokes, [first, second])
        XCTAssertEqual(try model.document.session.page(model.page.id), model.page)
        model.undo()
        XCTAssertEqual(model.page.strokes, [first])
        XCTAssertTrue(model.canRedo)
        model.redo()
        XCTAssertEqual(model.page.strokes, [first, second])
        XCTAssertFalse(model.canRedo)
    }

    func testMovingASelectionIsOneUndoStep() throws {
        let model = try makeModel()
        let stroke = line(100, 100, to: 200, 100), item = box(100, 150)
        model.inkInput(didFinish: stroke)
        model.insert(item)
        let before = model.page
        model.select(items: [item.id], strokes: [stroke.id])
        for step in 1...10 { model.transformSelection(CGAffineTransform(translationX: CGFloat(step) * 3, y: 0)) }
        XCTAssertEqual(model.page, before, "nothing is stored while dragging")
        model.commitSelectionTransform()
        XCTAssertEqual(model.page.items[0].frame.minX, 130)
        XCTAssertEqual(model.page.strokes[0].points[0].x, 130)
        XCTAssertEqual(model.selection?.items, [item.id])
        XCTAssertFalse(model.isTransformingSelection)
        model.undo()
        XCTAssertEqual(model.page, before)
    }

    func testCopyAndPasteToAnotherPage() throws {
        let model = try makeModel()
        let stroke = line(100, 100, to: 200, 100), item = box(100, 150)
        model.inkInput(didFinish: stroke)
        model.insert(item)
        model.select(items: [item.id], strokes: [stroke.id])
        model.copySelection()
        model.addPage()
        XCTAssertEqual(model.document.currentIndex, 1)
        XCTAssertTrue(model.page.strokes.isEmpty)
        model.paste(at: CGPoint(x: 300, y: 300))
        XCTAssertEqual(model.page.strokes.count, 1)
        XCTAssertEqual(model.page.items.count, 1)
        XCTAssertNotEqual(model.page.strokes[0].id, stroke.id)
        XCTAssertEqual(model.selection?.bounds.midX ?? 0, 300, accuracy: 1)
        XCTAssertEqual(model.tools.kind, .lasso)
        model.goToPage(0)
        XCTAssertEqual(model.page.strokes, [stroke])
        XCTAssertNil(model.selection)
    }

    func testEachPageKeepsItsUndoHistory() throws {
        let model = try makeModel()
        let stroke = line(100, 100, to: 200, 100)
        model.inkInput(didFinish: stroke)
        model.addPage()
        XCTAssertFalse(model.canUndo)
        model.goToPage(0)
        XCTAssertTrue(model.canUndo)
        model.undo()
        XCTAssertTrue(model.page.strokes.isEmpty)
    }

    func testDeletingAndMovingPages() throws {
        let model = try makeModel()
        let first = model.page.id
        model.addPage()
        let second = model.page.id
        model.addPage()
        let third = model.page.id
        model.movePage(third, to: 0)
        XCTAssertEqual(model.document.pages.map(\.id), [third, first, second])
        XCTAssertEqual(model.document.currentIndex, 0)
        model.deletePage(third)
        XCTAssertEqual(model.page.id, first)
        model.deletePage(second)
        model.deletePage(first)
        XCTAssertEqual(model.document.pages.map(\.id), [first], "the last page stays")
        XCTAssertEqual(model.page.id, first)
    }

    func testTabsKeepTheirPlace() throws {
        let model = try makeModel()
        let notebook = model.document
        model.addPage()
        let page = model.page.id
        model.open(.temporary(title: "Notebook 2"))
        XCTAssertFalse(model.document === notebook)
        model.close(model.document)
        XCTAssertTrue(model.document === notebook)
        XCTAssertEqual(model.page.id, page)
        var didCloseLast = false
        model.closeLast = { didCloseLast = true }
        model.close(notebook)
        XCTAssertTrue(didCloseLast)
        XCTAssertTrue(model.document === notebook, "the window decides what happens to the last tab")
    }

    func testScribbleErasesWhatItCovers() throws {
        let model = try makeModel()
        let word = line(100, 100, to: 160, 100), other = line(100, 300, to: 160, 300)
        model.inkInput(didFinish: word)
        model.inkInput(didFinish: other)
        // Ten fast passes across the word.
        let points = (0..<120).map { i in
            let pass = i / 12, t = Float(i % 12) / 11
            let along = pass.isMultiple(of: 2) ? t : 1 - t
            return StrokePoint(x: 95 + along * 70, y: 96 + Float(i) / 119 * 8, force: 0.5, altitude: 1,
                               azimuth: 0, rollAngle: 0, timestamp: Double(i) * 0.8 / 120)
        }
        model.inkInput(didFinish: Stroke(style: word.style, points: points))
        XCTAssertEqual(model.page.strokes, [other])
        model.undo()
        XCTAssertEqual(model.page.strokes, [word, other])
    }

    func testEmptyTextBoxDisappears() throws {
        let model = try makeModel()
        model.send(.select(.text))
        model.inkInput(didTapAt: CGPoint(x: 200, y: 200))
        let item = try XCTUnwrap(model.page.items.first)
        XCTAssertEqual(model.editingItem, item.id)
        model.finishEditing(with: item)
        XCTAssertTrue(model.page.items.isEmpty)
        XCTAssertNil(model.editingItem)
    }

    // MARK: Touches

    /// Shows the whole editor and tells which touches reach the canvas.
    private func show(_ model: EditorModel) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: EditorScreen(model: model, version: "test"))
        window.makeKeyAndVisible()
        settle(window)
        return window
    }

    private func settle(_ window: UIWindow) {
        for _ in 0..<6 {
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        }
    }

    private func host(in view: UIView) -> CanvasHostView? {
        if let host = view as? CanvasHostView { return host }
        for child in view.subviews { if let found = host(in: child) { return found } }
        return nil
    }

    private func reachesCanvas(_ page: CGPoint, _ model: EditorModel, _ window: UIWindow) throws -> Bool {
        let canvas = try XCTUnwrap(host(in: window))
        let point = canvas.convert(model.camera.transform.toView(page), to: window)
        let hit = try XCTUnwrap(window.hitTest(point, with: nil), "nothing at \(point)")
        return hit.isDescendant(of: canvas)
    }

    func testTouchesBesideTheOverlaysReachTheCanvas() throws {
        let model = try makeModel()
        let window = try show(model)
        defer { window.isHidden = true }
        let free = [CGPoint(x: 100, y: 400), CGPoint(x: 300, y: 500), CGPoint(x: 500, y: 300)]
        func check(_ state: String) throws {
            settle(window)
            for point in free { XCTAssertTrue(try reachesCanvas(point, model, window), "\(state), \(point)") }
        }
        try check("writing")

        model.insert(box(260, 380))
        try check("with a selection")
        XCTAssertFalse(try reachesCanvas(CGPoint(x: 300, y: 410), model, window), "the selection takes its own touches")

        model.clearSelection()
        model.ruler = .level(at: CGPoint(x: 300, y: 300), zoom: model.camera.transform.zoom)
        try check("with a ruler")
        model.ruler = nil

        model.showsTimer = true
        try check("with the timer")
        model.showsTimer = false

        model.send(.select(.laser))
        try check("with the laser")
    }

    func testZoomWindowReachesTheBottomEdge() throws {
        let model = try makeModel()
        let window = try show(model)
        defer { window.isHidden = true }
        model.showsZoomWindow = true
        settle(window)
        settle(window)
        func find(_ view: UIView) -> ZoomWindowView? {
            if let found = view as? ZoomWindowView { return found }
            for child in view.subviews { if let found = find(child) { return found } }
            return nil
        }
        let area = try XCTUnwrap(find(window))
        let frame = area.convert(area.bounds, to: window)
        XCTAssertEqual(frame.maxY, window.bounds.maxY - window.safeAreaInsets.bottom, accuracy: 1.5)
        XCTAssertEqual(frame.width, window.bounds.width, accuracy: 1)
        XCTAssertGreaterThan(frame.height, 150)
        XCTAssertTrue(try reachesCanvas(CGPoint(x: 300, y: 300), model, window))
    }
}
