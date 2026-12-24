import CoreContracts
import CoreGraphics
import XCTest

final class CoreContractsTests: XCTestCase {
    func testTextSavedBeforeSpansExistedStillLoads() throws {
        let box = TextBox(text: "Hello", style: TextStyle(size: 20, isBold: true))
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(box)) as? [String: Any])
        saved["spans"] = nil
        let old = try JSONSerialization.data(withJSONObject: saved)
        XCTAssertEqual(try JSONDecoder().decode(TextBox.self, from: old), box)
    }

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
        XCTAssertEqual(PaperTemplate.Kind.allCases.map(\.rawValue), Array(1...74))
        XCTAssertEqual(ShapeItem.Kind.allCases.map(\.rawValue), Array(1...7))
        XCTAssertEqual(PageFileFormat.magic, Array("INKP".utf8))
        XCTAssertEqual(PageFileFormat.Tag.stroke.rawValue, 0x10)
    }

    func testOnlyHighlighterGoesUnderInk() {
        XCTAssertEqual(InkTool.allCases.filter(\.rendersUnderInk), [.highlighter])
    }

    func testItemAndPaperEditsAreReversible() {
        let box = PageItem(frame: CGRect(x: 10, y: 10, width: 80, height: 30),
                           content: .text(TextBox(text: "a")))
        let note = PageItem(frame: CGRect(x: 0, y: 0, width: 50, height: 50),
                            content: .stickyNote(StickyNote(color: .white)))
        let start = PageDocument(size: CGSize(width: 100, height: 100), items: [box, note])
        let moved = start.replacing([box.with(frame: CGRect(x: 20, y: 20, width: 80, height: 30))])
        XCTAssertEqual(start.applying(moved).items.map(\.id), [box.id, note.id])
        XCTAssertEqual(start.applying(moved).items[0].frame.minX, 20)
        XCTAssertEqual(start.applying(moved).applying(moved.inverse), start)

        let dark = start.changingPaper(to: Paper(color: .dark, template: PaperTemplate(kind: .dotted)))
        XCTAssertTrue(dark.changesBackdrop)
        XCTAssertTrue(start.applying(dark).paper.isDark)
        XCTAssertEqual(start.applying(dark).applying(dark.inverse), start)
        XCTAssertTrue(start.changingPaper(to: start.paper).isEmpty)
    }

    func testDefaultInkFollowsThePaper() {
        XCTAssertEqual(InkColor.black.adapted(toDarkPaper: true), .white)
        XCTAssertEqual(InkColor.white.adapted(toDarkPaper: false), .black)
        XCTAssertEqual(InkColor.black.adapted(toDarkPaper: false), .black)
        let blue = InkColor(red: 0.1, green: 0.3, blue: 0.85)
        XCTAssertEqual(blue.adapted(toDarkPaper: true), blue)
    }

    func testRotationTurnsAroundTheCentre() {
        let item = PageItem(frame: CGRect(x: 0, y: 0, width: 40, height: 20), rotation: .pi / 2,
                            content: .shape(ShapeItem(kind: .rectangle)))
        XCTAssertEqual(item.bounds.midX, 20, accuracy: 0.001)
        XCTAssertEqual(item.bounds.width, 20, accuracy: 0.001)
        XCTAssertEqual(item.bounds.height, 40, accuracy: 0.001)
    }
}
