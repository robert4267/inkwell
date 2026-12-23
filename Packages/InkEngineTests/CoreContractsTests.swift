import CoreContracts
import CoreGraphics
import XCTest

final class CoreContractsTests: XCTestCase {
    private func stroke(_ points: [(Float, Float)], width: Float = 2) -> Stroke {
        Stroke(style: InkStyle(tool: .ballPen, color: .black, width: width),
               points: points.enumerated().map { i, p in
                   StrokePoint(x: p.0, y: p.1, force: 0.5, altitude: 1, azimuth: 0,
                               rollAngle: 0, timestamp: Double(i) / 240)
               })
    }

    func testTransformRoundTripsAt400Percent() {
        let t = PageTransform(zoom: 4, origin: CGPoint(x: -120, y: 35))
        XCTAssertEqual(t.toView(CGPoint(x: 10, y: 10)), CGPoint(x: -80, y: 75))
        let back = t.toPage(t.toView(CGPoint(x: 123.45, y: 678.9)))
        XCTAssertEqual(back.x, 123.45, accuracy: 1e-9)
        XCTAssertEqual(back.y, 678.9, accuracy: 1e-9)
        let r = CGRect(x: 5, y: 6, width: 7, height: 8)
        XCTAssertEqual(t.toPage(t.toView(r)), r)
    }

    func testBoundsIncludeStrokeWidth() {
        XCTAssertEqual(stroke([(10, 20), (30, 5)]).bounds,
                       CGRect(x: 9, y: 4, width: 22, height: 17))
        XCTAssertNil(stroke([]).bounds)
    }

    func testEditKeepsOrderAndReverses() {
        let a = stroke([(0, 0)]), b = stroke([(1, 1)])
        let left = stroke([(0, 0)]), right = stroke([(2, 2)])
        let page = PageDocument(size: CGSize(width: 100, height: 100), strokes: [a, b])
        let split = PageEdit(removals: [.init(index: 0, stroke: a)],
                             insertions: [.init(index: 0, stroke: left), .init(index: 1, stroke: right)])
        let edited = page.applying(split)
        XCTAssertEqual(edited.strokes.map(\.id), [left.id, right.id, b.id])
        XCTAssertEqual(edited.applying(split.inverse), page)
        XCTAssertEqual(page.applying(page.appending(left)).strokes.last, left)
    }

    func testMailboxKeepsNewestAndNeverLosesANewStroke() {
        func live(_ id: StrokeID, _ generation: UInt64) -> LiveStroke {
            LiveStroke(id: id, style: InkStyle(tool: .ballPen, color: .black, width: 1),
                       committed: [], pendingEstimates: [], predicted: [], generation: generation)
        }
        let box = LiveInkMailbox(), first = StrokeID(), second = StrokeID()
        box.post(live(first, 5))
        box.post(live(first, 4))
        XCTAssertEqual(box.latest()?.generation, 5)
        box.post(live(second, 1))
        box.clear(first)
        XCTAssertEqual(box.latest()?.id, second)
        box.clear(second)
        XCTAssertNil(box.latest())
    }

    func testPersistedValuesAreFrozen() {
        XCTAssertEqual(InkTool.allCases.map(\.rawValue), [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(StrokePattern.allCases.map(\.rawValue), [1, 2, 3])
        XCTAssertEqual(PaperColor.allCases.map(\.rawValue), [1, 2, 3])
        XCTAssertEqual(PageFileFormat.magic, Array("INKP".utf8))
        XCTAssertEqual(PageFileFormat.Tag.stroke.rawValue, 0x10)
    }

    func testOnlyHighlighterGoesUnderInk() {
        XCTAssertEqual(InkTool.allCases.filter(\.rendersUnderInk), [.highlighter])
    }
}
