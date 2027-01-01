import CoreContracts
import CoreGraphics
import DocumentStore
import InkEngine
import PDFKit
@testable import UI
import UIKit
import XCTest

/// Pages as PDF and as pictures for other apps.
final class ExportTests: XCTestCase {
    private var folders: [URL] = []

    override func tearDown() {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders = []
        super.tearDown()
    }

    /// A page of a file as pixels: red, green, blue, unused. Top row first.
    private struct Raster {
        let width: Int
        let height: Int
        let scale: CGFloat
        let pixels: [UInt8]

        init(_ page: CGPDFPage, scale: CGFloat = 4) throws {
            let box = page.getBoxRect(.mediaBox)
            width = Int((box.width * scale).rounded())
            height = Int((box.height * scale).rounded())
            self.scale = scale
            let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                                  bytesPerRow: width * 4, space: space,
                                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.scaleBy(x: scale, y: scale)
            context.drawPDFPage(page)
            let data = try XCTUnwrap(context.data)
            pixels = Array(UnsafeRawBufferPointer(start: data, count: width * height * 4))
        }

        func color(_ x: CGFloat, _ y: CGFloat) -> SIMD3<Int> {
            let i = (Int(y * scale) * width + Int(x * scale)) * 4
            return SIMD3(Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2]))
        }

        /// Around everything nearly black, in page points.
        var inkBounds: CGRect {
            var minX = width, minY = height, maxX = -1, maxY = -1
            for y in 0..<height {
                for x in 0..<width where pixels[(y * width + x) * 4] < 80 {
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                    minY = min(minY, y)
                    maxY = max(maxY, y)
                }
            }
            guard maxX >= minX else { return .null }
            return CGRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale,
                          width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
        }
    }

    private func stroke(_ places: [CGPoint], _ tool: InkTool = .ballPen, width: Float = 4,
                        pattern: StrokePattern = .solid, color: InkColor = .black) -> Stroke {
        let points = places.enumerated().map { i, place in
            StrokePoint(x: Float(place.x), y: Float(place.y), force: 0.4, altitude: 1, azimuth: 0.6, rollAngle: 0,
                        timestamp: Double(i) / 120)
        }
        return Stroke(style: InkStyle(tool: tool, color: color, width: width, pattern: pattern), points: points)
    }

    private func line(from start: CGPoint, to end: CGPoint) -> [CGPoint] {
        (0...20).map { i in
            let t = CGFloat(i) / 20
            return CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
        }
    }

    private func spiral(around middle: CGPoint, from inner: CGFloat, to outer: CGFloat) -> [CGPoint] {
        (0...120).map { i in
            let t = CGFloat(i) / 120, turn = t * 6 * CGFloat.pi, radius = inner + (outer - inner) * t
            return CGPoint(x: middle.x + cos(turn) * radius, y: middle.y + sin(turn) * radius)
        }
    }

    private func export(_ session: MemorySession, _ ids: [PageID], as format: ShareExport.Format = .pdf,
                        title: String = "Notes") async throws -> ShareExport.Result {
        let pages = ids.enumerated().map { ShareExport.Page(id: $0.element, number: $0.offset + 1) }
        let result = try await ShareExport(title: title, pages: pages, format: format, session: session).run { _ in }
        folders.append(result.folder)
        return result
    }

    private func pdf(_ pages: [PageDocument]) async throws -> CGPDFDocument {
        let result = try await export(MemorySession(pages: pages), pages.map(\.id))
        let file = try XCTUnwrap(result.files.first)
        return try XCTUnwrap(CGPDFDocument(file as CFURL))
    }

    private func raster(_ page: PageDocument) async throws -> Raster {
        let document = try await pdf([page])
        return try Raster(XCTUnwrap(document.page(at: 1)))
    }

    private let small = CGSize(width: 200, height: 260)

    /// From (40, 50) to (120, 50).
    private var plainLine: Stroke { stroke(line(from: CGPoint(x: 40, y: 50), to: CGPoint(x: 120, y: 50))) }

    // MARK: PDF

    func testEveryPageKeepsItsSize() async throws {
        let pages = [PageDocument(size: CGSize(width: 595.28, height: 841.89)),
                     PageDocument(size: CGSize(width: 842, height: 595)), PageDocument(size: small)]
        let document = try await pdf(pages)
        XCTAssertEqual(document.numberOfPages, 3)
        for (i, page) in pages.enumerated() {
            let box = try XCTUnwrap(document.page(at: i + 1)).getBoxRect(.mediaBox)
            XCTAssertEqual(box.width, page.size.width, accuracy: 0.01)
            XCTAssertEqual(box.height, page.size.height, accuracy: 0.01)
        }
    }

    func testInkIsWhereItWasWritten() async throws {
        let ink = try await raster(PageDocument(size: small, strokes: [plainLine])).inkBounds
        XCTAssertEqual(ink.minX, 38.5, accuracy: 2)
        XCTAssertEqual(ink.maxX, 121.5, accuracy: 2)
        XCTAssertEqual(ink.midY, 50, accuracy: 0.5)
        XCTAssertGreaterThan(ink.height, 1)
        XCTAssertLessThan(ink.height, 7)
    }

    func testTurnedPage() async throws {
        let paper = Paper(template: PaperTemplate(kind: .ruledWide))
        let turned = PageTurner.turned(PageDocument(size: small, paper: paper, strokes: [plainLine]))
        let picture = try await raster(turned)
        XCTAssertEqual(picture.width, 260 * 4)
        XCTAssertEqual(picture.height, 200 * 4)
        // What was at the top is on the right now.
        XCTAssertEqual(picture.inkBounds.midX, 210, accuracy: 0.5)
        XCTAssertEqual(picture.inkBounds.minY, 38.5, accuracy: 2)
        XCTAssertEqual(picture.inkBounds.maxY, 121.5, accuracy: 2)
    }

    func testTextStaysText() async throws {
        let item = PageItem(frame: CGRect(x: 20, y: 20, width: 160, height: 60),
                            content: .text(TextBox(text: "Findable words", style: TextStyle(size: 14))))
        let page = PageDocument(size: small, items: [item])
        let result = try await export(MemorySession(pages: [page]), [page.id])
        let file = try XCTUnwrap(result.files.first)
        let text = try XCTUnwrap(PDFDocument(url: file)?.page(at: 0)?.string)
        XCTAssertTrue(text.contains("Findable words"), text)
    }

    func testAStrokeOverItselfHasNoHolesAndNoDarkSpots() async throws {
        let yellow = InkColor(red: 1, green: 0.86, blue: 0.2, alpha: 0.5)
        let tight = spiral(around: CGPoint(x: 60, y: 60), from: 1, to: 12)
        let thereAndBack = line(from: CGPoint(x: 30, y: 180), to: CGPoint(x: 150, y: 180))
            + line(from: CGPoint(x: 150, y: 181), to: CGPoint(x: 30, y: 181))
        let picture = try await raster(PageDocument(size: small, strokes: [
            stroke(tight, width: 10), stroke(thereAndBack, .highlighter, width: 14, color: yellow),
        ]))
        for place in tight { XCTAssertLessThan(picture.color(place.x, place.y).x, 40, "a hole at \(place)") }
        let marker = picture.color(90, 180.5)
        XCTAssertGreaterThan(marker.x, 240)
        // Two layers would be at about 92.
        XCTAssertEqual(Double(marker.z), 153, accuracy: 15, "one layer of colour")
    }

    /// The outlines come from the same shape as the ink on screen, so both must look alike.
    func testLooksLikeTheScreen() async throws {
        let middle = CGPoint(x: 100, y: 120)
        let shapes = [
            ("fountain pen", stroke(spiral(around: middle, from: 4, to: 70), .fountainPen, width: 6)),
            ("brush pen", stroke(spiral(around: middle, from: 4, to: 70), .brushPen, width: 8)),
            ("dashes", stroke(spiral(around: middle, from: 10, to: 70), width: 3, pattern: .dashed)),
            ("dots", stroke(spiral(around: middle, from: 10, to: 70), width: 3, pattern: .dotted)),
        ]
        let thumbnailer = InkThumbnailer(shaper: StrokeShaper(), backdrop: BackdropRenderer())
        for (name, stroke) in shapes {
            let page = PageDocument(size: small, strokes: [stroke])
            let file = try await raster(page)
            let screen = try await thumbnailer.thumbnail(of: page, maxPixelSize: 260 * 4)
            XCTAssertEqual([screen.width, screen.height], [file.width, file.height])
            guard screen.pixels.count == file.pixels.count else { continue }
            var different = 0
            // The ink is black, so one colour is enough.
            for i in stride(from: 1, to: file.pixels.count, by: 4)
            where abs(Int(file.pixels[i]) - Int(screen.pixels[i])) > 100 { different += 1 }
            XCTAssertLessThan(Double(different) / Double(file.width * file.height), 0.01, name)
        }
    }

    // MARK: Pages that cannot be read

    func testDamagedPagesAreLeftOutAndNamed() async throws {
        let good = PageDocument(size: small), other = PageDocument(size: small)
        let session = MemorySession(pages: [good, other]), ids = [good.id, PageID(), other.id]
        let result = try await export(session, ids)
        XCTAssertEqual(result.missing, [2])
        let file = try XCTUnwrap(result.files.first)
        XCTAssertEqual(CGPDFDocument(file as CFURL)?.numberOfPages, 2)
        let pictures = try await export(session, ids, as: .pictures)
        XCTAssertEqual(pictures.missing, [2])
        XCTAssertEqual(pictures.files.map(\.lastPathComponent), ["Notes 1.png", "Notes 3.png"])
        do {
            _ = try await export(session, [PageID()])
            XCTFail("there was nothing to share")
        } catch {
            XCTAssertEqual(error.localizedDescription, "The pages could not be read.")
        }
    }

    func testStoppingLeavesNoFile() async throws {
        let page = PageDocument(size: small)
        let export = ShareExport(title: "Notes", pages: [ShareExport.Page(id: page.id, number: 1)], format: .pdf,
                                 session: MemorySession(pages: [page]))
        let work = Task { () -> Bool in
            // Starts only once it has been stopped.
            while !Task.isCancelled { await Task.yield() }
            do {
                _ = try await export.run { _ in }
                return false
            } catch { return error is CancellationError }
        }
        work.cancel()
        let wasStopped = await work.value
        XCTAssertTrue(wasStopped)
    }

    // MARK: Pictures and names

    func testPictureIsThreeTimesThePage() async throws {
        let page = PageDocument(size: small, strokes: [plainLine])
        let result = try await export(MemorySession(pages: [page]), [page.id], as: .pictures, title: "A/B: c")
        let file = try XCTUnwrap(result.files.first)
        XCTAssertEqual(file.lastPathComponent, "A-B- c.png")
        let image = try XCTUnwrap(UIImage(contentsOfFile: file.path(percentEncoded: false))?.cgImage)
        XCTAssertEqual([image.width, image.height], [600, 780])
    }

    func testFileNames() {
        XCTAssertEqual(ShareExport.fileName("  "), "Notebook")
        XCTAssertEqual(ShareExport.fileName("..."), "Notebook")
        XCTAssertEqual(ShareExport.fileName("Physics"), "Physics")
        XCTAssertEqual(ShareExport.fileName(String(repeating: "a", count: 300)).count, 60)
    }

    @MainActor
    func testMissingPagesAreSaid() {
        XCTAssertNil(ShareWork.note(missing: []))
        XCTAssertEqual(ShareWork.note(missing: [4]), "Page 4 could not be read and was left out.")
        XCTAssertEqual(ShareWork.note(missing: [4, 7]), "Pages 4, 7 could not be read and were left out.")
    }
}
