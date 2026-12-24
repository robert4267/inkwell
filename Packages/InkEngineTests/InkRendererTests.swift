import CoreContracts
import CoreGraphics
import XCTest
@testable import InkEngine

/// One node per point. Force 0.5 gives the nominal width, and roll sets the tip angle.
private struct PlainShaper: StrokeShaping {
    func nodes(for points: [StrokePoint], style: InkStyle) -> [InkNode] {
        var result: [InkNode] = []
        var distance: Float = 0
        for (index, point) in points.enumerated() {
            if index > 0 {
                let previous = points[index - 1]
                let dx = point.x - previous.x
                let dy = point.y - previous.y
                distance += (dx * dx + dy * dy).squareRoot()
            }
            let halfWidth = style.width * point.force
            result.append(InkNode(x: point.x, y: point.y, halfWidth: halfWidth,
                                  halfThickness: halfWidth * (1 - 0.8 * style.tipFlatness),
                                  angle: point.rollAngle, opacity: 1, distance: distance,
                                  source: Float(index)))
        }
        return result
    }
}

private struct Pixel: Equatable {
    let red: Int
    let green: Int
    let blue: Int

    func distance(to other: Pixel) -> Int {
        max(abs(red - other.red), abs(green - other.green), abs(blue - other.blue))
    }

    static let white = Pixel(red: 255, green: 255, blue: 255)
    static let black = Pixel(red: 0, green: 0, blue: 0)
}

private extension InkSnapshot {
    func pixel(_ x: Int, _ y: Int) -> Pixel {
        let i = (y * width + x) * 4
        return Pixel(red: Int(pixels[i + 2]), green: Int(pixels[i + 1]), blue: Int(pixels[i]))
    }

    func difference(from other: InkSnapshot, tolerance: Int = 2) -> Double {
        guard width == other.width, height == other.height else { return 1 }
        var changed = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            for channel in 0..<4
            where abs(Int(pixels[i + channel]) - Int(other.pixels[i + channel])) > tolerance {
                changed += 1
                break
            }
        }
        return Double(changed) / Double(width * height)
    }

    /// First and last pixel in a row that are more than half ink, for black ink on white.
    func darkSpan(row: Int) -> (first: Int, last: Int)? {
        let dark = (0..<width).filter { pixel($0, row).green < 128 }
        guard let first = dark.first, let last = dark.last else { return nil }
        return (first, last)
    }

    func darkCount(column: Int) -> Int {
        (0..<height).filter { pixel(column, $0).green < 128 }.count
    }
}

private struct Rig {
    let mailbox = LiveInkMailbox()
    let counters = PerformanceCounters()
    let renderer: InkRenderer

    init() throws {
        renderer = try InkRenderer(shaper: PlainShaper(), mailbox: mailbox, counters: counters)
    }

    func shoot(_ page: PageDocument, zoom: CGFloat = 1, origin: CGPoint = .zero,
               size: CGSize = CGSize(width: 200, height: 200)) async throws -> InkSnapshot {
        await renderer.setPage(page, change: .reload)
        await renderer.setTransform(PageTransform(zoom: zoom, origin: origin))
        return try await renderer.snapshot(size: size, scale: 2, waitForTiles: true)
    }
}

private func points(_ coordinates: [(Float, Float)], force: [Float]? = nil, roll: Float = 0) -> [StrokePoint] {
    coordinates.enumerated().map { index, point in
        StrokePoint(x: point.0, y: point.1, force: force?[index] ?? 0.5, altitude: 1, azimuth: 0,
                    rollAngle: roll, timestamp: Double(index) / 240)
    }
}

private func stroke(_ coordinates: [(Float, Float)], width: Float = 10, color: InkColor = .black,
                    tool: InkTool = .ballPen, pattern: StrokePattern = .solid, force: [Float]? = nil) -> Stroke {
    Stroke(style: InkStyle(tool: tool, color: color, width: width, pattern: pattern),
           points: points(coordinates, force: force))
}

private func page(_ strokes: [Stroke], paper: PaperColor = .white,
                  size: CGSize = CGSize(width: 200, height: 200)) -> PageDocument {
    PageDocument(size: size, paper: Paper(color: paper), strokes: strokes)
}

private func spiral(count: Int, centre: Float, spacing: Float) -> [(Float, Float)] {
    (0..<count).map { index -> (Float, Float) in
        let angle = Float(index) * 0.1
        let radius = 5 + angle * spacing
        return (centre + radius * cos(angle), centre + radius * sin(angle))
    }
}

final class InkRendererTests: XCTestCase {
    func testSharedStructLayouts() {
        XCTAssertEqual(MemoryLayout<InkNodeGPU>.stride, 32)
        XCTAssertEqual(MemoryLayout<CoverageUniforms>.stride, 48)
        XCTAssertEqual(MemoryLayout<CompositeInstance>.stride, 64)
        XCTAssertEqual(MemoryLayout<QuadUniforms>.stride, 48)
    }

    func testSolidStrokeHasExactColour() async throws {
        let ink = InkColor(red: 1, green: 0.2, blue: 0.4)
        let shot = try await Rig().shoot(page([stroke([(50, 100), (150, 100)], color: ink)]))
        XCTAssertEqual(shot.width, 400)
        XCTAssertEqual(shot.pixels.count, 400 * 400 * 4)
        XCTAssertLessThanOrEqual(shot.pixel(200, 200).distance(to: Pixel(red: 255, green: 51, blue: 102)), 1)
        XCTAssertEqual(shot.pixel(200, 150), .white)
        XCTAssertEqual(shot.pixel(20, 200), .white)
    }

    func testCrossingItselfDoesNotDarken() async throws {
        let ink = InkColor(red: 0, green: 0, blue: 1, alpha: 0.5)
        let loop = stroke([(40, 40), (160, 160), (160, 40), (40, 160)], color: ink)
        let shot = try await Rig().shoot(page([loop]))
        let crossing = shot.pixel(200, 200)
        XCTAssertLessThanOrEqual(crossing.distance(to: shot.pixel(130, 130)), 2)
        XCTAssertLessThanOrEqual(crossing.distance(to: Pixel(red: 128, green: 128, blue: 255)), 2)
    }

    func testRoundCapExtendsByRadius() async throws {
        let shot = try await Rig().shoot(page([stroke([(50, 100), (150, 100)], width: 20)]))
        let span = try XCTUnwrap(shot.darkSpan(row: 200))
        XCTAssertEqual(Double(span.first), 80, accuracy: 1)
        XCTAssertEqual(Double(span.last), 319, accuracy: 1)
        XCTAssertEqual(shot.pixel(82, 182), .white, "the cap must be round")
    }

    func testDotIsDrawn() async throws {
        let shot = try await Rig().shoot(page([stroke([(100, 100)], width: 20)]))
        XCTAssertEqual(shot.pixel(200, 200), .black)
        XCTAssertEqual(Double(shot.darkCount(column: 200)), 40, accuracy: 1)
    }

    func testTaperedWidths() async throws {
        let shot = try await Rig().shoot(
            page([stroke([(50, 100), (150, 100)], width: 20, force: [0.25, 0.75])]))
        for (x, halfWidth) in [(60.0, 6.0), (100.0, 10.0), (140.0, 14.0)] {
            XCTAssertEqual(Double(shot.darkCount(column: Int(x * 2))), halfWidth * 4, accuracy: 2)
        }
    }

    func testFlatTipIsThinAcrossItsAngle() async throws {
        let style = InkStyle(tool: .fountainPen, color: .black, width: 20, tipFlatness: 1)
        let along = Stroke(style: style, points: points([(50, 100), (150, 100)]))
        let across = Stroke(style: style, points: points([(50, 100), (150, 100)], roll: .pi / 2))
        let rig = try Rig()
        let thin = try await rig.shoot(page([along]))
        let thick = try await rig.shoot(page([across]))
        XCTAssertEqual(Double(thin.darkCount(column: 200)), 8, accuracy: 1)
        XCTAssertEqual(Double(thick.darkCount(column: 200)), 40, accuracy: 1)
    }

    func testDottedStrokeHasGaps() async throws {
        let shot = try await Rig().shoot(
            page([stroke([(50, 100), (150, 100)], width: 10, pattern: .dotted)]))
        XCTAssertEqual(shot.pixel(100, 200), .black)
        XCTAssertEqual(shot.pixel(120, 200), .white)
        XCTAssertEqual(shot.pixel(140, 200), .black)
    }

    func testNoSeamAcrossTiles() async throws {
        let size = CGSize(width: 500, height: 200)
        let ink = InkColor(red: 0.1, green: 0.2, blue: 0.8, alpha: 0.6)
        // Tiles meet at x = 255 at 100% and every 127.5 points at 150%.
        for zoom in [1.0, 1.5] as [CGFloat] {
            let rig = try Rig()
            let here = stroke([(200, 60), (300, 80)], color: ink)
            let shifted = stroke([(100, 60), (200, 80)], color: ink)
            let view = CGSize(width: size.width * zoom, height: size.height * zoom)
            let first = try await rig.shoot(page([here], size: size), zoom: zoom, size: view)
            let second = try await rig.shoot(page([shifted], size: size), zoom: zoom, size: view)
            let shift = Int(100 * zoom * 2)
            var worst = 0
            for y in 0..<first.height {
                for x in 0..<(first.width - shift) {
                    worst = max(worst, first.pixel(x + shift, y).distance(to: second.pixel(x, y)))
                }
            }
            XCTAssertLessThanOrEqual(worst, 2, "zoom \(zoom)")
        }
    }

    func testHighlighterStaysUnderInk() async throws {
        let yellow = InkColor(red: 1, green: 0.85, blue: 0, alpha: 0.5)
        // The highlighter comes last in page order and must still end up below.
        let ink = stroke([(100, 40), (100, 160)])
        let highlight = stroke([(40, 100), (160, 100)], width: 30, color: yellow, tool: .highlighter)
        for paper in PaperColor.allCases {
            let shot = try await Rig().shoot(page([ink, highlight], paper: paper))
            // Black ink is drawn white on dark paper.
            XCTAssertEqual(shot.pixel(200, 200), paper == .dark ? .white : .black, "\(paper)")
            XCTAssertGreaterThan(shot.pixel(120, 200).distance(to: shot.pixel(120, 60)), 60, "\(paper)")
        }
    }

    func testLightInkStaysReadableOverHighlighterOnDarkPaper() async throws {
        let white = InkColor(red: 1, green: 1, blue: 1)
        let yellow = InkColor(red: 1, green: 0.85, blue: 0, alpha: 1)
        let shot = try await Rig().shoot(page([
            stroke([(40, 100), (160, 100)], width: 30, color: yellow, tool: .highlighter),
            stroke([(100, 40), (100, 160)], color: white),
        ], paper: .dark))
        XCTAssertEqual(shot.pixel(200, 200), .white)
        XCTAssertGreaterThan(shot.pixel(120, 200).distance(to: .white), 100)
    }

    func testAreaAroundPageFollowsPaper() async throws {
        let small = CGSize(width: 100, height: 100)
        let dark = try await Rig().shoot(page([], paper: .dark, size: small))
        XCTAssertLessThan(dark.pixel(390, 390).green, 30)
        XCTAssertNotEqual(dark.pixel(390, 390), dark.pixel(100, 100))
        let light = try await Rig().shoot(page([], size: small))
        XCTAssertGreaterThan(light.pixel(390, 390).green, 200)
    }

    func testLiveStrokeMatchesFinishedStroke() async throws {
        let wave = (0..<60).map { index -> (Float, Float) in
            (20 + Float(index) * 2.7, 100 + 50 * sin(Float(index) * 0.2))
        }
        for tool in [InkTool.ballPen, .pencil, .highlighter] {
            let finished = stroke(wave, color: InkColor(red: 0.8, green: 0.6, blue: 0.1, alpha: 0.5), tool: tool)
            let empty = page([])
            let rig = try Rig()
            let blank = try await rig.shoot(empty)
            rig.mailbox.post(LiveStroke(id: finished.id, style: finished.style,
                                        committed: Array(finished.points.prefix(50)),
                                        pendingEstimates: Array(finished.points[50..<56]),
                                        predicted: Array(finished.points.suffix(4)), generation: 1))
            let size = CGSize(width: 200, height: 200)
            let live = try await rig.renderer.snapshot(size: size, scale: 2, waitForTiles: true)

            let edit = empty.appending(finished)
            await rig.renderer.setPage(empty.applying(edit), change: .edited(edit))
            let unbaked = try await rig.renderer.snapshot(size: size, scale: 2, waitForTiles: false)
            let baked = try await rig.renderer.snapshot(size: size, scale: 2, waitForTiles: true)

            XCTAssertGreaterThan(live.difference(from: blank), 0.01)
            XCTAssertLessThanOrEqual(live.difference(from: unbaked), 0.005)
            XCTAssertLessThanOrEqual(live.difference(from: baked), 0.005)
            XCTAssertNil(rig.mailbox.latest())
        }
    }

    func testAppendingMatchesRenderingFromScratch() async throws {
        let ink = InkColor(red: 0.5, green: 0, blue: 0.5, alpha: 0.5)
        let before = page([stroke([(30, 30), (170, 170)], color: ink)])
        let added = stroke([(30, 170), (170, 30)], color: ink)
        let edit = before.appending(added)
        let rig = try Rig()
        _ = try await rig.shoot(before)
        await rig.renderer.setPage(before.applying(edit), change: .edited(edit))
        let appended = try await rig.renderer.snapshot(size: CGSize(width: 200, height: 200), scale: 2,
                                                       waitForTiles: true)
        let fresh = try await Rig().shoot(before.applying(edit))
        XCTAssertEqual(appended.difference(from: fresh), 0)
    }

    func testErasedStrokeLeavesNoTrace() async throws {
        let kept = stroke([(30, 100), (170, 100)])
        let gone = stroke([(100, 30), (100, 170)], color: InkColor(red: 1, green: 0, blue: 0, alpha: 0.5))
        let highlight = stroke([(30, 50), (170, 50)], width: 20,
                               color: InkColor(red: 0, green: 1, blue: 0, alpha: 0.4), tool: .highlighter)
        let full = page([kept, gone, highlight])
        let edit = PageEdit(removals: [.init(index: 1, stroke: gone), .init(index: 2, stroke: highlight)])
        let rig = try Rig()
        let before = try await rig.shoot(full)
        await rig.renderer.setPage(full.applying(edit), change: .edited(edit))
        let after = try await rig.renderer.snapshot(size: CGSize(width: 200, height: 200), scale: 2,
                                                    waitForTiles: true)
        let never = try await Rig().shoot(page([kept]))
        XCTAssertGreaterThan(before.difference(from: after), 0.005)
        XCTAssertEqual(after.difference(from: never, tolerance: 0), 0)
    }

    func testEdgesAreCrispAtEveryZoom() async throws {
        let line = stroke([(50.2, 10), (50.2, 90)])
        for zoom in [1, 4] as [CGFloat] {
            let shot = try await Rig().shoot(page([line]), zoom: zoom,
                                             size: CGSize(width: 100 * zoom, height: 60 * zoom))
            let row = shot.height / 2
            let partial = (0..<shot.width).filter { (13...242).contains(shot.pixel($0, row).green) }
            let middle = Int(50.2 * zoom * 2)
            XCTAssertLessThanOrEqual(partial.filter { $0 < middle }.count, 2, "zoom \(zoom)")
            XCTAssertLessThanOrEqual(partial.filter { $0 >= middle }.count, 2, "zoom \(zoom)")
            let span = try XCTUnwrap(shot.darkSpan(row: row))
            XCTAssertEqual(Double(span.last - span.first + 1), Double(20 * zoom), accuracy: 1)
        }
    }

    func testMemoryStaysUnderLimit() async throws {
        let extent: Float = 1500
        var strokes: [Stroke] = []
        for step in stride(from: Float(20), to: extent, by: 60) {
            strokes.append(stroke([(10, step), (extent - 10, step)], width: 3))
            strokes.append(stroke([(step, 10), (step, extent - 10)], width: 20,
                                  color: InkColor(red: 1, green: 1, blue: 0, alpha: 0.4), tool: .highlighter))
        }
        let big = page(strokes, size: CGSize(width: CGFloat(extent), height: CGFloat(extent)))
        let rig = try Rig()
        let screen = CGSize(width: 1180, height: 820)
        // 110% would need four times the screen's pixels in each layer.
        for (zoom, x) in [(4, -400), (1.1, 0), (4, -2000)] as [(CGFloat, CGFloat)] {
            let shot = try await rig.shoot(big, zoom: zoom, origin: CGPoint(x: x, y: x), size: screen)
            XCTAssertEqual(shot.width, 2360)
            let bytes = rig.counters.read().textureBytes
            XCTAssertGreaterThan(bytes, 0)
            XCTAssertLessThanOrEqual(bytes, 64 << 20)
        }
    }

    func testVeryLongStroke() async throws {
        let size = CGSize(width: 600, height: 600)
        let long = stroke(spiral(count: 12_000, centre: 300, spacing: 0.22), width: 1)
        let rig = try Rig()
        await rig.renderer.setPage(page([long], size: size), change: .reload)
        let direct = try await rig.renderer.snapshot(size: size, scale: 2, waitForTiles: false)
        let baked = try await rig.renderer.snapshot(size: size, scale: 2, waitForTiles: true)
        XCTAssertGreaterThan(baked.darkCount(column: 600), 50)
        XCTAssertLessThanOrEqual(direct.difference(from: baked), 0.005)
    }
}
