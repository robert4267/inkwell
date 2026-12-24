import CoreContracts
@testable import InkEngine
import XCTest

final class InputToolsTests: XCTestCase {
    private func sample(_ x: CGFloat, _ y: CGFloat, time: Double = 0) -> StrokePoint {
        StrokePoint(x: Float(x), y: Float(y), force: 0.4, altitude: 1, azimuth: 0.5,
                    rollAngle: 0.2, timestamp: time)
    }

    private func assertEqual(_ a: CGPoint, _ b: CGPoint, line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: 0.01, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: 0.01, line: line)
    }

    func testTapIsShortAndStill() {
        var tap = TapDetector(at: CGPoint(x: 10, y: 10), time: 5)
        tap.move(to: CGPoint(x: 13, y: 12))
        XCTAssertTrue(tap.isTap(at: 5.2))
        XCTAssertFalse(tap.isTap(at: 5.6), "too long")
        tap.move(to: CGPoint(x: 30, y: 10))
        tap.move(to: CGPoint(x: 10, y: 10))
        XCTAssertFalse(tap.isTap(at: 5.2), "moved away and back")
    }

    func testHoldNeedsLengthAndRest() {
        var hold = HoldDetector()
        for i in 0...10 { hold.add(CGPoint(x: CGFloat(i) * 5, y: 0), at: Double(i) * 0.01) }
        XCTAssertEqual(hold.remaining(at: 0.1), HoldDetector.duration, accuracy: 0.001)
        hold.add(CGPoint(x: 51, y: 1), at: 0.3)
        XCTAssertEqual(hold.remaining(at: 0.56), 0, "trembling does not start the wait again")
        hold.add(CGPoint(x: 60, y: 0), at: 0.5)
        XCTAssertGreaterThan(hold.remaining(at: 0.6), 0.3)
    }

    func testShortStrokesAreNeverHeld() {
        var hold = HoldDetector()
        hold.add(.zero, at: 0)
        hold.add(CGPoint(x: 10, y: 0), at: 0.05)
        XCTAssertGreaterThan(hold.remaining(at: 10), 0)
    }

    func testRejectedHoldWaitsForMovement() {
        var hold = HoldDetector()
        hold.add(.zero, at: 0)
        hold.add(CGPoint(x: 40, y: 0), at: 0.1)
        XCTAssertEqual(hold.remaining(at: 1), 0)
        hold.ignoreCurrentRest()
        XCTAssertGreaterThan(hold.remaining(at: 2), 0)
        hold.add(CGPoint(x: 60, y: 0), at: 2)
        XCTAssertEqual(hold.remaining(at: 3), 0)
    }

    func testAnglesSnapWithinAFewDegrees() {
        let start = CGPoint(x: 10, y: 10)
        assertEqual(StraightLine.end(from: start, to: CGPoint(x: 110, y: 13)), CGPoint(x: 110, y: 10))
        assertEqual(StraightLine.end(from: start, to: CGPoint(x: 8, y: -90)), CGPoint(x: 10, y: -90))
        assertEqual(StraightLine.end(from: start, to: CGPoint(x: -90, y: 12)), CGPoint(x: -90, y: 10))
        assertEqual(StraightLine.end(from: start, to: CGPoint(x: 111, y: 109)), CGPoint(x: 110, y: 110))
        let free = CGPoint(x: 110, y: 50)
        XCTAssertEqual(StraightLine.end(from: start, to: free), free)
    }

    func testStraightLineSamples() {
        let points = StraightLine.points(from: sample(0, 0, time: 1), to: CGPoint(x: 100, y: 0), at: 2)
        XCTAssertEqual(points.count, 26)
        XCTAssertEqual(points.first?.location, .zero)
        XCTAssertEqual(points.last?.location, CGPoint(x: 100, y: 0))
        XCTAssertEqual(points.last?.timestamp, 2)
        XCTAssertEqual(Set(points.map(\.force)).count, 1)
        XCTAssertEqual(StraightLine.points(from: sample(5, 5), to: CGPoint(x: 5, y: 5), at: 1).count, 1)
    }

    func testRulerCatchesInkNearEitherEdge() throws {
        let ruler = RulerEdge(center: CGPoint(x: 100, y: 100), angle: 0, thickness: 40)
        let top = try XCTUnwrap(RulerGuide(ruler, near: CGPoint(x: 0, y: 74), reach: 12))
        assertEqual(top.project(CGPoint(x: 30, y: 10)), CGPoint(x: 30, y: 80))
        let bottom = try XCTUnwrap(RulerGuide(ruler, near: CGPoint(x: 0, y: 125), reach: 12))
        assertEqual(bottom.project(CGPoint(x: -500, y: 300)), CGPoint(x: -500, y: 120))
        XCTAssertNil(RulerGuide(ruler, near: CGPoint(x: 0, y: 60), reach: 12))
        XCTAssertNil(RulerGuide(ruler, near: CGPoint(x: 0, y: 100), reach: 12))
    }

    func testTurnedRulerKeepsTheOtherSampleValues() throws {
        let ruler = RulerEdge(center: .zero, angle: .pi / 4, thickness: 0)
        let guide = try XCTUnwrap(RulerGuide(ruler, near: CGPoint(x: 5, y: 5), reach: 1))
        let projected = guide.project(sample(10, 0, time: 3))
        assertEqual(projected.location, CGPoint(x: 5, y: 5))
        XCTAssertEqual(projected.force, 0.4)
        XCTAssertEqual(projected.timestamp, 3)
    }

    func testHeldLineMovesItsEnd() {
        let line = [sample(0, 0), sample(50, 0), sample(100, 0)]
        let held = HeldShape(kind: .line, points: line, grip: CGPoint(x: 102, y: 1), slop: 3)
        XCTAssertEqual(held.points(draggedTo: CGPoint(x: 103, y: 1)), line, "a tremble changes nothing")
        let moved = held.points(draggedTo: CGPoint(x: 102, y: 61))
        assertEqual(moved[0].location, .zero)
        assertEqual(moved[1].location, CGPoint(x: 50, y: 30))
        assertEqual(moved[2].location, CGPoint(x: 100, y: 60))
    }

    func testOtherHeldShapesScaleFromTheirCentre() {
        let square = [sample(0, 0), sample(100, 0), sample(100, 100), sample(0, 100), sample(0, 0)]
        let held = HeldShape(kind: .polygon, points: square, grip: CGPoint(x: 50, y: 0), slop: 3)
        let grown = held.points(draggedTo: CGPoint(x: 50, y: -50))
        assertEqual(grown[0].location, CGPoint(x: -50, y: -50))
        assertEqual(grown[2].location, CGPoint(x: 150, y: 150))
    }

    func testLateCorrectionsCannotUndoAShape() {
        var ink = StrokeAccumulator(style: InkStyle(tool: .ballPen, color: .black, width: 2))
        ink.append([StrokeAccumulator.Sample(point: sample(0, 0), estimationIndex: 7)])
        ink.replacePredictions([sample(1, 1)])
        let before = ink.generation
        let shape = [sample(0, 0), sample(10, 0)]
        ink.replace(with: shape)
        XCTAssertGreaterThan(ink.generation, before)
        XCTAssertTrue(ink.isSettled)
        XCTAssertFalse(ink.resolve(7, with: sample(5, 5)))
        XCTAssertEqual(ink.finish().points, shape)
    }
}
