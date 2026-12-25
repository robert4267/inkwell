import CoreContracts
import CoreGraphics
import XCTest
@testable import InkEngine

/// Synthetic, hand-like ink with a fixed random seed for the rich tool tests.
enum RichInk {
    /// SplitMix64, so every run draws the same shaky lines.
    struct Random: RandomNumberGenerator {
        private var state: UInt64
        init(_ seed: Int) { state = UInt64(seed) }

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        /// 0..<1
        mutating func unit() -> Double { Double(next() >> 11) / 9_007_199_254_740_992 }
        mutating func signed() -> Double { unit() * 2 - 1 }
    }

    struct WrongContent: Error {}

    typealias Vector = SIMD2<Double>

    static func rotated(_ path: [Vector], by angle: Double, scale: Double = 1) -> [Vector] {
        let c = cos(angle) * scale, s = sin(angle) * scale
        return path.map { Vector($0.x * c - $0.y * s, $0.x * s + $0.y * c) }
    }

    /// Rounds corners a little, then adds a slow wobble and a fine tremor. `rests` ends with the
    /// quarter of a second of jitter that a held pencil leaves.
    static func handDrawn(_ path: [Vector], _ random: inout Random, wobble: Double = 0.01,
                          step: Double = 2.5, rests: Bool = true) -> [Vector] {
        let count = max(24, Int((PlaneMath.pathLength(path) / step).rounded()))
        let even = PlaneMath.resample(path, count: count)
        let size = PlaneMath.diagonal(path)
        var waves: [(px: Double, py: Double, x: Double, y: Double)] = []
        for k in 1...3 {
            let px = random.unit() * 6.28, py = random.unit() * 6.28
            let x = random.signed() / Double(k), y = random.signed() / Double(k)
            waves.append((px: px, py: py, x: x, y: y))
        }
        var result: [Vector] = []
        for i in even.indices {
            var p = even[i]
            if i > 0, i < count - 1 {
                let sides: Vector = even[i - 1] + even[i + 1]
                p = p / 2 + sides / 4
            }
            let t = Double(i) / Double(count) * 6.28
            for (k, wave) in waves.enumerated() {
                let turn = Double(k + 1) * t
                p.x += size * wobble * wave.x * sin(turn + wave.px)
                p.y += size * wobble * wave.y * sin(turn + wave.py)
            }
            p.x += 0.15 * random.signed()
            p.y += 0.15 * random.signed()
            result.append(p)
        }
        if rests, let end = result.last {
            for _ in 0..<60 {
                let x = 0.4 * random.signed(), y = 0.4 * random.signed()
                result.append(end + Vector(x, y))
            }
        }
        return result
    }

    /// Samples at 240 a second, or spread over `duration`.
    static func points(_ path: [Vector], duration: Double? = nil) -> [StrokePoint] {
        let step = duration.map { $0 / Double(max(path.count - 1, 1)) } ?? 1 / 240
        return path.enumerated().map { i, p in
            StrokePoint(x: Float(p.x), y: Float(p.y), force: 0.3, altitude: 1, azimuth: 0.5,
                        rollAngle: 0.2, timestamp: 10 + Double(i) * step)
        }
    }

    static func stroke(_ path: [Vector], tool: InkTool = .ballPen, width: Float = 2,
                       color: InkColor = .black, duration: Double? = nil) -> Stroke {
        Stroke(style: InkStyle(tool: tool, color: color, width: width), points: points(path, duration: duration))
    }

    /// A straight stroke with a sample every 2 points.
    static func line(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, tool: InkTool = .ballPen,
                     width: Float = 2, color: InkColor = .black) -> Stroke {
        let ends = [Vector(x0, y0), Vector(x1, y1)]
        let count = max(2, Int(PlaneMath.pathLength(ends) / 2) + 1)
        return stroke(PlaneMath.resample(ends, count: count), tool: tool, width: width, color: color)
    }

    static func ellipse(_ center: Vector, _ a: Double, _ b: Double, count: Int = 120) -> [Vector] {
        (0...count).map { i in
            let t = Double(i) / Double(count) * 2 * Double.pi
            return center + Vector(a * cos(t), b * sin(t))
        }
    }

    static func page(_ strokes: [Stroke] = [], items: [PageItem] = []) -> PageDocument {
        PageDocument(size: CGSize(width: 595, height: 842), items: items, strokes: strokes)
    }

    static func shape(_ kind: ShapeItem.Kind, _ frame: CGRect, rotation: CGFloat = 0,
                      fill: InkColor? = nil) -> PageItem {
        PageItem(frame: frame, rotation: rotation, content: .shape(ShapeItem(kind: kind, fill: fill)))
    }

    static func note(_ frame: CGRect, rotation: CGFloat = 0) -> PageItem {
        PageItem(frame: frame, rotation: rotation, content: .stickyNote(StickyNote(color: .white)))
    }

    static func text(_ frame: CGRect, rotation: CGFloat = 0, link: ItemLink? = nil) -> PageItem {
        PageItem(frame: frame, rotation: rotation, content: .text(TextBox(text: "Hello", link: link)))
    }

    static func image(_ frame: CGRect, crop: [CGPoint] = []) -> PageItem {
        let asset = PageAsset(kind: .image, data: Data([1, 2, 3]))
        return PageItem(frame: frame, content: .image(ImageItem(asset: asset, crop: crop)))
    }

    static func arrow(from start: CGPoint, to end: CGPoint, _ startItem: ItemID? = nil,
                      _ endItem: ItemID? = nil) -> PageItem {
        let blank = PageItem(frame: .zero, content: .shape(ShapeItem(kind: .arrow)))
        return ItemEditor.connector(blank, from: start, to: end, startItem: startItem, endItem: endItem)
    }

    /// Applies the edit, checks that undoing it restores the page exactly, and returns the new page.
    static func apply(_ edit: PageEdit, to page: PageDocument, file: StaticString = #filePath,
                      line: UInt = #line) -> PageDocument {
        let after = page.applying(edit)
        XCTAssertEqual(after.applying(edit.inverse), page, "undo must restore the page", file: file, line: line)
        XCTAssertEqual(after.applying(edit.inverse).applying(edit), after, "redo must repeat the edit",
                       file: file, line: line)
        return after
    }
}

func assertRichInkClose(_ a: CGPoint?, _ b: CGPoint?, accuracy: CGFloat = 0.01,
                        file: StaticString = #filePath, line: UInt = #line) {
    guard let a, let b else {
        XCTFail("missing point", file: file, line: line)
        return
    }
    XCTAssertEqual(a.x, b.x, accuracy: accuracy, file: file, line: line)
    XCTAssertEqual(a.y, b.y, accuracy: accuracy, file: file, line: line)
}

final class RichToolsTests: XCTestCase {
    // MARK: Connectors

    func testAttachedArrowFollowsAMovedShape() throws {
        let box = RichInk.shape(.rectangle, CGRect(x: 100, y: 100, width: 80, height: 40))
        let arrow = RichInk.arrow(from: CGPoint(x: 300, y: 300), to: CGPoint(x: 180, y: 120), nil, box.id)
        let page = RichInk.page(items: [box, arrow])
        let moved = box.with(frame: box.frame.offsetBy(dx: 50, dy: -20))
        let after = RichInk.apply(ItemEditor.replace(moved, in: page), to: page)

        XCTAssertEqual(after.items.map(\.id), [box.id, arrow.id])
        XCTAssertEqual(after.items[0], moved)
        let ends = try XCTUnwrap(ItemEditor.ends(of: after.items[1]))
        assertRichInkClose(ends.start, CGPoint(x: 300, y: 300))
        assertRichInkClose(ends.end, CGPoint(x: 230, y: 100))
        XCTAssertEqual(try connector(after.items[1]).endItem, box.id)
    }

    func testAttachedArrowFollowsResizeAndRotation() throws {
        let box = RichInk.shape(.rectangle, CGRect(x: 100, y: 100, width: 80, height: 40))
        let arrow = RichInk.arrow(from: CGPoint(x: 180, y: 120), to: CGPoint(x: 400, y: 120), box.id)
        let page = RichInk.page(items: [arrow, box])
        let changed = box.with(frame: CGRect(x: 100, y: 100, width: 160, height: 40), rotation: .pi / 2)
        let after = RichInk.apply(ItemEditor.replace(changed, in: page), to: page)
        // The right-hand anchor of a 160 x 40 box at (180, 120), turned a quarter clockwise.
        assertRichInkClose(try XCTUnwrap(ItemEditor.ends(of: after.items[0])).start, CGPoint(x: 180, y: 200))
    }

    func testChangingOnlyContentLeavesConnectorsAlone() {
        let box = RichInk.shape(.rectangle, CGRect(x: 100, y: 100, width: 80, height: 40), rotation: 0.3)
        let anchor = ItemEditor.anchors(of: box)[1]
        let page = RichInk.page(items: [box, RichInk.arrow(from: anchor, to: .zero, box.id)])
        let edit = ItemEditor.replace(box.with(content: .shape(ShapeItem(kind: .ellipse))), in: page)
        XCTAssertEqual(edit.itemInsertions.map(\.index), [0])
        _ = RichInk.apply(edit, to: page)
    }

    func testDeletingAShapeLetsItsArrowGo() throws {
        let box = RichInk.shape(.rectangle, CGRect(x: 100, y: 100, width: 80, height: 40))
        let other = RichInk.shape(.ellipse, CGRect(x: 400, y: 100, width: 80, height: 40))
        let arrow = RichInk.arrow(from: CGPoint(x: 180, y: 120), to: CGPoint(x: 400, y: 120), box.id, other.id)
        let page = RichInk.page(items: [box, other, arrow])
        let after = RichInk.apply(ItemEditor.delete(box.id, in: page), to: page)
        XCTAssertEqual(after.items.map(\.id), [other.id, arrow.id])
        let shape = try connector(after.items[1])
        XCTAssertNil(shape.startItem)
        XCTAssertEqual(shape.endItem, other.id)
        XCTAssertEqual(after.items[1].frame, arrow.frame)
    }

    func testNearestAnchor() {
        let box = RichInk.shape(.rectangle, CGRect(x: 100, y: 100, width: 80, height: 40))
        let triangle = RichInk.shape(.triangle, CGRect(x: 300, y: 100, width: 80, height: 40))
        let arrow = RichInk.arrow(from: CGPoint(x: 183, y: 121), to: .zero)
        let page = RichInk.page(items: [box, triangle, arrow])
        let near = CGPoint(x: 184, y: 122)
        XCTAssertEqual(ItemEditor.nearestAnchor(to: near, in: page, within: 12),
                       ConnectorAnchor(item: box.id, point: CGPoint(x: 180, y: 120)))
        XCTAssertNil(ItemEditor.nearestAnchor(to: near, in: page, within: 12, excluding: [box.id]))
        XCTAssertNil(ItemEditor.nearestAnchor(to: CGPoint(x: 220, y: 220), in: page, within: 12))
        // On the slanted side, not at the corner of the frame.
        assertRichInkClose(ItemEditor.nearestAnchor(to: CGPoint(x: 380, y: 118), of: triangle),
                           CGPoint(x: 360, y: 120))
        XCTAssertTrue(ItemEditor.anchors(of: arrow).isEmpty)
    }

    // MARK: Sticky notes

    func testInkTravelsWithItsNote() {
        let note = RichInk.note(CGRect(x: 100, y: 100, width: 200, height: 200))
        let on = RichInk.line(120, 150, 220, 150)
        let mostlyOff = RichInk.line(280, 150, 400, 150)
        let away = RichInk.line(400, 400, 500, 400)
        let page = RichInk.page([away, on, mostlyOff], items: [note])
        XCTAssertEqual(ItemEditor.strokes(onNote: note.id, in: page), [on.id])

        let moved = note.with(frame: note.frame.offsetBy(dx: 30, dy: 40))
        let after = RichInk.apply(ItemEditor.replace(moved, in: page), to: page)
        XCTAssertEqual(after.strokes.map(\.id), page.strokes.map(\.id))
        XCTAssertEqual(after.strokes[0], away)
        XCTAssertEqual(after.strokes[2], mostlyOff)
        assertRichInkClose(after.strokes[1].points.first?.location, CGPoint(x: 150, y: 190))
    }

    func testResizingANote() {
        let note = RichInk.note(CGRect(x: 100, y: 100, width: 200, height: 200))
        let ink = RichInk.line(120, 150, 220, 150, width: 2)
        let page = RichInk.page([ink], items: [note])
        let wider = ItemEditor.replace(note.with(frame: CGRect(x: 60, y: 100, width: 240, height: 200)), in: page)
        let afterWider = RichInk.apply(wider, to: page)
        assertRichInkClose(afterWider.strokes[0].points.first?.location, CGPoint(x: 80, y: 150))
        XCTAssertEqual(afterWider.strokes[0].style.width, 2)

        let double = ItemEditor.replace(note.with(frame: CGRect(x: 100, y: 100, width: 400, height: 400)), in: page)
        let afterDouble = RichInk.apply(double, to: page)
        assertRichInkClose(afterDouble.strokes[0].points.first?.location, CGPoint(x: 140, y: 200))
        XCTAssertEqual(afterDouble.strokes[0].style.width, 4, accuracy: 0.001)
    }

    /// A copy lies partly on its original, so the ink of both is under the copy.
    func testDeletingACopyKeepsTheInkBelow() {
        let note = RichInk.note(CGRect(x: 100, y: 100, width: 200, height: 200))
        let copy = RichInk.note(CGRect(x: 116, y: 116, width: 200, height: 200))
        let own = RichInk.line(140, 180, 220, 180), copied = RichInk.line(156, 196, 236, 196)
        let page = RichInk.page([own, copied], items: [note, copy])
        let after = RichInk.apply(ItemEditor.delete(items: [copy.id], strokes: [copied.id], in: page), to: page)
        XCTAssertEqual(after.strokes, [own])
        XCTAssertEqual(after.items, [note])
    }

    func testRotatedNoteAndOverlappingNotes() {
        let lower = RichInk.note(CGRect(x: 100, y: 100, width: 200, height: 100), rotation: .pi / 2)
        let upper = RichInk.note(CGRect(x: 180, y: 60, width: 200, height: 60))
        let onLower = RichInk.line(200, 180, 200, 240)
        let onUpper = RichInk.line(200, 80, 200, 110)
        let page = RichInk.page([onLower, onUpper], items: [lower, upper])
        XCTAssertEqual(ItemEditor.strokes(onNote: lower.id, in: page), [onLower.id])
        XCTAssertEqual(ItemEditor.strokes(onNote: upper.id, in: page), [onUpper.id])
        let after = RichInk.apply(ItemEditor.delete(lower.id, in: page), to: page)
        XCTAssertEqual(after.strokes, [onUpper])
        XCTAssertEqual(after.items, [upper])
    }

    func testCollapsedNoteKeepsItsInk() throws {
        for rotation in [CGFloat(0), 0.4] {
            let note = RichInk.note(CGRect(x: 100, y: 100, width: 200, height: 200), rotation: rotation)
            let onNote = RichInk.line(160, 190, 230, 200), beside = RichInk.line(400, 150, 480, 150)
            let page = RichInk.page([onNote, beside], items: [note])
            let collapsed = note.with(content: .stickyNote(StickyNote(color: .white, isCollapsed: true)))
            let edit = ItemEditor.replace(collapsed, in: page)
            let after = RichInk.apply(edit, to: page)
            XCTAssertEqual(after.strokes, [beside])
            XCTAssertEqual(after.applying(edit.inverse), page)

            // Written where the open note was, so it does not belong to the note.
            let later = RichInk.line(200, 220, 240, 220)
            let busy = after.applying(after.appending(later))
            XCTAssertEqual(ItemEditor.strokes(onNote: note.id, in: busy), [])

            let moved = try XCTUnwrap(busy.items.first).with(frame: note.frame.offsetBy(dx: 30, dy: 40))
            let elsewhere = RichInk.apply(ItemEditor.replace(moved, in: busy), to: busy)
            let open = moved.with(content: .stickyNote(StickyNote(color: .white)))
            let final = RichInk.apply(ItemEditor.replace(open, in: elsewhere), to: elsewhere)
            XCTAssertEqual(final.strokes.map(\.id), [beside.id, later.id, onNote.id])
            for (old, new) in zip(onNote.points, final.strokes[2].points) {
                XCTAssertEqual(new.x, old.x + 30, accuracy: 0.01)
                XCTAssertEqual(new.y, old.y + 40, accuracy: 0.01)
            }
        }
    }

    // MARK: Hit testing

    func testTopmostHitPrefersInkThenHighlighterThenItems() {
        let box = RichInk.text(CGRect(x: 100, y: 100, width: 100, height: 40))
        let pen = RichInk.line(100, 120, 200, 120)
        let marker = RichInk.line(100, 120, 200, 120, tool: .highlighter, width: 20)
        let page = RichInk.page([pen, marker], items: [box])
        let hits = PageHitTester(page: page)
        XCTAssertEqual(hits.topmost(at: CGPoint(x: 150, y: 122), tolerance: 3), .stroke(pen.id))
        XCTAssertEqual(hits.topmost(at: CGPoint(x: 150, y: 128), tolerance: 1), .stroke(marker.id))
        XCTAssertEqual(hits.topmost(at: CGPoint(x: 150, y: 138), tolerance: 1), .item(box.id))
        XCTAssertNil(hits.topmost(at: CGPoint(x: 150, y: 160), tolerance: 5))
        XCTAssertNil(hits.stroke(at: CGPoint(x: 150, y: 120), tolerance: 3, tools: [.tape]))
    }

    func testStrokeHitUsesTheLineAndNotItsBox() {
        let diagonal = RichInk.line(100, 100, 300, 300)
        let hits = PageHitTester(page: RichInk.page([diagonal]))
        XCTAssertNil(hits.stroke(at: CGPoint(x: 280, y: 120), tolerance: 5))
        XCTAssertEqual(hits.stroke(at: CGPoint(x: 203, y: 199), tolerance: 5), diagonal.id)
    }

    func testItemHitsRespectRotationOutlineAndFill() {
        let turned = RichInk.text(CGRect(x: 100, y: 100, width: 200, height: 20), rotation: .pi / 2)
        let empty = RichInk.shape(.ellipse, CGRect(x: 300, y: 300, width: 100, height: 100))
        let under = RichInk.note(CGRect(x: 340, y: 340, width: 20, height: 20))
        let page = RichInk.page(items: [turned, under, empty])
        let hits = PageHitTester(page: page)
        XCTAssertEqual(hits.item(at: CGPoint(x: 200, y: 30), tolerance: 2), turned.id)
        XCTAssertNil(hits.item(at: CGPoint(x: 110, y: 110), tolerance: 2))
        XCTAssertEqual(hits.item(at: CGPoint(x: 300, y: 350), tolerance: 3), empty.id)
        XCTAssertEqual(hits.item(at: CGPoint(x: 350, y: 350), tolerance: 3), under.id)
        XCTAssertEqual(hits.item(at: CGPoint(x: 380, y: 350), tolerance: 3), empty.id)
        // Corner of the ellipse's frame.
        XCTAssertNil(hits.item(at: CGPoint(x: 303, y: 303), tolerance: 3))
    }

    func testLinksAreFound() {
        let link = ItemLink.page(PageID())
        let page = RichInk.page(items: [RichInk.text(CGRect(x: 10, y: 10, width: 100, height: 30), link: link),
                                        RichInk.text(CGRect(x: 10, y: 100, width: 100, height: 30))])
        let hits = PageHitTester(page: page)
        XCTAssertEqual(hits.link(at: CGPoint(x: 50, y: 20), tolerance: 2), link)
        XCTAssertNil(hits.link(at: CGPoint(x: 50, y: 110), tolerance: 2))
    }

    // MARK: Tape

    func testTapeTogglesAndKeepsItsIdentity() {
        let pen = RichInk.line(0, 10, 100, 10)
        let first = RichInk.line(0, 10, 100, 10, tool: .tape, width: 20)
        let second = RichInk.line(0, 50, 100, 50, tool: .tape, width: 20)
        let page = RichInk.page([first, pen, second])
        let shown = RichInk.apply(TapeEditor.toggle(first.id, in: page), to: page)
        XCTAssertEqual(shown.strokes.map(\.id), page.strokes.map(\.id))
        XCTAssertEqual(shown.strokes.map(TapeEditor.isRevealed), [true, false, false])
        XCTAssertEqual(RichInk.apply(TapeEditor.toggle(first.id, in: shown), to: shown), page)
        XCTAssertTrue(TapeEditor.toggle(pen.id, in: page).isEmpty)

        let all = RichInk.apply(TapeEditor.revealAll(in: shown), to: shown)
        XCTAssertEqual(all.strokes.map(TapeEditor.isRevealed), [true, false, true])
        XCTAssertEqual(RichInk.apply(TapeEditor.hideAll(in: all), to: all), page)
        XCTAssertTrue(TapeEditor.hideAll(in: page).isEmpty)
        XCTAssertEqual(RichInk.apply(TapeEditor.removeAll(in: page), to: page).strokes, [pen])
    }

    // MARK: Circle to lasso

    func testLoopAroundWritingIsNoticed() throws {
        var random = RichInk.Random(5)
        let word = RichInk.line(180, 200, 240, 205)
        let outside = RichInk.line(400, 200, 460, 200)
        let path = RichInk.handDrawn(RichInk.ellipse(SIMD2(210, 200), 60, 30), &random, rests: false)
        let loop = RichInk.stroke(path)
        let page = RichInk.page([word, outside, loop])
        let found = try XCTUnwrap(LoopDetector().encircled(by: loop, in: page))
        XCTAssertEqual(found.loop, loop.id)
        XCTAssertEqual(found.selection.strokes, [word.id])
        XCTAssertTrue(found.contains(CGPoint(x: 210, y: 210)))
        XCTAssertFalse(found.contains(CGPoint(x: 300, y: 200)))
    }

    func testLoopsThatAreNotAWishToSelect() {
        var random = RichInk.Random(6)
        let word = RichInk.line(180, 200, 240, 205)
        let detector = LoopDetector()
        let ring = RichInk.ellipse(SIMD2(210, 200), 60, 30)
        let elsewhere = RichInk.stroke(RichInk.ellipse(SIMD2(210, 400), 60, 30))
        let letter = RichInk.stroke(RichInk.ellipse(SIMD2(210, 202), 4, 5))
        let open = RichInk.stroke(RichInk.handDrawn(Array(ring.prefix(80)), &random))
        let twice = RichInk.stroke(ring + ring)
        let marker = RichInk.stroke(ring, tool: .highlighter)
        for stroke in [elsewhere, letter, open, twice, marker] {
            XCTAssertNil(detector.encircled(by: stroke, in: RichInk.page([word, stroke])))
        }
    }

    private func connector(_ item: PageItem) throws -> ShapeItem {
        guard case .shape(let shape) = item.content else { throw RichInk.WrongContent() }
        return shape
    }
}
