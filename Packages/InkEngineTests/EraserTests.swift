import CoreContracts
import CoreGraphics
import XCTest
@testable import InkEngine

/// Straight lines between samples, four nodes per gap. Force 0.5 gives the nominal width.
private struct LinearShaper: StrokeShaping {
    func nodes(for points: [StrokePoint], style: InkStyle) -> [InkNode] {
        guard let first = points.first else { return [] }
        var nodes = [node(first, first, 0, 0, style)]
        for i in points.indices.dropLast() {
            for step in 1...4 {
                nodes.append(node(points[i], points[i + 1], Float(step) / 4, Float(i), style))
            }
        }
        return nodes
    }

    private func node(_ a: StrokePoint, _ b: StrokePoint, _ t: Float, _ base: Float,
                      _ style: InkStyle) -> InkNode {
        let half = style.width * (a.force + (b.force - a.force) * t)
        return InkNode(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t,
                       halfWidth: half, halfThickness: half, angle: 0, opacity: 1,
                       distance: 0, source: base + t)
    }
}

final class EraserTests: XCTestCase {
    private let eraser = StrokeEraser(shaper: LinearShaper())

    private func stroke(_ places: [(Float, Float)], tool: InkTool = .ballPen, width: Float = 2,
                        force: (Int) -> Float = { _ in 0.5 },
                        azimuth: (Int) -> Float = { _ in 0 }) -> Stroke {
        var points: [StrokePoint] = []
        for (i, place) in places.enumerated() {
            points.append(StrokePoint(x: place.0, y: place.1, force: force(i), altitude: 1,
                                      azimuth: azimuth(i), rollAngle: 0,
                                      timestamp: Double(i) / 240))
        }
        return Stroke(style: InkStyle(tool: tool, color: .black, width: width), points: points)
    }

    /// Samples every 10 points from x = 0 to x = 100.
    private func line(y: Float = 50, tool: InkTool = .ballPen, width: Float = 2) -> Stroke {
        stroke((0...10).map { (Float($0) * 10, y) }, tool: tool, width: width)
    }

    private func page(_ strokes: [Stroke]) -> PageDocument {
        PageDocument(size: CGSize(width: 600, height: 800), strokes: strokes)
    }

    private func settings(_ mode: EraserSettings.Mode = .precision, radius: CGFloat = 8,
                          highlighterOnly: Bool = false) -> EraserSettings {
        EraserSettings(mode: mode, radius: radius, highlighterOnly: highlighterOnly)
    }

    private func pieces(_ edit: PageEdit) -> [Stroke] { edit.insertions.map(\.stroke) }

    func testCutsStraightStrokeAtExactPositions() throws {
        let original = line()
        let edit = eraser.erase(page([original]), along: [CGPoint(x: 50, y: 50)],
                                settings: settings())
        let result = pieces(edit)
        XCTAssertEqual(result.count, 2)
        let left = try XCTUnwrap(result.first), right = try XCTUnwrap(result.last)
        XCTAssertEqual(try XCTUnwrap(left.points.last).x, 42, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(right.points.first).x, 58, accuracy: 0.05)
        XCTAssertEqual(Array(left.points.dropLast()), Array(original.points[0...4]))
        XCTAssertEqual(Array(right.points.dropFirst()), Array(original.points[6...10]))
        XCTAssertEqual(left.style, original.style)
        XCTAssertEqual(Set([original.id, left.id, right.id]).count, 3)
    }

    func testOffCentreCircleCutsAtTheChord() throws {
        let edit = eraser.erase(page([line()]), along: [CGPoint(x: 50, y: 53)],
                                settings: settings(radius: 5))
        let result = pieces(edit)
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(try XCTUnwrap(result.first?.points.last).x, 46, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(result.last?.points.first).x, 54, accuracy: 0.05)
    }

    func testFastSwipeCutsBetweenItsSamples() throws {
        let edit = eraser.erase(page([line()]), along: [CGPoint(x: 50, y: 0), CGPoint(x: 50, y: 100)],
                                settings: settings())
        let result = pieces(edit)
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(try XCTUnwrap(result.first?.points.last).x, 42, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(result.last?.points.first).x, 58, accuracy: 0.05)
    }

    func testStrokeCrossedTwiceGivesThreePieces() throws {
        let hook = stroke([(0, 0), (100, 0), (100, 40), (0, 40)])
        let edit = eraser.erase(page([hook]), along: [CGPoint(x: 50, y: -10), CGPoint(x: 50, y: 50)],
                                settings: settings(radius: 5))
        let result = pieces(edit)
        XCTAssertEqual(result.count, 3)
        guard result.count == 3 else { return }
        XCTAssertEqual(try XCTUnwrap(result[0].points.last).x, 45, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(result[1].points.first).x, 55, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(result[1].points.last).x, 55, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(result[1].points.last).y, 40, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(result[2].points.first).x, 45, accuracy: 0.05)
        XCTAssertEqual(result[1].points.count, 4)
    }

    func testSeveralStrokesKeepOrderAndInverseRestoresThePage() {
        let bottom = line(y: 48, width: 1), far = line(y: 300, width: 2)
        let dot = stroke([(50, 50)], width: 3)
        let middle = line(y: 50, width: 4), top = line(y: 400, width: 5), last = line(y: 52, width: 6)
        let before = page([bottom, far, dot, middle, top, last])
        let edit = eraser.erase(before, along: [CGPoint(x: 50, y: 40), CGPoint(x: 50, y: 60)],
                                settings: settings())
        let after = before.applying(edit)
        XCTAssertEqual(after.strokes.map(\.style.width), [1, 1, 2, 4, 4, 5, 6, 6])
        XCTAssertEqual(after.strokes[2], far)
        XCTAssertEqual(after.strokes[5], top)
        XCTAssertEqual(after.applying(edit.inverse), before)
    }

    func testHighlighterOnlyLeavesInkAlone() {
        let ink = line(), highlight = line(tool: .highlighter, width: 12)
        for mode in [EraserSettings.Mode.precision, .standard, .stroke] {
            let edit = eraser.erase(page([ink, highlight]), along: [CGPoint(x: 50, y: 50)],
                                    settings: settings(mode, highlighterOnly: true))
            XCTAssertEqual(edit.removals.map(\.stroke.id), [highlight.id])
        }
    }

    func testTapeIsOnlyRemovedWhole() {
        let tape = line(tool: .tape, width: 12)
        let path = [CGPoint(x: 50, y: 50)]
        XCTAssertTrue(eraser.erase(page([tape]), along: path, settings: settings()).isEmpty)
        XCTAssertTrue(eraser.erase(page([tape]), along: path, settings: settings(.standard)).isEmpty)
        let edit = eraser.erase(page([tape]), along: path, settings: settings(.stroke))
        XCTAssertEqual(edit.removals.count, 1)
        XCTAssertTrue(edit.insertions.isEmpty)
    }

    func testStandardDropsCrumbsThatPrecisionKeeps() throws {
        let short = stroke([(0, 50), (10, 50), (20, 50)])
        let path = [CGPoint(x: 12, y: 50)]
        let precise = eraser.erase(page([short]), along: path, settings: settings())
        XCTAssertEqual(precise.insertions.count, 1)
        XCTAssertEqual(try XCTUnwrap(precise.insertions.first?.stroke.points.last).x, 4, accuracy: 0.05)
        let standard = eraser.erase(page([short]), along: path, settings: settings(.standard))
        XCTAssertEqual(standard.removals.count, 1)
        XCTAssertTrue(standard.insertions.isEmpty)
    }

    func testCutInterpolatesPressureTimeAndAngle() throws {
        let ramp = stroke([(0, 50), (100, 50)], force: { $0 == 0 ? 0.2 : 0.7 },
                          azimuth: { $0 == 0 ? 3.1 : -3.1 })
        let edit = eraser.erase(page([ramp]), along: [CGPoint(x: 50, y: 50)], settings: settings())
        let cut = try XCTUnwrap(edit.insertions.first?.stroke.points.last)
        XCTAssertEqual(cut.x, 42, accuracy: 0.05)
        XCTAssertEqual(cut.force, 0.41, accuracy: 0.001)
        XCTAssertEqual(cut.timestamp, 0.42 / 240, accuracy: 1e-5)
        XCTAssertEqual(cut.azimuth, 3.1 + 0.42 * (2 * Float.pi - 6.2), accuracy: 0.001)
    }

    func testDotIsRemovedWhenItsInkIsTouched() {
        let dot = stroke([(50, 50)], width: 6)
        for mode in [EraserSettings.Mode.precision, .standard, .stroke] {
            let hit = eraser.erase(page([dot]), along: [CGPoint(x: 60, y: 50)], settings: settings(mode))
            XCTAssertEqual(hit.removals.count, 1)
            XCTAssertTrue(hit.insertions.isEmpty)
            let miss = eraser.erase(page([dot]), along: [CGPoint(x: 62, y: 50)], settings: settings(mode))
            XCTAssertTrue(miss.isEmpty)
        }
    }

    func testTouchingOnlyTheEdgeOfAWideStroke() {
        let wide = page([line(width: 20)])
        let path = [CGPoint(x: 50, y: 62)]
        XCTAssertTrue(eraser.erase(wide, along: path, settings: settings(radius: 5)).isEmpty)
        XCTAssertTrue(eraser.erase(wide, along: path, settings: settings(.standard, radius: 5)).isEmpty)
        XCTAssertEqual(eraser.erase(wide, along: path, settings: settings(.stroke, radius: 5)).removals.count, 1)
        let outside = [CGPoint(x: 50, y: 66)]
        XCTAssertTrue(eraser.erase(wide, along: outside, settings: settings(.stroke, radius: 5)).isEmpty)
    }

    func testErasingTheSamePlaceAgainDoesNothing() {
        let path = [CGPoint(x: 47.3, y: 51.7)]
        let before = page([stroke([(3, 40), (41, 49), (55, 53), (97, 66)])])
        let edit = eraser.erase(before, along: path, settings: settings(radius: 7.3))
        XCTAssertEqual(edit.insertions.count, 2)
        let again = eraser.erase(before.applying(edit), along: path, settings: settings(radius: 7.3))
        XCTAssertTrue(again.isEmpty)
    }

    func testRepeatedPointsAreHandled() throws {
        let paused = stroke([(0, 50), (0, 50), (50, 50), (50, 50), (50, 50), (100, 50), (100, 50)])
        let here = CGPoint(x: 50, y: 50)
        let result = pieces(eraser.erase(page([paused]), along: [here, here], settings: settings()))
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(try XCTUnwrap(result.first?.points.last).x, 42, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(result.last?.points.first).x, 58, accuracy: 0.05)
        for point in result.flatMap(\.points) {
            XCTAssertTrue(point.x.isFinite && point.y.isFinite && point.force.isFinite)
        }
    }

    func testNothingToEraseWith() {
        let target = page([line()])
        XCTAssertTrue(eraser.erase(target, along: [], settings: settings()).isEmpty)
        XCTAssertTrue(eraser.erase(target, along: [CGPoint(x: 50, y: 50)], settings: settings(radius: 0)).isEmpty)
        XCTAssertTrue(eraser.erase(target, along: [CGPoint(x: 50, y: 90)], settings: settings()).isEmpty)
    }

    func testCallerSuppliedIndexStaysInStepAcrossADrag() {
        var current = page([line(), line(y: 60), line(tool: .highlighter, width: 10)])
        let start = current
        var index = FlatStrokeIndex(strokes: current.strokes)
        var history = UndoStack()
        history.beginGroup()
        for x in stride(from: 20, to: 80, by: 5) {
            let path = [CGPoint(x: x, y: 55), CGPoint(x: x + 5, y: 55)]
            let edit = eraser.erase(current, index: index, along: path, settings: settings())
            history.record(edit)
            current = current.applying(edit)
            index.apply(edit)
        }
        history.endGroup()
        XCTAssertEqual(current.strokes.count, 6)
        XCTAssertEqual(history.undo().reduce(current) { $0.applying($1) }, start)
        XCTAssertFalse(history.canUndo)
    }
}
