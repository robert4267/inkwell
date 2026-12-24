import CoreContracts
import CoreGraphics
@testable import DocumentStore
import ImageIO
import UniformTypeIdentifiers
import XCTest

/// A piece of a page drawn by `BackdropRenderer` on the paper colour. RGBA, top row first.
struct BackdropShot: Sendable {
    let rect: CGRect
    let scale: CGFloat
    let width: Int
    let height: Int
    let pixels: [UInt8]

    init(_ page: PageDocument, rect: CGRect? = nil, scale: CGFloat = 2, hiding: Set<ItemID> = []) throws {
        let rect = rect ?? CGRect(origin: .zero, size: page.size)
        let width = Int((rect.width * scale).rounded(.up)), height = Int((rect.height * scale).rounded(.up))
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(page.paper.background.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -rect.minX, y: -rect.minY)
        BackdropRenderer().draw(page, hiding: hiding, in: rect, scale: scale, context: context)
        let data = try XCTUnwrap(context.data)
        self.rect = rect
        self.scale = scale
        self.width = width
        self.height = height
        pixels = Array(UnsafeRawBufferPointer(start: data, count: width * height * 4))
    }

    /// Red, green and blue at a pixel.
    func pixel(_ x: Int, _ y: Int) -> SIMD3<Int> {
        let i = (y * width + x) * 4
        return SIMD3(Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2]))
    }

    /// Colour at a page position.
    func color(_ x: CGFloat, _ y: CGFloat) -> SIMD3<Int> {
        pixel(min(width - 1, Int((x - rect.minX) * scale)), min(height - 1, Int((y - rect.minY) * scale)))
    }

    /// Page-space box around every pixel that differs from `other`. Nil when nothing does.
    func changes(from other: BackdropShot) -> CGRect? {
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width where pixel(x, y) != other.pixel(x, y) {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return nil }
        return CGRect(x: rect.minX + CGFloat(minX) / scale, y: rect.minY + CGFloat(minY) / scale,
                      width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
    }

    static func distance(_ a: SIMD3<Int>, _ b: SIMD3<Int>) -> Int {
        max(abs(a.x - b.x), abs(a.y - b.y), abs(a.z - b.z))
    }

    /// Draws the page in tiles and returns the fraction of pixels that differ from drawing it at once.
    static func seams(_ page: PageDocument, scale: CGFloat = 2, tile: CGFloat = 64) throws -> Double {
        let whole = try BackdropShot(page, scale: scale)
        var different = 0
        for y in stride(from: 0, to: page.size.height, by: tile) {
            for x in stride(from: 0, to: page.size.width, by: tile) {
                let part = try BackdropShot(page, rect: CGRect(x: x, y: y, width: tile, height: tile), scale: scale)
                let left = Int(x * scale), top = Int(y * scale)
                for row in 0..<min(part.height, whole.height - top) {
                    for column in 0..<min(part.width, whole.width - left)
                    where distance(part.pixel(column, row), whole.pixel(left + column, top + row)) > 6 {
                        different += 1
                    }
                }
            }
        }
        return Double(different) / Double(whole.width * whole.height)
    }

    /// Saves a PNG when CI asks for previews.
    static func savePreview(_ image: CGImage, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["INKWELL_PREVIEWS"] else { return }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
        let file = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(file))
    }

    func image() throws -> CGImage {
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        return try XCTUnwrap(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }
}

final class TemplateDrawingTests: XCTestCase {
    private static let drawnKinds = PaperTemplate.Kind.allCases.filter { $0 != .imported && $0 != .blank }

    private func page(_ kind: PaperTemplate.Kind, _ size: CGSize = CGSize(width: 320, height: 448),
                      color: PaperColor = .white, line: InkColor? = nil, asset: PageAsset? = nil) -> PageDocument {
        PageDocument(size: size, paper: Paper(color: color, template: PaperTemplate(
            kind: kind, lineColor: line, asset: asset)))
    }

    func testDrawnLinesAreWhereLineGridSaysTheyAre() throws {
        let scale: CGFloat = 4
        for kind in [PaperTemplate.Kind.ruledNarrow, .ruledWide, .squared, .cornell, .ruledExtraWide, .ruledMargin,
                     .smallSquares, .largeSquares] {
            for size in [PageSize.standard.size(), PageSize.a5.size(landscape: true), PageSize.a7.size()] {
                let page = self.page(kind, size)
                let grid = try XCTUnwrap(BackdropRenderer().lineGrid(for: page))
                let shot = try BackdropShot(page, scale: scale)
                // A column that crosses every horizontal line and touches no vertical one.
                let x = Int((size.width - grid.rightMargin - 5) * scale)
                let paper = SIMD3(255, 255, 255)
                var centers: [CGFloat] = [], start: Int?
                for y in 0..<shot.height {
                    let marked = BackdropShot.distance(shot.pixel(x, y), paper) > 20
                    if marked, start == nil { start = y }
                    if !marked, let from = start {
                        centers.append(CGFloat(from + y) / 2 / scale)
                        start = nil
                    }
                }
                // Cornell has a header line one step above the first writing line.
                let first = grid.firstLine - (kind == .cornell ? grid.spacing : 0)
                XCTAssertGreaterThan(centers.count, 5, "\(kind)")
                for (i, y) in centers.enumerated() {
                    XCTAssertEqual(y, first + CGFloat(i) * grid.spacing, accuracy: 0.13, "\(kind) \(size)")
                }
            }
        }
    }

    func testSpacings() throws {
        let renderer = BackdropRenderer()
        XCTAssertEqual(renderer.lineGrid(for: page(.ruledWide))?.spacing, 22.6)
        XCTAssertEqual(renderer.lineGrid(for: page(.ruledNarrow))?.spacing, 18)
        XCTAssertEqual(try XCTUnwrap(renderer.lineGrid(for: page(.dotted))).spacing, 14.17, accuracy: 0.01)
        for kind in [PaperTemplate.Kind.blank, .music, .dailyPlanner, .weeklyPlanner, .monthlyPlanner, .imported,
                     .graphAxes, .storyboard, .todoList, .piano] {
            XCTAssertNil(renderer.lineGrid(for: page(kind)), "\(kind)")
        }
    }

    func testNothingIsDrawnOutsideThePage() throws {
        for kind in Self.drawnKinds {
            for size in [CGSize(width: 300, height: 400), CGSize(width: 400, height: 300),
                         CGSize(width: 210, height: 298)] {
                let rect = CGRect(origin: .zero, size: size).insetBy(dx: -20, dy: -20)
                let drawn = try BackdropShot(page(kind, size), rect: rect, scale: 1)
                let changed = try XCTUnwrap(drawn.changes(from: try BackdropShot(page(.blank, size), rect: rect, scale: 1)))
                XCTAssertTrue(CGRect(origin: .zero, size: size).contains(changed), "\(kind) \(changed)")
            }
        }
    }

    func testMarginsAreEven() throws {
        for kind in [PaperTemplate.Kind.ruledNarrow, .ruledWide, .dotted, .music, .largeDots, .graphAxes,
                     .piano, .guitarTab] {
            for preset in PageSize.presets {
                let size = preset.size(landscape: true)
                let changed = try XCTUnwrap(try BackdropShot(page(kind, size), scale: 1)
                    .changes(from: try BackdropShot(page(.blank, size), scale: 1)))
                XCTAssertEqual(changed.minX, size.width - changed.maxX, accuracy: 1.1, "\(kind) \(preset.name)")
                XCTAssertGreaterThan(changed.minX, 2)
            }
        }
    }

    func testTilesMatchOneLargeDrawing() throws {
        for kind in Self.drawnKinds {
            // Hundreds of small circles: their edge pixels round a little differently in each tile.
            let limit = [.habitTracker, .readingLog].contains(kind) ? 0.001 : 0.0002
            XCTAssertLessThan(try BackdropShot.seams(page(kind), scale: 1), limit, "\(kind)")
        }
    }

    func testLinesSuitThePaper() throws {
        for color in PaperColor.allCases {
            let page = self.page(.ruledWide, color: color)
            let grid = try XCTUnwrap(BackdropRenderer().lineGrid(for: page))
            let shot = try BackdropShot(page, scale: 4)
            let line = shot.color(160, grid.firstLine), paper = shot.color(160, grid.firstLine + 8)
            let contrast = color == .dark ? line.y - paper.y : paper.y - line.y
            XCTAssertGreaterThan(contrast, 25, "\(color)")
            XCTAssertLessThan(contrast, 120, "\(color)")
        }
        let red = page(.ruledWide, color: .dark, line: InkColor(red: 1, green: 0, blue: 0))
        let grid = try XCTUnwrap(BackdropRenderer().lineGrid(for: red))
        let drawn = try BackdropShot(red, scale: 4).color(160, grid.firstLine)
        XCTAssertLessThan(BackdropShot.distance(drawn, SIMD3(255, 0, 0)), 4)
    }

    func testImportedPDFRespectsRotationAndCropBox() throws {
        // Crop box 100 x 50 with a red square in its top left corner, green elsewhere, blue outside.
        // Turned 90 degrees clockwise it is 50 x 100 with the red square at the top right.
        let content = "0 0 1 rg 0 0 200 200 re f 0 1 0 rg 20 40 100 50 re f 1 0 0 rg 20 70 20 20 re f"
        let asset = PageAsset(kind: .pdf, data: Self.pdf(
            page: "/MediaBox [0 0 200 200] /CropBox [20 40 120 90] /Rotate 90", content: content))
        XCTAssertEqual(BackdropRenderer.naturalSize(of: asset), CGSize(width: 50, height: 100))

        // Twice as tall as wide, so the PDF fills the middle 100 points of a 140 point wide page.
        let shot = try BackdropShot(page(.imported, CGSize(width: 140, height: 200), asset: asset))
        func check(_ x: CGFloat, _ y: CGFloat, _ expected: SIMD3<Int>, line: UInt = #line) {
            XCTAssertLessThan(BackdropShot.distance(shot.color(x, y), expected), 40, line: line)
        }
        check(110, 10, SIMD3(255, 0, 0))
        check(30, 10, SIMD3(0, 255, 0))
        check(110, 190, SIMD3(0, 255, 0))
        check(110, 50, SIMD3(0, 255, 0))
        check(10, 100, SIMD3(255, 255, 255))
        check(130, 100, SIMD3(255, 255, 255))
    }

    /// A one-page PDF written by hand, because Core Graphics cannot write a rotated page.
    private static func pdf(page: String, content: String) -> Data {
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R \(page) /Resources << >> /Contents 4 0 R >>",
            "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream",
        ]
        var text = "%PDF-1.4\n", table = "0000000000 65535 f \n"
        for (i, object) in objects.enumerated() {
            table += String(format: "%010d 00000 n \n", text.utf8.count)
            text += "\(i + 1) 0 obj\n\(object)\nendobj\n"
        }
        let start = text.utf8.count
        text += "xref\n0 \(objects.count + 1)\n\(table)trailer\n"
        text += "<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n"
        return Data(text.utf8)
    }

    func testPlannerNamesFollowTheCalendar() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.firstWeekday = 2
        XCTAssertEqual(PlannerDrawing.weekdays(calendar)[0].first, "Monday")
        XCTAssertEqual(PlannerDrawing.weekdays(calendar)[1].last, "Sun")
        let us = Locale(identifier: "en_US"), german = Locale(identifier: "de_DE")
        XCTAssertEqual(PlannerDrawing.hourLabel(13, locale: us, calendar: calendar), "1 PM")
        XCTAssertEqual(PlannerDrawing.hourLabel(12, locale: us, calendar: calendar), "12 PM")
        XCTAssertEqual(PlannerDrawing.hourLabel(13, locale: german, calendar: calendar), "13:00")
    }

    func testPageSizes() {
        XCTAssertEqual(Set(PageSize.presets.map(\.id)).count, 8)
        XCTAssertEqual(PageSize.a4.size(landscape: true), CGSize(width: 841.89, height: 595.28))
        XCTAssertEqual(PageSize.custom(width: 500, height: 20).portrait, CGSize(width: 100, height: 500))
    }

    func testGalleryAndPreviews() async throws {
        XCTAssertEqual(Set(TemplateGallery.entries.map(\.kind)).union([.imported]), Set(PaperTemplate.Kind.allCases))
        XCTAssertEqual(TemplateGallery.Group.allCases.flatMap(TemplateGallery.entries(in:)).count,
                       TemplateGallery.entries.count)
        for entry in TemplateGallery.entries {
            for color in [PaperColor.white, .dark] {
                let paper = Paper(color: color, template: PaperTemplate(kind: entry.kind))
                let thumbnail = await TemplateGallery.preview(of: paper, pageSize: PageSize.a4.size(), pixelWidth: 240)
                let small = try XCTUnwrap(thumbnail)
                XCTAssertEqual(small.width, 240)
                XCTAssertEqual(small.height, 339)
                if color == .white { try BackdropShot.savePreview(small, name: "thumbnail-\(entry.kind)") }
                let full = try BackdropShot(PageDocument(size: PageSize.standard.size(), paper: paper))
                try BackdropShot.savePreview(full.image(), name: "template-\(entry.kind)-\(color)")
            }
        }
    }
}
