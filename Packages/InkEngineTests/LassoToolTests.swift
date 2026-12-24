import CoreContracts
import CoreGraphics
import XCTest
@testable import InkEngine

final class LassoToolTests: XCTestCase {
    private let lasso = LassoTool()

    private func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> [CGPoint] {
        [CGPoint(x: x, y: y), CGPoint(x: x + width, y: y),
         CGPoint(x: x + width, y: y + height), CGPoint(x: x, y: y + height)]
    }

    private func select(_ page: PageDocument, _ path: [CGPoint], _ filter: LassoSettings.Filter = .all) -> PageSelection {
        lasso.select(in: page, path: path, settings: LassoSettings(filter: filter))
    }

    // MARK: Selecting

    func testStrokeCountsWhenMostOfItIsInside() {
        let mostlyIn = RichInk.line(50, 20, 110, 20)
        let mostlyOut = RichInk.line(90, 50, 150, 50)
        let page = RichInk.page([mostlyIn, mostlyOut])
        XCTAssertEqual(select(page, box(0, 0, 100, 100)).strokes, [mostlyIn.id])
    }

    func testConcavePathLeavesOutWhatItGoesAround() {
        // A "C" open to the right, with ink in its mouth and in its back.
        let path = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 20), CGPoint(x: 20, y: 20),
                    CGPoint(x: 20, y: 80), CGPoint(x: 100, y: 80), CGPoint(x: 100, y: 100), CGPoint(x: 0, y: 100)]
        let inMouth = RichInk.line(40, 50, 80, 50)
        let inBack = RichInk.line(10, 30, 10, 70)
        let inArm = RichInk.line(30, 90, 90, 90)
        let page = RichInk.page([inMouth, inBack, inArm])
        XCTAssertEqual(select(page, path).strokes, [inBack.id, inArm.id])
    }

    func testPathThatOverlapsItselfStillCountsAsInside() {
        let ring = RichInk.ellipse(SIMD2(50, 50), 40, 40).map { PlaneMath.cgPoint($0) }
        let ink = RichInk.line(40, 50, 60, 50)
        XCTAssertEqual(select(RichInk.page([ink]), ring + ring).strokes, [ink.id])
    }

    func testRandomPathsAgreeWithTheAngleDefinition() {
        var random = RichInk.Random(21)
        for _ in 0..<10 {
            let path = (0..<12).map { _ in CGPoint(x: random.unit() * 100, y: random.unit() * 100) }
            guard let region = WindingRegion(path) else { return XCTFail("no region") }
            for _ in 0..<200 {
                let p = SIMD2(random.unit() * 120 - 10, random.unit() * 120 - 10)
                var turning = 0.0
                for i in path.indices {
                    turning += PlaneMath.turn(from: PlaneMath.vector(path[i]) - p,
                                              to: PlaneMath.vector(path[(i + 1) % path.count]) - p)
                }
                XCTAssertEqual(region.contains(PlaneMath.cgPoint(p)), abs(turning) > 1)
            }
        }
    }

    func testRectangleModeUsesOppositeCorners() {
        let ink = RichInk.line(40, 50, 60, 50)
        let page = RichInk.page([ink])
        let settings = LassoSettings(shape: .rectangle)
        let drag = [CGPoint(x: 80, y: 80), CGPoint(x: 70, y: 40), CGPoint(x: 20, y: 20)]
        XCTAssertEqual(lasso.select(in: page, path: drag, settings: settings).strokes, [ink.id])
        XCTAssertTrue(lasso.select(in: page, path: [CGPoint(x: 5, y: 5)], settings: settings).isEmpty)
    }

    func testFiltersByToolAndType() {
        let strokes = [InkTool.fountainPen, .pencil, .highlighter, .tape].map { RichInk.line(20, 20, 80, 20, tool: $0) }
        let frame = CGRect(x: 20, y: 40, width: 40, height: 40)
        let items = [RichInk.text(frame), RichInk.image(frame), RichInk.shape(.ellipse, frame), RichInk.note(frame)]
        let page = RichInk.page(strokes, items: items)
        let path = box(0, 0, 100, 100)
        XCTAssertEqual(select(page, path).strokes, strokes.map(\.id))
        XCTAssertEqual(select(page, path).items, items.map(\.id))
        XCTAssertEqual(select(page, path, .handwriting).strokes, [strokes[0].id, strokes[1].id])
        XCTAssertEqual(select(page, path, .highlighter).strokes, [strokes[2].id])
        XCTAssertEqual(select(page, path, .tape).strokes, [strokes[3].id])
        XCTAssertEqual(select(page, path, .text).items, [items[0].id])
        XCTAssertEqual(select(page, path, .images).items, [items[1].id])
        XCTAssertEqual(select(page, path, .shapes).items, [items[2].id])
        XCTAssertEqual(select(page, path, .stickyNotes).items, [items[3].id])
        XCTAssertTrue(select(page, path, []).isEmpty)
    }

    func testItemsRespectRotationAndSize() {
        // Upright after a quarter turn: x 190...210, y 10...210.
        let turned = RichInk.text(CGRect(x: 100, y: 100, width: 200, height: 20), rotation: .pi / 2)
        let page = RichInk.page(items: [turned])
        XCTAssertEqual(select(page, box(180, 0, 40, 220)).items, [turned.id])
        XCTAssertTrue(select(page, box(100, 95, 70, 30)).isEmpty)

        let picture = RichInk.image(CGRect(x: 0, y: 0, width: 400, height: 400))
        let withPicture = RichInk.page(items: [picture])
        XCTAssertTrue(select(withPicture, box(180, 180, 40, 40)).isEmpty)
        XCTAssertEqual(select(withPicture, box(80, 80, 240, 240)).items, [picture.id])
    }

    func testBoundsIncludeLineWidth() {
        let page = RichInk.page([RichInk.line(20, 20, 80, 20, width: 10)])
        XCTAssertEqual(select(page, box(0, 0, 100, 100)).bounds, CGRect(x: 15, y: 15, width: 70, height: 10))
    }

    // MARK: Transforming

    private func holding(_ page: PageDocument) -> PageSelection {
        PageSelection(strokes: page.strokes.map(\.id), items: page.items.map(\.id), bounds: .null)
    }

    func testMoveKeepsIdentityAndOrder() {
        let page = RichInk.page([RichInk.line(0, 0, 10, 0), RichInk.line(0, 10, 10, 10), RichInk.line(0, 20, 10, 20)])
        let middle = PageSelection(strokes: [page.strokes[1].id], items: [], bounds: .null)
        let edit = lasso.transform(middle, by: CGAffineTransform(translationX: 5, y: 7), in: page)
        let after = RichInk.apply(edit, to: page)
        XCTAssertEqual(after.strokes.map(\.id), page.strokes.map(\.id))
        XCTAssertEqual(after.strokes[0], page.strokes[0])
        assertRichInkClose(after.strokes[1].points[0].location, CGPoint(x: 5, y: 17))
        XCTAssertEqual(after.strokes[1].style, page.strokes[1].style)
        XCTAssertEqual(lasso.refreshed(middle, in: after).bounds.minX, 4, accuracy: 0.001)
        XCTAssertTrue(lasso.transform(middle, by: .identity, in: page).isEmpty)
        XCTAssertTrue(lasso.transform(middle, by: CGAffineTransform(scaleX: 0, y: 1), in: page).isEmpty)
    }

    func testRotationTurnsPencilAnglesAndScaleChangesWidth() {
        let page = RichInk.page([RichInk.line(0, 0, 10, 0, width: 2)])
        let turned = RichInk.apply(lasso.transform(holding(page), by: CGAffineTransform(rotationAngle: 0.7), in: page),
                                   to: page).strokes[0]
        XCTAssertEqual(turned.points[0].azimuth, 1.2, accuracy: 1e-4)
        XCTAssertEqual(turned.points[0].rollAngle, 0.9, accuracy: 1e-4)
        XCTAssertEqual(turned.style.width, 2)

        let stretched = RichInk.apply(lasso.transform(holding(page), by: CGAffineTransform(scaleX: 4, y: 1), in: page),
                                      to: page).strokes[0]
        XCTAssertEqual(stretched.points[0].azimuth, 0.5, accuracy: 1e-4)
        XCTAssertEqual(stretched.style.width, 4, accuracy: 1e-4)
    }

    func testRotatedItemsScaleAlongTheirOwnSides() {
        let upright = RichInk.shape(.rectangle, CGRect(x: 0, y: 0, width: 100, height: 40), rotation: .pi / 2)
        let page = RichInk.page(items: [upright])
        let after = RichInk.apply(lasso.transform(holding(page), by: CGAffineTransform(scaleX: 3, y: 1), in: page), to: page)
        // Its height points sideways on the page, so the height grows.
        XCTAssertEqual(after.items[0].frame.width, 100, accuracy: 0.001)
        XCTAssertEqual(after.items[0].frame.height, 120, accuracy: 0.001)
        XCTAssertEqual(after.items[0].rotation, .pi / 2, accuracy: 0.001)

        let mirrored = RichInk.apply(lasso.transform(holding(page), by: CGAffineTransform(scaleX: -1, y: 1), in: page),
                                     to: page)
        XCTAssertEqual(mirrored.items[0].frame.width, 100, accuracy: 0.001)
        XCTAssertEqual(mirrored.items[0].rotation, .pi / 2, accuracy: 0.001)
    }

    func testTextGrowsEvenlyAndReflowsSideways() throws {
        let page = RichInk.page(items: [RichInk.text(CGRect(x: 0, y: 0, width: 100, height: 40))])
        let even = RichInk.apply(lasso.transform(holding(page), by: CGAffineTransform(scaleX: 2, y: 2), in: page), to: page)
        XCTAssertEqual(try style(even.items[0]).size, 32, accuracy: 0.001)
        XCTAssertEqual(try style(even.items[0]).padding, 12, accuracy: 0.001)
        let wide = RichInk.apply(lasso.transform(holding(page), by: CGAffineTransform(scaleX: 2, y: 1), in: page), to: page)
        XCTAssertEqual(try style(wide.items[0]), try style(page.items[0]))
        XCTAssertEqual(wide.items[0].frame.width, 200, accuracy: 0.001)
    }

    func testConnectorsFollowOrLetGo() throws {
        let a = RichInk.shape(.rectangle, CGRect(x: 0, y: 0, width: 40, height: 40))
        let b = RichInk.shape(.rectangle, CGRect(x: 200, y: 0, width: 40, height: 40))
        let arrow = RichInk.arrow(from: CGPoint(x: 40, y: 20), to: CGPoint(x: 200, y: 20), a.id, b.id)
        let page = RichInk.page(items: [a, b, arrow])
        let down = CGAffineTransform(translationX: 0, y: 100)

        let onlyA = PageSelection(strokes: [], items: [a.id], bounds: .null)
        var after = RichInk.apply(lasso.transform(onlyA, by: down, in: page), to: page)
        var ends = try XCTUnwrap(ItemEditor.ends(of: after.items[2]))
        assertRichInkClose(ends.start, CGPoint(x: 40, y: 120))
        assertRichInkClose(ends.end, CGPoint(x: 200, y: 20))
        XCTAssertEqual(try shape(after.items[2]).startItem, a.id)

        let onlyArrow = PageSelection(strokes: [], items: [arrow.id], bounds: .null)
        after = RichInk.apply(lasso.transform(onlyArrow, by: down, in: page), to: page)
        ends = try XCTUnwrap(ItemEditor.ends(of: after.items[2]))
        assertRichInkClose(ends.start, CGPoint(x: 40, y: 120))
        XCTAssertNil(try shape(after.items[2]).startItem)
        XCTAssertNil(try shape(after.items[2]).endItem)

        after = RichInk.apply(lasso.transform(holding(page), by: down, in: page), to: page)
        XCTAssertEqual(try shape(after.items[2]).startItem, a.id)
        XCTAssertEqual(try shape(after.items[2]).endItem, b.id)
        assertRichInkClose(try XCTUnwrap(ItemEditor.ends(of: after.items[2])).end, CGPoint(x: 200, y: 120))
    }

    // MARK: Other edits

    func testRecolorSkipsImagesAndKeepsTransparency() throws {
        let faint = InkColor(red: 1, green: 1, blue: 0, alpha: 0.4), red = InkColor(red: 1, green: 0, blue: 0)
        let frame = CGRect(x: 0, y: 0, width: 40, height: 40)
        let page = RichInk.page([RichInk.line(0, 0, 9, 0), RichInk.line(0, 0, 9, 0, tool: .highlighter, color: faint)],
                                items: [RichInk.image(frame), RichInk.text(frame), RichInk.shape(.line, frame)])
        let after = RichInk.apply(lasso.recolor(holding(page), to: red, in: page), to: page)
        XCTAssertEqual(after.strokes[0].style.color, red)
        XCTAssertEqual(after.strokes[1].style.color, InkColor(red: 1, green: 0, blue: 0, alpha: 0.4))
        XCTAssertEqual(after.items[0], page.items[0])
        XCTAssertEqual(try style(after.items[1]).color, red)
        XCTAssertEqual(try shape(after.items[2]).color, red)
        XCTAssertTrue(lasso.recolor(holding(after), to: red, in: after).isEmpty)
    }

    func testDuplicateMakesNewElementsThatPointAtEachOther() throws {
        let a = RichInk.shape(.rectangle, CGRect(x: 0, y: 0, width: 40, height: 40))
        let b = RichInk.shape(.rectangle, CGRect(x: 200, y: 0, width: 40, height: 40))
        let arrow = RichInk.arrow(from: CGPoint(x: 40, y: 20), to: CGPoint(x: 200, y: 20), a.id, b.id)
        let page = RichInk.page([RichInk.line(0, 0, 10, 0), RichInk.line(0, 9, 10, 9)], items: [a, arrow, b])
        let some = PageSelection(strokes: [page.strokes[0].id], items: [a.id, arrow.id], bounds: .null)
        let result = lasso.duplicate(some, offset: CGVector(dx: 10, dy: 10), in: page)
        let after = RichInk.apply(result.edit, to: page)
        XCTAssertEqual(Array(after.items.prefix(3)), page.items)
        XCTAssertEqual(Array(after.strokes.prefix(2)), page.strokes)
        XCTAssertEqual(result.selection.items, after.items.suffix(2).map(\.id))
        XCTAssertEqual(result.selection.strokes, after.strokes.suffix(1).map(\.id))
        XCTAssertEqual(Set(after.items.map(\.id)).count, 5)
        let copy = try shape(after.items[4])
        XCTAssertEqual(copy.startItem, after.items[3].id)
        XCTAssertNil(copy.endItem)
        assertRichInkClose(after.strokes[2].points[0].location, CGPoint(x: 10, y: 10))
        XCTAssertEqual(result.selection, lasso.refreshed(result.selection, in: after))
    }

    func testReorder() {
        let page = RichInk.page((0..<5).map { RichInk.line(0, Double($0) * 10, 10, Double($0) * 10) },
                                items: (0..<3).map { RichInk.note(CGRect(x: 0, y: 200 + $0 * 50, width: 40, height: 40)) })
        let s = page.strokes.map(\.id), i = page.items.map(\.id)
        // Given out of order on purpose.
        let some = PageSelection(strokes: [s[3], s[1]], items: [i[1]], bounds: .null)
        let front = RichInk.apply(lasso.reorder(some, toFront: true, in: page), to: page)
        XCTAssertEqual(front.strokes.map(\.id), [s[0], s[2], s[4], s[1], s[3]])
        XCTAssertEqual(front.items.map(\.id), [i[0], i[2], i[1]])
        XCTAssertTrue(lasso.reorder(some, toFront: true, in: front).isEmpty)
        let back = RichInk.apply(lasso.reorder(some, toFront: false, in: page), to: page)
        XCTAssertEqual(back.strokes.map(\.id), [s[1], s[3], s[0], s[2], s[4]])
        XCTAssertEqual(back.items.map(\.id), [i[1], i[0], i[2]])
    }

    func testRandomEditsAreReversible() {
        var random = RichInk.Random(77)
        var page = RichInk.page((0..<30).map { i in
            RichInk.line(random.unit() * 500, random.unit() * 700, random.unit() * 500, random.unit() * 700,
                         tool: InkTool.allCases[i % InkTool.allCases.count])
        }, items: (0..<8).map { i in
            let frame = CGRect(x: random.unit() * 400, y: random.unit() * 600, width: 60 + random.unit() * 90, height: 70)
            return i % 2 == 0 ? RichInk.note(frame, rotation: random.unit()) : RichInk.shape(.diamond, frame)
        })
        for i in 0..<4 {
            let arrow = RichInk.arrow(from: CGPoint(x: random.unit() * 500, y: 10), to: CGPoint(x: 300, y: 300),
                                      page.items[i].id, page.items[i + 4].id)
            page = page.applying(page.appending(arrow))
        }
        for round in 0..<60 {
            let chosen = PageSelection(strokes: page.strokes.map(\.id).filter { _ in random.unit() < 0.3 },
                                       items: page.items.map(\.id).filter { _ in random.unit() < 0.3 }, bounds: .null)
            let edit: PageEdit
            switch round % 6 {
            case 0:
                let turn = CGAffineTransform(rotationAngle: random.signed()).scaledBy(x: 1 + random.unit(), y: 1)
                edit = lasso.transform(chosen, by: turn.translatedBy(x: 5, y: 9), in: page)
            case 1:
                edit = lasso.recolor(chosen, to: InkColor(red: Float(random.unit()), green: 0, blue: 0), in: page)
            case 2: edit = lasso.duplicate(chosen, offset: CGVector(dx: 8, dy: 8), in: page).edit
            case 3: edit = lasso.reorder(chosen, toFront: true, in: page)
            case 4: edit = lasso.reorder(chosen, toFront: false, in: page)
            default: edit = lasso.delete(chosen, in: page)
            }
            page = RichInk.apply(edit, to: page)
        }
    }

    // MARK: Speed

    func testTenThousandStrokes() {
        var random = RichInk.Random(8)
        let strokes = (0..<10_000).map { _ -> Stroke in
            let x = random.unit() * 560, y = random.unit() * 800
            return RichInk.line(x, y, x + 12, y + 8)
        }
        let page = RichInk.page(strokes)
        let index = FlatStrokeIndex(strokes: strokes)
        let path = RichInk.ellipse(SIMD2(300, 420), 250, 380, count: 600).map { PlaneMath.cgPoint($0) }
        let clock = ContinuousClock()

        var selection = PageSelection(strokes: [], items: [], bounds: .null)
        let selecting = clock.measure {
            selection = lasso.select(in: page, index: index, path: path, settings: LassoSettings())
        }
        XCTAssertGreaterThan(selection.strokes.count, 4000)

        let hits = PageHitTester(page: page, index: index)
        let hitting = clock.measure { _ = hits.topmost(at: CGPoint(x: 300, y: 400), tolerance: 8) }

        let zigzag = (0...160).map { i -> SIMD2<Double> in
            SIMD2(300 - 30 * cos(Double(i) / 20 * Double.pi), 400 + Double(i) / 10)
        }
        let scribble = RichInk.stroke(zigzag, duration: 0.8)
        var targets: [StrokeID] = []
        let scribbling = clock.measure { targets = ScribbleDetector().targets(of: scribble, in: page, index: index) }
        XCTAssertFalse(targets.isEmpty)

        print("10,000 strokes: lasso \(selecting), tap \(hitting), scribble \(scribbling)")
        // Debug builds on shared CI machines are many times slower than the iPad.
        XCTAssertLessThan(selecting, .seconds(3))
        XCTAssertLessThan(hitting, .seconds(1))
        XCTAssertLessThan(scribbling, .seconds(1))
    }

    private func style(_ item: PageItem) throws -> TextStyle {
        guard case .text(let box) = item.content else { throw RichInk.WrongContent() }
        return box.style
    }

    private func shape(_ item: PageItem) throws -> ShapeItem {
        guard case .shape(let shape) = item.content else { throw RichInk.WrongContent() }
        return shape
    }
}
