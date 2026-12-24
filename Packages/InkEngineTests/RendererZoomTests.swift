import CoreContracts
import CoreGraphics
import XCTest
@testable import InkEngine

final class RendererZoomTests: XCTestCase {
    /// Pixels in a row that are neither clearly ink nor clearly paper.
    private func softPixels(_ shot: InkSnapshot, row: Int, columns: Range<Int>) -> Int {
        columns.filter { (13...242).contains(shot.rendererPixel($0, row).green) }.count
    }

    func testEdgesAreSharpAtInBetweenZooms() async throws {
        let line = RendererRig.stroke([(200.2, 5), (200.2, 95)])
        for zoom in [1.5, 3, 6, 8, 16] as [CGFloat] {
            // Looks at the line itself, wherever the zoom puts it.
            let origin = CGPoint(x: (100 - 200.2 * zoom).rounded(), y: (50 - 50 * zoom).rounded())
            let shot = try await RendererRig().shoot(
                RendererRig.page([line], size: CGSize(width: 400, height: 100)),
                zoom: zoom, origin: origin, size: CGSize(width: 200, height: 100))
            let row = 100
            XCTAssertLessThanOrEqual(softPixels(shot, row: row, columns: 0..<shot.width), 4, "zoom \(zoom)")
            XCTAssertEqual(Double(shot.rendererDarkCount(row: row)), Double(min(20 * zoom, 400)),
                           accuracy: 1.5, "zoom \(zoom)")
        }
    }

    /// The next tier up does not fit in memory here, and the last one would be soft.
    func testFullScreenIsSharpJustAbove100Percent() async throws {
        let size = CGSize(width: 1180, height: 820)
        var strokes: [Stroke] = []
        for x in stride(from: Float(20), to: 1060, by: 40) {
            strokes.append(RendererRig.stroke([(x, 5), (x, 740)], width: 4))
        }
        let rig = try RendererRig()
        let shot = try await rig.shoot(
            RendererRig.page(strokes, ruled: true, size: CGSize(width: 1073, height: 746)), zoom: 1.1, size: size)
        // Row 300 is y = 136.4, between two template lines.
        XCTAssertLessThanOrEqual(softPixels(shot, row: 300, columns: 0..<shot.width), strokes.count * 3)
        XCTAssertGreaterThan(shot.rendererDarkCount(row: 300), strokes.count * 7)
        XCTAssertLessThanOrEqual(rig.counters.read().textureBytes, 64 << 20)
    }

    func testSmallRendererStaysUnderItsLimit() async throws {
        let limit = 20 << 20
        let rig = try RendererRig(memoryLimit: limit)
        var strokes: [Stroke] = []
        for step in stride(from: Float(10), to: 600, by: 15) {
            strokes.append(RendererRig.stroke([(step, 5), (step, 795)], width: 2))
            strokes.append(RendererRig.stroke([(5, step), (595, step)], width: 6,
                                              color: InkColor(red: 1, green: 1, blue: 0), tool: .highlighter))
        }
        let page = RendererRig.page(strokes, ruled: true, size: CGSize(width: 600, height: 800))
        let window = CGSize(width: 820, height: 350)
        for origin in [CGPoint.zero, CGPoint(x: -333, y: -451), CGPoint(x: -900, y: -1200)] {
            let shot = try await rig.shoot(page, zoom: 3, origin: origin, size: window)
            XCTAssertEqual(shot.width, 1640)
            XCTAssertEqual(shot.height, 700)
            XCTAssertGreaterThan(shot.rendererDarkCount(row: 350), 100)
            XCTAssertGreaterThan(rig.counters.read().textureBytes, 0)
            XCTAssertLessThanOrEqual(rig.counters.read().textureBytes, limit)
        }
    }

    func testMemoryLimitCanShrinkAndGrow() async throws {
        let size = CGSize(width: 1180, height: 820)
        let rig = try RendererRig()
        let page = RendererRig.page([RendererRig.stroke([(10, 10), (1170, 810)])], ruled: true, size: size)
        let before = try await rig.shoot(page, size: size)
        await rig.renderer.setMemoryLimit(20 << 20)
        XCTAssertLessThanOrEqual(rig.counters.read().textureBytes, 20 << 20)
        _ = try await rig.snap(size: size)
        XCTAssertLessThanOrEqual(rig.counters.read().textureBytes, 20 << 20)
        await rig.renderer.setMemoryLimit(64 << 20)
        let after = try await rig.snap(size: size)
        XCTAssertEqual(after.rendererWorst(against: before), 0)
    }

    func testPinchShowsExistingTilesAndPaintsNothing() async throws {
        let rig = try RendererRig()
        _ = try await rig.shoot(RendererRig.page([RendererRig.stroke([(100, 10), (100, 190)])], ruled: true))
        rig.backdrop.forgetCalls()
        for zoom in [1.1, 1.2, 1.3] as [CGFloat] {
            await rig.renderer.setTransform(PageTransform(zoom: zoom, origin: .zero))
            let shot = try await rig.snap(wait: false)
            // The middle of the template line at y = 60.
            let row = Int(60.5 * zoom * 2)
            XCTAssertGreaterThan(shot.rendererPixel(50, row).blue - shot.rendererPixel(50, row).red, 100)
            XCTAssertLessThan(shot.rendererPixel(Int(100 * zoom * 2), row + 20).green, 10)
        }
        XCTAssertTrue(rig.backdrop.calls.isEmpty)
    }

    func testZoomingFarOutStillShowsTheTemplate() async throws {
        let size = CGSize(width: 600, height: 800)
        let rig = try RendererRig()
        let item = RendererRig.item(CGRect(x: 400, y: 600, width: 150, height: 150))
        _ = try await rig.shoot(RendererRig.page(items: [item], ruled: true, size: size), zoom: 8, size: size)
        await rig.renderer.setTransform(PageTransform(zoom: 1, origin: .zero))
        let shot = try await rig.snap(size: size, wait: false)
        XCTAssertLessThan(shot.rendererPixel(950, 1350).distance(to: .cyan), 10, "the overview fills in")
    }
}
