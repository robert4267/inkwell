import CoreContracts
import CoreGraphics
import ImageIO
@testable import InkEngine
import UniformTypeIdentifiers
import XCTest

/// Draws every pen with the real brush model and saves the page for people to look at.
final class SamplePageTests: XCTestCase {
    func testDrawsSamplePages() async throws {
        for (paper, ink) in [(PaperColor.white, InkColor.black),
                             (.dark, InkColor(red: 1, green: 1, blue: 1))] {
            let page = Self.page(paper: paper, ink: ink)
            for zoom in [CGFloat(1), 4] {
                let renderer = try InkRenderer(shaper: StrokeShaper(), mailbox: LiveInkMailbox(),
                                               counters: PerformanceCounters())
                await renderer.setPage(page, change: .reload)
                await renderer.setTransform(PageTransform(zoom: zoom, origin: .zero))
                let shot = try await renderer.snapshot(size: page.size, scale: 2, waitForTiles: true)
                XCTAssertGreaterThan(Set(shot.pixels).count, 20)
                try save(shot, name: "sample-\(paper)-\(Int(zoom * 100))")
            }
        }
    }

    private static func page(paper: PaperColor, ink: InkColor) -> PageDocument {
        let blue = InkColor(red: 0.10, green: 0.33, blue: 0.85)
        let yellow = InkColor(red: 1.0, green: 0.86, blue: 0.20)
        let styles = [
            InkStyle(tool: .fountainPen, color: ink, width: 1.6),
            InkStyle(tool: .ballPen, color: blue, width: 1.2),
            InkStyle(tool: .brushPen, color: ink, width: 4),
            InkStyle(tool: .pencil, color: ink, width: 1.6),
            InkStyle(tool: .fountainPen, color: ink, width: 3, tipFlatness: 0.8),
            InkStyle(tool: .ballPen, color: blue, width: 1.6, pattern: .dashed),
        ]
        var strokes = styles.enumerated().map { row, style in
            Stroke(style: style, points: loops(y: 40 + Float(row) * 52))
        }
        strokes.append(Stroke(style: InkStyle(tool: .highlighter, color: yellow, width: 16),
                              points: line(from: SIMD2(20, 40), to: SIMD2(230, 40))))
        strokes.append(Stroke(style: InkStyle(tool: .pencil, color: ink, width: 6),
                              points: line(from: SIMD2(20, 350), to: SIMD2(380, 350))))
        return PageDocument(size: CGSize(width: 400, height: 380), paper: Paper(color: paper), strokes: strokes)
    }

    /// Joined-up loops, pressed harder on the way down, like cursive e and l.
    private static func loops(y: Float) -> [StrokePoint] {
        (0..<480).map { i in
            let t = Float(i) / 240
            let phase = t * 2 * .pi * 4
            let height: Float = Int(t * 4) % 3 == 1 ? 17 : 10
            return StrokePoint(x: 24 + t * 170 - 9 * sin(phase), y: y - height * cos(phase),
                               force: 0.25 + 0.17 * sin(phase), altitude: 1, azimuth: 0.8,
                               rollAngle: 0, timestamp: Double(t))
        }
    }

    private static func line(from a: SIMD2<Float>, to b: SIMD2<Float>) -> [StrokePoint] {
        (0...120).map { i in
            let t = Float(i) / 120
            let p = a + (b - a) * t
            return StrokePoint(x: p.x, y: p.y, force: 0.1 + 0.5 * t, altitude: 1, azimuth: 0.8,
                               rollAngle: 0, timestamp: Double(t))
        }
    }

    private func save(_ shot: InkSnapshot, name: String) throws {
        let provider = try XCTUnwrap(CGDataProvider(data: Data(shot.pixels) as CFData))
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue)
        let image = try XCTUnwrap(CGImage(
            width: shot.width, height: shot.height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: shot.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)
                ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: false,
            intent: .defaultIntent))
        // CI sets this. Elsewhere the page is only drawn, not saved.
        guard let folder = ProcessInfo.processInfo.environment["INKWELL_PREVIEWS"] else { return }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
        let file = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(file))
    }
}
