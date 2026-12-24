import CoreContracts
import CoreGraphics
import XCTest
@testable import InkEngine

final class RendererFloatingTests: XCTestCase {
    private let blue = InkColor(red: 0, green: 0, blue: 1, alpha: 0.5)

    func testFloatingStrokeIsDrawnMovedAndRestoredExactly() async throws {
        let kept = RendererRig.stroke([(30, 150), (170, 150)])
        let moving = RendererRig.stroke([(40, 50), (90, 50)], color: blue)
        let page = RendererRig.page([moving, kept], ruled: true)
        let rig = try RendererRig()
        let before = try await rig.shoot(page)

        let shift = CGAffineTransform(translationX: 60, y: 45)
        await rig.renderer.setFloating(FloatingInk(strokes: [moving.id], transform: shift))
        let floating = try await rig.snap()
        let there = RendererRig.stroke([(100, 95), (150, 95)], color: blue)
        let expected = try await RendererRig().shoot(RendererRig.page([kept, there], ruled: true))
        XCTAssertLessThanOrEqual(floating.rendererWorst(against: expected), 2)

        await rig.renderer.setFloating(nil)
        let untiled = try await rig.snap(wait: false)
        XCTAssertLessThanOrEqual(untiled.rendererWorst(against: before), 2, "ink must not blink")
        let restored = try await rig.snap()
        XCTAssertEqual(restored.rendererWorst(against: before), 0)
    }

    func testHighlighterFloatsUnderInk() async throws {
        let yellow = InkColor(red: 1, green: 1, blue: 0)
        for paper in PaperColor.allCases {
            let ink = RendererRig.stroke([(100, 40), (100, 160)])
            let low = RendererRig.stroke([(40, 60), (160, 60)], width: 20, color: yellow, tool: .highlighter)
            let high = RendererRig.stroke([(40, 120), (160, 120)], width: 20, color: yellow, tool: .highlighter)
            let rig = try RendererRig()
            _ = try await rig.shoot(RendererRig.page([low, ink], paper: paper, ruled: true))
            await rig.renderer.setFloating(FloatingInk(strokes: [low.id],
                                                       transform: CGAffineTransform(translationX: 0, y: 60)))
            let floating = try await rig.snap()
            let expected = try await RendererRig().shoot(RendererRig.page([high, ink], paper: paper, ruled: true))
            XCTAssertLessThanOrEqual(floating.rendererWorst(against: expected), 2, "\(paper)")
        }
    }

    func testScaleAndRotation() async throws {
        let line = RendererRig.stroke([(80, 100), (120, 100)])
        let rig = try RendererRig()
        _ = try await rig.shoot(RendererRig.page([line]))
        let centred = CGAffineTransform(translationX: 100, y: 100).rotated(by: .pi / 2)
            .scaledBy(x: 2, y: 2).translatedBy(x: -100, y: -100)
        await rig.renderer.setFloating(FloatingInk(strokes: [line.id], transform: centred))
        let shot = try await rig.snap()
        // 20 points wide, and 80 points long plus round ends.
        XCTAssertEqual(Double(shot.rendererDarkCount(row: 200)), 40, accuracy: 1)
        XCTAssertEqual(Double(shot.rendererDarkCount(column: 200)), 200, accuracy: 2)
    }

    func testTipTurnsWithTheStroke() {
        let turned = InkPlacement(CGAffineTransform(rotationAngle: 0.5).scaledBy(x: 3, y: 3))
        XCTAssertEqual(turned.turn, 0.5, accuracy: 1e-5)
        XCTAssertEqual(turned.widthScale, 3, accuracy: 1e-9)
        XCTAssertFalse(turned.isMirrored)
        XCTAssertTrue(InkPlacement(CGAffineTransform(scaleX: 1, y: -1)).isMirrored)
        XCTAssertEqual(InkPlacement(CGAffineTransform(scaleX: 4, y: 1)).widthScale, 2, accuracy: 1e-9)
    }

    /// A frame may fall between the two calls of a drop.
    func testDropNeverLosesOrDoublesInk() async throws {
        let below = RendererRig.stroke([(30, 90), (60, 90)])
        let moving = RendererRig.stroke([(40, 50), (90, 50)], color: blue)
        let above = RendererRig.stroke([(30, 170), (170, 170)])
        let page = RendererRig.page([below, moving, above], ruled: true)
        let rig = try RendererRig()
        _ = try await rig.shoot(page)
        await rig.renderer.setFloating(FloatingInk(
            strokes: [moving.id], transform: CGAffineTransform(translationX: 60, y: 80)))
        let dragged = try await rig.snap()

        let landed = RendererRig.stroke([(100, 130), (150, 130)], color: blue, id: moving.id)
        let edit = PageEdit(removals: [.init(index: 1, stroke: moving)],
                            insertions: [.init(index: 1, stroke: landed)])
        await rig.renderer.setPage(page.applying(edit), change: .edited(edit))
        let between = try await rig.snap(wait: false)
        await rig.renderer.setFloating(nil)
        let dropped = try await rig.snap(wait: false)
        let baked = try await rig.snap()
        for (name, shot) in [("between", between), ("dropped", dropped), ("baked", baked)] {
            XCTAssertLessThanOrEqual(shot.rendererWorst(against: dragged), 2, name)
        }
    }

    /// Until the tiles have let go of a stroke it stays where it was, once.
    func testLiftNeverDoublesInk() async throws {
        let moving = RendererRig.stroke([(40, 50), (90, 50)], color: blue)
        let page = RendererRig.page([moving, RendererRig.stroke([(30, 150), (170, 150)])])
        let rig = try RendererRig()
        let before = try await rig.shoot(page)
        await rig.renderer.setFloating(FloatingInk(
            strokes: [moving.id], transform: CGAffineTransform(translationX: 60, y: 45)))
        let first = try await rig.snap(wait: false)
        XCTAssertLessThanOrEqual(first.rendererWorst(against: before), 2)
    }

    func testDraggingDoesNotReshape() async throws {
        let strokes = (0..<500).map { index -> Stroke in
            let x = Float(10 + (index % 25) * 7)
            let y = Float(10 + (index / 25) * 8)
            return RendererRig.stroke([(x, y), (x + 4, y + 4)], width: 1)
        }
        let rig = try RendererRig()
        _ = try await rig.shoot(RendererRig.page(strokes))
        let shaped = rig.shaper.calls
        XCTAssertEqual(shaped, 500)
        let ids = Set(strokes.map(\.id))
        for step in 1...5 {
            await rig.renderer.setFloating(FloatingInk(
                strokes: ids, transform: CGAffineTransform(translationX: CGFloat(step), y: 0)))
            _ = try await rig.snap()
        }
        XCTAssertEqual(rig.shaper.calls, shaped)
    }
}
