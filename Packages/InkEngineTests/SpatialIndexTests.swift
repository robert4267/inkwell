import CoreContracts
import CoreGraphics
import XCTest
@testable import InkEngine

final class SpatialIndexTests: XCTestCase {
    /// Repeatable random numbers.
    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 31)
        }
    }

    private func randomStroke(_ random: inout Generator, pointCount: Int = 6) -> Stroke {
        var x = Float.random(in: 0...600, using: &random)
        var y = Float.random(in: 0...800, using: &random)
        var points: [StrokePoint] = []
        for i in 0..<pointCount {
            points.append(StrokePoint(x: x, y: y, force: 0.5, altitude: 1, azimuth: 0,
                                      rollAngle: 0, timestamp: Double(i) / 240))
            x += Float.random(in: -8...8, using: &random)
            y += Float.random(in: -8...8, using: &random)
        }
        let width = Float.random(in: 0.5...12, using: &random)
        return Stroke(style: InkStyle(tool: .ballPen, color: .black, width: width), points: points)
    }

    private func bruteForce(_ strokes: [Stroke], in rect: CGRect) -> [Int] {
        strokes.indices.filter { i in
            let grow = CGFloat(strokes[i].style.width / 2)
            guard let box = strokes[i].bounds?.insetBy(dx: -grow, dy: -grow) else { return false }
            return box.minX <= rect.maxX && box.maxX >= rect.minX
                && box.minY <= rect.maxY && box.maxY >= rect.minY
        }
    }

    func testMatchesBruteForceAfterEdits() {
        var random = Generator(state: 7)
        var page = PageDocument(size: CGSize(width: 600, height: 800),
                                strokes: (0..<200).map { _ in randomStroke(&random) })
        var index = FlatStrokeIndex(strokes: page.strokes)
        for _ in 0..<40 {
            let first = Int.random(in: 0..<50, using: &random)
            let second = Int.random(in: 60..<150, using: &random)
            let edit = PageEdit(
                removals: [first, second].map { .init(index: $0, stroke: page.strokes[$0]) },
                insertions: [first, first + 1, second + 1].map {
                    .init(index: $0, stroke: randomStroke(&random))
                })
            page = page.applying(edit)
            index.apply(edit)
            let query = CGRect(x: CGFloat.random(in: 0...500, using: &random),
                               y: CGFloat.random(in: 0...700, using: &random),
                               width: 90, height: 60)
            let expected = bruteForce(page.strokes, in: query)
            XCTAssertEqual(index.candidateIndices(in: query), expected)
            XCTAssertEqual(index.candidates(in: query), expected.map { page.strokes[$0].id })
        }
        XCTAssertEqual(index.count, page.strokes.count)
    }

    func testBoundsCoverTheWidestInk() {
        let point = StrokePoint(x: 50, y: 50, force: 1, altitude: 1, azimuth: 0,
                                rollAngle: 0, timestamp: 0)
        let stroke = Stroke(style: InkStyle(tool: .brushPen, color: .black, width: 10),
                            points: [point])
        let index = FlatStrokeIndex(strokes: [stroke])
        XCTAssertEqual(index.candidateIndices(in: CGRect(x: 59.5, y: 49, width: 5, height: 2)), [0])
        XCTAssertEqual(index.candidateIndices(in: CGRect(x: 60.5, y: 49, width: 5, height: 2)), [])
    }

    func testEmptyStrokeNeverMatches() {
        let empty = Stroke(style: InkStyle(tool: .ballPen, color: .black, width: 2), points: [])
        let index = FlatStrokeIndex(strokes: [empty])
        XCTAssertEqual(index.candidateIndices(in: CGRect(x: -1e4, y: -1e4, width: 2e4, height: 2e4)), [])
    }

    func testQueriesTenThousandStrokesQuickly() {
        var random = Generator(state: 11)
        let strokes = (0..<10_000).map { _ in randomStroke(&random, pointCount: 3) }
        let index = FlatStrokeIndex(strokes: strokes)
        let query = CGRect(x: 280, y: 380, width: 40, height: 40)
        var hitCount = 0
        let rounds = 10
        let elapsed = ContinuousClock().measure {
            for _ in 0..<rounds { hitCount = index.candidateIndices(in: query).count }
        }
        let average = elapsed / rounds
        print("Index query over 10,000 strokes: \(average)")
        XCTAssertGreaterThan(hitCount, 0)
        XCTAssertLessThan(average, Duration.milliseconds(20))
    }
}
