import CoreContracts
@testable import UI
import XCTest

final class ToolStateTests: XCTestCase {
    private let red = InkColor(red: 1, green: 0, blue: 0)

    private func state(after actions: ToolAction...) -> ToolState {
        var state = ToolState()
        actions.forEach { state.reduce($0) }
        return state
    }

    func testSelectChangesToolAndRemembersThePreviousOne() {
        let state = state(after: .select(.text), .select(.shapes))
        XCTAssertEqual(state.kind, .shapes)
        XCTAssertEqual(state.previousKind, .text)
        XCTAssertEqual(state.active, .pointer)
    }

    func testSelectPen() {
        let state = state(after: .select(.lasso), .selectPen(.highlighter))
        XCTAssertEqual(state.kind, .pen)
        XCTAssertEqual(state.pen, .highlighter)
        XCTAssertEqual(state.active, .ink(state.penStyle))
        XCTAssertEqual(state.penStyle.tool, .highlighter)
    }

    func testShapePenUsesTheBallPenUntilAnotherPenIsChosen() {
        var state = state(after: .selectShapePen)
        XCTAssertTrue(state.isShapePen)
        XCTAssertEqual(state.pen, .ballPen)
        state.reduce(.selectPen(.ballPen))
        XCTAssertFalse(state.isShapePen)
    }

    func testSetPenStyleChangesOnlyItsOwnPen() {
        let before = ToolState()
        let style = InkStyle(tool: .brushPen, color: red, width: 5, pattern: .dashed)
        let state = state(after: .setPenStyle(style))
        XCTAssertEqual(state.pens[.brushPen]?.style, style)
        XCTAssertEqual(state.pen, .fountainPen)
        XCTAssertEqual(state.penStyle, before.penStyle)
    }

    func testSetPenWidthKeepsThePresets() {
        let state = state(after: .setPenWidth(2.6))
        XCTAssertEqual(state.penStyle.width, 2.6)
        XCTAssertEqual(state.preset.widths, ToolState().preset.widths)
    }

    func testEditPenWidthReplacesOnePresetAndIgnoresAMissingSlot() {
        let state = state(after: .editPenWidth(slot: 2, 4), .editPenWidth(slot: 9, 1))
        XCTAssertEqual(state.preset.widths, Array(ToolState().preset.widths.prefix(2)) + [4])
        XCTAssertEqual(state.penStyle.width, 4)
    }

    func testSetPenColorLeavesTheQuickRowAlone() {
        let state = state(after: .setPenColor(red))
        XCTAssertEqual(state.penStyle.color, red)
        XCTAssertEqual(state.preset.colors, ToolState().preset.colors)
    }

    func testAddPenColorAddsOnceAndKeepsTheLimit() {
        var state = state(after: .addPenColor(red), .addPenColor(red))
        XCTAssertEqual(state.preset.colors.filter { $0 == red }.count, 1)
        for i in 0..<20 { state.reduce(.addPenColor(InkColor(red: 0, green: Float(i) / 20, blue: 1))) }
        XCTAssertEqual(state.preset.colors.count, ToolState.maxQuickColors)
        XCTAssertTrue(state.isColorRowFull)
        let row = state.preset.colors, new = InkColor(red: 0.5, green: 0.5, blue: 0)
        state.reduce(.addPenColor(new))
        XCTAssertEqual(state.preset.colors, row, "a full row loses nothing")
        XCTAssertEqual(state.penStyle.color, new, "the colour is used all the same")
    }

    func testRemovePenColorPicksAnotherAndKeepsTheLastOne() {
        var state = state(after: .addPenColor(red), .removePenColor(red))
        XCTAssertFalse(state.preset.colors.contains(red))
        XCTAssertEqual(state.penStyle.color, state.preset.colors[0])
        for color in state.preset.colors { state.reduce(.removePenColor(color)) }
        XCTAssertEqual(state.preset.colors.count, 1)
    }

    func testSetEraser() {
        let settings = EraserSettings(mode: .stroke, radius: 16, target: .tape, autoDeselect: true)
        let state = state(after: .setEraser(settings), .select(.eraser))
        XCTAssertEqual(state.active, .eraser(settings))
    }

    func testToggleEraserGoesThereAndBack() {
        var state = state(after: .select(.lasso), .toggleEraser)
        XCTAssertEqual(state.kind, .eraser)
        state.reduce(.toggleEraser)
        XCTAssertEqual(state.kind, .lasso)
    }

    func testFinishedErasingReturnsOnlyWhenAsked() {
        XCTAssertEqual(state(after: .select(.eraser), .finishedErasing).kind, .eraser)
        let returning = EraserSettings(mode: .standard, radius: 8, target: .everything, autoDeselect: true)
        XCTAssertEqual(state(after: .setEraser(returning), .select(.eraser), .finishedErasing).kind, .pen)
        XCTAssertEqual(state(after: .setEraser(returning), .select(.text), .finishedErasing).kind, .text)
    }

    func testSetLasso() {
        let settings = LassoSettings(shape: .rectangle, filter: [.text, .images])
        XCTAssertEqual(state(after: .setLasso(settings), .select(.lasso)).active, .lasso(settings))
    }

    func testSetTextShapeNoteAndLaser() {
        let text = TextStyle(size: 30, isBold: true)
        let shape = ShapeSettings(kind: .arrow, color: red, width: 3, pattern: .dotted, fill: nil)
        let laser = LaserSettings(mode: .dot, color: .black)
        let state = state(after: .setText(text), .setShape(shape), .setNoteColor(red), .setLaser(laser))
        XCTAssertEqual(state.text, text)
        XCTAssertEqual(state.shape, shape)
        XCTAssertEqual(state.noteColor, red)
        XCTAssertEqual(state.laser, laser)
        XCTAssertEqual(state.kind, .pen)
    }

    func testReadOnlyEndsWhenAToolIsChosen() {
        var state = state(after: .setReadOnly(true))
        XCTAssertEqual(state.active, .readOnly)
        state.reduce(.select(.pen))
        XCTAssertFalse(state.isReadOnly)
        state.reduce(.setReadOnly(true))
        state.reduce(.setReadOnly(false))
        XCTAssertEqual(state.active, .ink(state.penStyle))
    }

    func testStraightTools() {
        var state = ToolState()
        state.straightHighlighter = true
        state.straightTape = false
        XCTAssertEqual(state.straightTools, [.highlighter])
    }
}
