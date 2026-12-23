import CoreContracts
@testable import InkEngine
import XCTest

final class StrokeShaperTests: XCTestCase {
    private let shaper = StrokeShaper()

    private func style(_ tool: InkTool, width: Float = 2, stabilization: Float = 0.2) -> InkStyle {
        InkStyle(tool: tool, color: .black, width: width, tipFlatness: 0.4,
                 stabilization: stabilization, adjustsWidthBySpeed: true)
    }

    private func point(_ x: Float, _ y: Float, force: Float = 0.3, time: Double) -> StrokePoint {
        StrokePoint(x: x, y: y, force: force, altitude: 0.8, azimuth: 0.6,
                    rollAngle: 0, timestamp: time)
    }

    private func line(count: Int, force: Float) -> [StrokePoint] {
        (0..<count).map { point(Float($0), 10, force: force, time: Double($0) / 240) }
    }

    private func isFinite(_ n: InkNode) -> Bool {
        [n.x, n.y, n.halfWidth, n.halfThickness, n.angle, n.opacity, n.distance, n.source]
            .allSatisfy(\.isFinite)
    }

    func testAppendingNeverMovesSettledNodes() {
        var points = PencilReplay.wave(frameCount: 12).frames.flatMap(\.coalesced).map(\.final)
        // The pencil rests, then sets off again.
        let rest = points[24]
        points.insert(contentsOf: Array(repeating: rest, count: 6), at: 24)

        for tool in InkTool.allCases {
            let ink = style(tool, stabilization: 0.6)
            var shorter = shaper.nodes(for: Array(points.prefix(1)), style: ink)
            for count in 2...points.count {
                let longer = shaper.nodes(for: Array(points.prefix(count)), style: ink)
                let settled = shorter.prefix(while: { $0.source < Float(count - 1 - 3) })
                XCTAssertEqual(Array(settled), Array(longer.prefix(settled.count)), "\(tool) at \(count)")
                shorter = longer
            }
        }
    }

    func testDegenerateInputStaysFinite() {
        let same = point(5, 5, time: 1)
        let cases: [[StrokePoint]] = [
            [same],
            [same, same],
            Array(repeating: same, count: 20),
            [point(0, 0, time: 2), point(9, 0, time: 1), point(9, 9, time: 1), point(0, 0, time: 0)],
            [same, same, point(5, 5, force: 0, time: 1), point(400, 300, force: 1, time: 1.0001), same],
        ]
        XCTAssertTrue(shaper.nodes(for: [], style: style(.ballPen)).isEmpty)
        for tool in InkTool.allCases {
            for points in cases {
                let nodes = shaper.nodes(for: points, style: style(tool, stabilization: 1))
                XCTAssertFalse(nodes.isEmpty)
                XCTAssertTrue(nodes.allSatisfy(isFinite), "\(tool)")
                XCTAssertTrue(nodes.allSatisfy {
                    $0.halfWidth >= 0.149 && $0.halfWidth <= 2.001 && $0.halfThickness >= 0.05
                })
                for (a, b) in zip(nodes, nodes.dropFirst()) {
                    XCTAssertGreaterThan(b.source, a.source)
                    XCTAssertGreaterThanOrEqual(b.distance, a.distance)
                }
            }
        }
    }

    func testCircleStaysRoundBetweenNodes() {
        let radius: Float = 50
        // 60 samples round the circle leaves chords over 5 points long to fill in.
        let points = (0...60).map { i -> StrokePoint in
            let angle = Float(i) / 60 * 2 * .pi
            return point(100 + radius * cos(angle), 100 + radius * sin(angle), time: Double(i) / 240)
        }
        let nodes = shaper.nodes(for: points, style: style(.ballPen, stabilization: 0))
        var worst: Float = 0
        for (a, b) in zip(nodes, nodes.dropFirst()) {
            for (x, y) in [(a.x, a.y), ((a.x + b.x) / 2, (a.y + b.y) / 2)] {
                worst = max(worst, abs(hypotf(x - 100, y - 100) - radius))
            }
        }
        XCTAssertLessThan(worst, 0.04)
        XCTAssertLessThan(nodes.count, points.count * 8)
    }

    func testDrawnEndReachesTheLastPoint() throws {
        let points = line(count: 40, force: 0.3)
        let end = try XCTUnwrap(shaper.nodes(for: points, style: style(.ballPen, stabilization: 1)).last)
        XCTAssertEqual(end.x, 39, accuracy: 1e-4)
        XCTAssertEqual(end.source, 39, accuracy: 1e-4)
    }

    func testStabilizationCalmsAShakyLine() {
        let points = (0..<120).map { i in
            point(Float(i) * 0.3, i.isMultiple(of: 2) ? 0.3 : -0.3, time: Double(i) / 240)
        }
        func wobble(_ stabilization: Float) -> Float {
            shaper.nodes(for: points, style: style(.ballPen, stabilization: stabilization))
                .filter { $0.source > 20 && $0.source < 110 }
                .map { abs($0.y) }.max() ?? 0
        }
        XCTAssertLessThan(wobble(0.8), wobble(0) * 0.4)
    }

    func testPressureWidensPens() {
        func middle(_ tool: InkTool, _ force: Float) -> Float {
            let nodes = shaper.nodes(for: line(count: 60, force: force), style: style(tool))
            return nodes[nodes.count / 2].halfWidth
        }
        for tool in [InkTool.fountainPen, .ballPen, .brushPen, .pencil] {
            XCTAssertGreaterThan(middle(tool, 0.8), middle(tool, 0.1), "\(tool)")
        }
        XCTAssertGreaterThan(middle(.brushPen, 0.8) - middle(.brushPen, 0.1),
                             middle(.ballPen, 0.8) - middle(.ballPen, 0.1))
    }

    func testPencilDarkensWithPressure() {
        func opacity(_ force: Float) -> Float {
            shaper.nodes(for: line(count: 30, force: force), style: style(.pencil)).last?.opacity ?? 0
        }
        XCTAssertGreaterThan(opacity(0.5), opacity(0.05))
    }

    func testFountainPenTapersAtBothEnds() {
        let nodes = shaper.nodes(for: line(count: 60, force: 0.3), style: style(.fountainPen))
        let middle = nodes[nodes.count / 2].halfWidth
        XCTAssertLessThan(nodes[0].halfWidth, middle * 0.85)
        XCTAssertLessThan(nodes[nodes.count - 1].halfWidth, middle * 0.85)
    }

    func testHighlighterIsAConstantChisel() {
        let points = PencilReplay.wave().frames.flatMap(\.coalesced).map(\.final)
        for node in shaper.nodes(for: points, style: style(.highlighter, width: 12)) {
            XCTAssertEqual(node.halfWidth, 6, accuracy: 1e-4)
            XCTAssertEqual(node.halfThickness, 1.8, accuracy: 1e-4)
            XCTAssertEqual(node.opacity, 1)
        }
    }

    func testSingleDotIsVisible() {
        for tool in InkTool.allCases {
            let nodes = shaper.nodes(for: [point(3, 4, force: 0, time: 0)], style: style(tool))
            XCTAssertEqual(nodes.count, 1)
            XCTAssertGreaterThanOrEqual(nodes[0].halfWidth, 1)
            XCTAssertEqual(nodes[0].location, CGPoint(x: 3, y: 4))
        }
    }

    func testLongStrokeIsFast() {
        let points = PencilReplay.wave(frameCount: 1250).frames.flatMap(\.coalesced).map(\.final)
        XCTAssertEqual(points.count, 5000)
        let pen = style(.fountainPen)
        let elapsed = ContinuousClock().measure {
            XCTAssertFalse(shaper.nodes(for: points, style: pen).isEmpty)
        }
        // Unoptimised simulator build; release is far quicker.
        XCTAssertLessThan(elapsed, .milliseconds(500))
    }
}
