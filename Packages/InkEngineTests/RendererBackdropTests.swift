import CoreContracts
import CoreGraphics
import Synchronization
import XCTest
@testable import InkEngine

/// Draws lines every 20 points for any template, and shapes as filled rectangles.
final class RendererFakeBackdrop: BackdropDrawing {
    struct Call: Sendable {
        let rect: CGRect
        let scale: CGFloat
    }

    private let log = Mutex<[Call]>([])

    var calls: [Call] { log.withLock { $0 } }
    func forgetCalls() { log.withLock { $0 = [] } }

    func draw(_ page: PageDocument, hiding: Set<ItemID>, in rect: CGRect, scale: CGFloat, context: CGContext) {
        log.withLock { $0.append(Call(rect: rect, scale: scale)) }
        if page.paper.template.kind != .blank {
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
            for y in stride(from: CGFloat(20), to: page.size.height, by: 20) {
                context.fill(CGRect(x: 0, y: y, width: page.size.width, height: 1))
            }
        }
        for item in page.items where !hiding.contains(item.id) {
            guard case .shape(let shape) = item.content else { continue }
            context.setFillColor(CGColor(srgbRed: CGFloat(shape.color.red), green: CGFloat(shape.color.green),
                                         blue: CGFloat(shape.color.blue), alpha: 1))
            context.fill(item.frame)
        }
    }

    func hasContent(_ page: PageDocument, hiding: Set<ItemID>) -> Bool {
        page.paper.template.kind != .blank || page.items.contains { !hiding.contains($0.id) }
    }

    func extent(of item: PageItem) -> CGRect { item.bounds }
    func lineGrid(for page: PageDocument) -> LineGrid? { nil }
}

/// One round node per point, half the stroke's width. Counts how often it is asked.
final class RendererPlainShaper: StrokeShaping {
    private let count = Mutex(0)

    var calls: Int { count.withLock { $0 } }

    func nodes(for points: [StrokePoint], style: InkStyle) -> [InkNode] {
        count.withLock { $0 += 1 }
        return points.enumerated().map { index, point in
            InkNode(x: point.x, y: point.y, halfWidth: style.width / 2, halfThickness: style.width / 2,
                    angle: 0, opacity: 1, distance: 0, source: Float(index))
        }
    }
}

struct RendererPixel: Equatable {
    let red: Int
    let green: Int
    let blue: Int

    func distance(to other: RendererPixel) -> Int {
        max(abs(red - other.red), abs(green - other.green), abs(blue - other.blue))
    }

    static let white = RendererPixel(red: 255, green: 255, blue: 255)
    static let black = RendererPixel(red: 0, green: 0, blue: 0)
    static let line = RendererPixel(red: 0, green: 0, blue: 255)
    static let cyan = RendererPixel(red: 0, green: 255, blue: 255)
}

extension InkSnapshot {
    func rendererPixel(_ x: Int, _ y: Int) -> RendererPixel {
        let i = (y * width + x) * 4
        return RendererPixel(red: Int(pixels[i + 2]), green: Int(pixels[i + 1]), blue: Int(pixels[i]))
    }

    /// Largest difference of any channel anywhere.
    func rendererWorst(against other: InkSnapshot) -> Int {
        guard width == other.width, height == other.height else { return 255 }
        return zip(pixels, other.pixels).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }
    }

    func rendererDarkCount(column: Int) -> Int {
        (0..<height).filter { rendererPixel(column, $0).green < 128 }.count
    }

    func rendererDarkCount(row: Int) -> Int {
        (0..<width).filter { rendererPixel($0, row).green < 128 }.count
    }
}

struct RendererRig {
    let mailbox = LiveInkMailbox()
    let counters = PerformanceCounters()
    let backdrop = RendererFakeBackdrop()
    let shaper = RendererPlainShaper()
    let renderer: InkRenderer

    init(memoryLimit: Int = 64 << 20) throws {
        renderer = try InkRenderer(shaper: shaper, mailbox: mailbox, counters: counters,
                                   backdrop: backdrop, memoryLimit: memoryLimit)
    }

    func shoot(_ page: PageDocument, zoom: CGFloat = 1, origin: CGPoint = .zero,
               size: CGSize = CGSize(width: 200, height: 200)) async throws -> InkSnapshot {
        await renderer.setPage(page, change: .reload)
        await renderer.setTransform(PageTransform(zoom: zoom, origin: origin))
        return try await snap(size: size)
    }

    func snap(size: CGSize = CGSize(width: 200, height: 200), wait: Bool = true) async throws -> InkSnapshot {
        try await renderer.snapshot(size: size, scale: 2, waitForTiles: wait)
    }

    static func stroke(_ coordinates: [(Float, Float)], width: Float = 10, color: InkColor = .black,
                       tool: InkTool = .ballPen, id: StrokeID = StrokeID()) -> Stroke {
        Stroke(id: id, style: InkStyle(tool: tool, color: color, width: width),
               points: coordinates.enumerated().map { index, point in
                   StrokePoint(x: point.0, y: point.1, force: 0.5, altitude: 1, azimuth: 0,
                               rollAngle: 0, timestamp: Double(index) / 240)
               })
    }

    static func item(_ frame: CGRect, color: InkColor = InkColor(red: 0, green: 1, blue: 1),
                     id: ItemID = ItemID()) -> PageItem {
        PageItem(id: id, frame: frame, content: .shape(ShapeItem(kind: .rectangle, color: color)))
    }

    static func page(_ strokes: [Stroke] = [], items: [PageItem] = [], paper: PaperColor = .white,
                     ruled: Bool = false, size: CGSize = CGSize(width: 200, height: 200)) -> PageDocument {
        PageDocument(size: size,
                     paper: Paper(color: paper, template: PaperTemplate(kind: ruled ? .ruledWide : .blank)),
                     items: items, strokes: strokes)
    }
}

final class RendererBackdropTests: XCTestCase {
    private let yellow = InkColor(red: 1, green: 1, blue: 0)

    func testBackdropLiesUnderHighlighterAndInk() async throws {
        let ink = RendererRig.stroke([(100, 40), (100, 160)])
        let highlight = RendererRig.stroke([(40, 100), (160, 100)], width: 30, color: yellow, tool: .highlighter)
        let item = RendererRig.item(CGRect(x: 30, y: 30, width: 140, height: 140))

        let light = try await RendererRig().shoot(RendererRig.page([ink, highlight], items: [item]))
        XCTAssertEqual(light.rendererPixel(20, 20), .white)
        XCTAssertLessThanOrEqual(light.rendererPixel(100, 100).distance(to: .cyan), 1)
        XCTAssertLessThanOrEqual(light.rendererPixel(120, 200)
            .distance(to: RendererPixel(red: 0, green: 255, blue: 0)), 2, "multiplied on light paper")
        XCTAssertEqual(light.rendererPixel(200, 200), .black)

        let dark = try await RendererRig().shoot(RendererRig.page([ink, highlight], items: [item], paper: .dark))
        XCTAssertLessThanOrEqual(dark.rendererPixel(100, 100).distance(to: .cyan), 1)
        XCTAssertLessThanOrEqual(dark.rendererPixel(120, 200)
            .distance(to: RendererPixel(red: 107, green: 255, blue: 169)), 3, "blended over on dark paper")
        XCTAssertEqual(dark.rendererPixel(200, 200), .white)
    }

    func testTemplateIsInTheRightPlace() async throws {
        let size = CGSize(width: 600, height: 600)
        let shot = try await RendererRig().shoot(RendererRig.page(ruled: true, size: size), size: size)
        // The line at y = 20 covers pixel rows 40 and 41. Tiles meet at row 510.
        for y in [40, 41, 520, 521, 1000, 1001] {
            XCTAssertEqual(shot.rendererPixel(700, y), .line, "row \(y)")
        }
        for y in [39, 42, 509, 510, 511, 519, 522] {
            XCTAssertEqual(shot.rendererPixel(700, y), .white, "row \(y)")
        }
    }

    func testPlainPaperMatchesPaintedPaper() async throws {
        for color in PaperColor.allCases {
            let item = RendererRig.item(CGRect(x: 10, y: 10, width: 20, height: 20))
            let rig = try RendererRig()
            let painted = try await rig.shoot(RendererRig.page(items: [item], paper: color))
            let plain = try await rig.shoot(RendererRig.page(paper: color))
            XCTAssertEqual(painted.rendererPixel(200, 200), plain.rendererPixel(200, 200), "\(color)")
        }
    }

    func testLiveHighlighterMatchesTiles() async throws {
        let wave = (0..<60).map { index -> (Float, Float) in
            (20 + Float(index) * 2.7, 100 + 50 * sin(Float(index) * 0.2))
        }
        let color = InkColor(red: 0.9, green: 0.7, blue: 0.1, alpha: 0.6)
        for paper in PaperColor.allCases {
            let item = RendererRig.item(CGRect(x: 50, y: 50, width: 60, height: 100),
                                        color: InkColor(red: 0.8, green: 0.5, blue: 0.7))
            let before = RendererRig.page(items: [item], paper: paper, ruled: true)
            let finished = RendererRig.stroke(wave, width: 16, color: color, tool: .highlighter)
            let rig = try RendererRig()
            let blank = try await rig.shoot(before)
            rig.mailbox.post(LiveStroke(id: finished.id, style: finished.style, committed: finished.points,
                                        pendingEstimates: [], predicted: [], generation: 1))
            let live = try await rig.snap()
            let edit = before.appending(finished)
            await rig.renderer.setPage(before.applying(edit), change: .edited(edit))
            let untiled = try await rig.snap(wait: false)
            let tiled = try await rig.snap()
            XCTAssertGreaterThan(live.rendererWorst(against: blank), 20)
            XCTAssertLessThanOrEqual(live.rendererWorst(against: untiled), 2, "\(paper)")
            XCTAssertLessThanOrEqual(live.rendererWorst(against: tiled), 2, "\(paper)")
        }
    }

    func testItemEditRedrawsOnlyWhatChanged() async throws {
        let size = CGSize(width: 1000, height: 1000)
        let item = RendererRig.item(CGRect(x: 20, y: 20, width: 50, height: 50))
        let before = RendererRig.page(items: [item], ruled: true, size: size)
        let rig = try RendererRig()
        _ = try await rig.shoot(before, size: size)
        XCTAssertGreaterThan(rig.backdrop.calls.count, 9)
        rig.backdrop.forgetCalls()

        // Both places lie in the first tile, which covers 255 points.
        let edit = before.replacing([item.with(frame: CGRect(x: 120, y: 20, width: 50, height: 50))])
        let after = before.applying(edit)
        await rig.renderer.setPage(after, change: .edited(edit))
        let moved = try await rig.snap(size: size)
        let sharp = rig.backdrop.calls.filter { $0.scale == 2 }
        XCTAssertEqual(sharp.count, 1)
        XCTAssertLessThan(sharp.first?.rect.minX ?? 1000, 1)
        XCTAssertEqual(moved.rendererPixel(60, 60), .white)
        XCTAssertLessThanOrEqual(moved.rendererPixel(260, 60).distance(to: .cyan), 1)
        let fresh = try await RendererRig().shoot(after, size: size)
        XCTAssertEqual(moved.rendererWorst(against: fresh), 0)

        rig.backdrop.forgetCalls()
        let inkEdit = after.appending(RendererRig.stroke([(300, 300), (400, 400)]))
        await rig.renderer.setPage(after.applying(inkEdit), change: .edited(inkEdit))
        _ = try await rig.snap(size: size)
        XCTAssertTrue(rig.backdrop.calls.isEmpty, "ink must not repaint the backdrop")
    }

    func testRemovedItemLeavesNoTrace() async throws {
        let item = RendererRig.item(CGRect(x: 40, y: 40, width: 80, height: 80))
        let highlight = RendererRig.stroke([(30, 80), (170, 80)], width: 20, color: yellow, tool: .highlighter)
        let full = RendererRig.page([highlight], items: [item])
        let edit = PageEdit(itemRemovals: [.init(index: 0, item: item)])
        let rig = try RendererRig()
        _ = try await rig.shoot(full)
        await rig.renderer.setPage(full.applying(edit), change: .edited(edit))
        let after = try await rig.snap()
        let never = try await RendererRig().shoot(RendererRig.page([highlight]))
        XCTAssertEqual(after.rendererWorst(against: never), 0)
    }

    func testOutdatedTileDoesNotComeBack() async throws {
        let size = CGSize(width: 1200, height: 200)
        let item = RendererRig.item(CGRect(x: 40, y: 40, width: 80, height: 80))
        let full = RendererRig.page(items: [item], ruled: true, size: size)
        let rig = try RendererRig()
        let before = try await rig.shoot(full)
        XCTAssertLessThanOrEqual(before.rendererPixel(120, 130).distance(to: .cyan), 1)
        await rig.renderer.setTransform(PageTransform(zoom: 1, origin: CGPoint(x: -800, y: 0)))
        _ = try await rig.snap()
        let edit = PageEdit(itemRemovals: [.init(index: 0, item: item)])
        await rig.renderer.setPage(full.applying(edit), change: .edited(edit))
        await rig.renderer.setTransform(PageTransform(zoom: 1, origin: .zero))
        let back = try await rig.snap(wait: false)
        XCTAssertGreaterThan(back.rendererPixel(120, 130).red, 128)
    }

    func testHiddenItems() async throws {
        let item = RendererRig.item(CGRect(x: 40, y: 40, width: 80, height: 80))
        let other = RendererRig.item(CGRect(x: 80, y: 80, width: 80, height: 80),
                                     color: InkColor(red: 1, green: 0, blue: 0))
        let rig = try RendererRig()
        let both = try await rig.shoot(RendererRig.page(items: [item, other]))
        await rig.renderer.setHidden([other.id])
        let hidden = try await rig.snap()
        let without = try await RendererRig().shoot(RendererRig.page(items: [item]))
        XCTAssertEqual(hidden.rendererWorst(against: without), 0)
        await rig.renderer.setHidden([])
        let again = try await rig.snap()
        XCTAssertEqual(again.rendererWorst(against: both), 0)
    }

    func testReorderedItems() async throws {
        let first = RendererRig.item(CGRect(x: 40, y: 40, width: 80, height: 80))
        let second = RendererRig.item(CGRect(x: 80, y: 80, width: 80, height: 80),
                                      color: InkColor(red: 1, green: 0, blue: 0))
        let before = RendererRig.page(items: [first, second])
        let edit = PageEdit(itemRemovals: [.init(index: 0, item: first)],
                            itemInsertions: [.init(index: 1, item: first)])
        let rig = try RendererRig()
        let old = try await rig.shoot(before)
        XCTAssertEqual(old.rendererPixel(200, 200).red, 255)
        await rig.renderer.setPage(before.applying(edit), change: .edited(edit))
        let new = try await rig.snap()
        XCTAssertLessThanOrEqual(new.rendererPixel(200, 200).distance(to: .cyan), 1)
    }

    func testPaperChangeRedrawsEverything() async throws {
        let strokes = [RendererRig.stroke([(30, 90), (170, 90)]),
                       RendererRig.stroke([(30, 50), (170, 50)], width: 20, color: yellow, tool: .highlighter)]
        let start = RendererRig.page(strokes)
        let rig = try RendererRig()
        _ = try await rig.shoot(start)
        var page = start
        for color in [PaperColor.cream, .dark, .white] {
            let edit = page.changingPaper(to: Paper(color: color, template: PaperTemplate(kind: .ruledWide)))
            page = page.applying(edit)
            await rig.renderer.setPage(page, change: .edited(edit))
            let changed = try await rig.snap()
            let fresh = try await RendererRig().shoot(page)
            XCTAssertEqual(changed.rendererWorst(against: fresh), 0, "\(color)")
        }
    }

    func testThumbnail() async throws {
        let size = CGSize(width: 400, height: 200)
        let page = RendererRig.page(
            [RendererRig.stroke([(300, 20), (300, 180)], width: 40),
             RendererRig.stroke([(20, 100), (380, 100)], width: 40, color: yellow, tool: .highlighter)],
            items: [RendererRig.item(CGRect(x: 40, y: 40, width: 100, height: 120))], size: size)
        let rig = try RendererRig()
        let before = try await rig.shoot(page)
        let bytes = rig.counters.read().textureBytes
        let small = try await rig.renderer.thumbnail(of: page, maxPixelSize: 100)
        XCTAssertEqual(small.width, 100)
        XCTAssertEqual(small.height, 50)
        XCTAssertEqual(small.rendererPixel(2, 2), .white)
        XCTAssertLessThanOrEqual(small.rendererPixel(20, 14).distance(to: .cyan), 1)
        XCTAssertLessThanOrEqual(small.rendererPixel(20, 25)
            .distance(to: RendererPixel(red: 0, green: 255, blue: 0)), 2)
        XCTAssertEqual(small.rendererPixel(75, 25), .black)
        let image = try XCTUnwrap(small.makeImage())
        XCTAssertEqual(image.width, 100)
        XCTAssertEqual(image.height, 50)

        rig.backdrop.forgetCalls()
        let after = try await rig.snap()
        XCTAssertEqual(after.rendererWorst(against: before), 0)
        XCTAssertTrue(rig.backdrop.calls.isEmpty)
        XCTAssertEqual(rig.counters.read().textureBytes, bytes)
    }
}
