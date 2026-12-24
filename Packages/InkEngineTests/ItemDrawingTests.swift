import CoreContracts
import CoreGraphics
@testable import DocumentStore
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest

final class ItemDrawingTests: XCTestCase {
    private static let size = CGSize(width: 240, height: 240)
    private static let red = InkColor(red: 1, green: 0, blue: 0)
    private static let yellow = InkColor(red: 1, green: 0.9, blue: 0.45)

    private func page(_ items: [PageItem], dark: Bool = false) -> PageDocument {
        PageDocument(size: Self.size, paper: Paper(color: dark ? .dark : .white), items: items)
    }

    private func text(_ string: String, _ style: TextStyle = TextStyle(), frame: CGRect,
                      rotation: CGFloat = 0) -> PageItem {
        PageItem(frame: frame, rotation: rotation, content: .text(TextBox(text: string, style: style)))
    }

    /// Four coloured quarters: red and green above blue and yellow, as stored in the file.
    private func quarters(orientation: Int = 1, side: Int = 64) throws -> PageAsset {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let half = side / 2
        for (x, y, color) in [(0, half, Self.red), (half, half, InkColor(red: 0, green: 1, blue: 0)),
                              (0, 0, InkColor(red: 0, green: 0, blue: 1)),
                              (half, 0, InkColor(red: 1, green: 1, blue: 0))] {
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: x, y: y, width: half, height: half))
        }
        let data = NSMutableData()
        let file = try XCTUnwrap(CGImageDestinationCreateWithData(
            data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, try XCTUnwrap(context.makeImage()),
                                   [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(file))
        return PageAsset(kind: .image, data: data as Data)
    }

    private func assertColor(_ shot: BackdropShot, _ x: CGFloat, _ y: CGFloat, _ expected: SIMD3<Int>,
                             line: UInt = #line) {
        let found = shot.color(x, y)
        XCTAssertLessThan(BackdropShot.distance(found, expected), 60, "\(found)", line: line)
    }

    private let white = SIMD3(255, 255, 255)

    // MARK: Text

    func testTextIsUprightAndNotMirrored() throws {
        let style = TextStyle(size: 120, isBold: true)
        let shot = try BackdropShot(page([text("L", style, frame: CGRect(x: 20, y: 20, width: 200, height: 200))]))
        let ink = try XCTUnwrap(shot.changes(from: try BackdropShot(page([]))))
        XCTAssertGreaterThan(ink.height, 60)
        assertColor(shot, ink.minX + 6, ink.minY + 6, SIMD3(0, 0, 0))
        assertColor(shot, ink.minX + 6, ink.maxY - 6, SIMD3(0, 0, 0))
        assertColor(shot, ink.maxX - 6, ink.maxY - 6, SIMD3(0, 0, 0))
        assertColor(shot, ink.maxX - 6, ink.minY + 6, white)
    }

    func testMeasuredHeightMatchesTheDrawnLines() throws {
        let style = TextStyle(size: 14)
        let string = "HHH HHHH HH HHHHH HHH HH HHHH\n\nHHH HHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHH HH"
        let width: CGFloat = 110
        let height = TextLayout.height(for: TextBox(text: string, style: style), width: width)
        let shot = try BackdropShot(page([text(string, style, frame: CGRect(x: 10, y: 10, width: width, height: 220))]))
        var rows: [CGFloat] = [], inLine = false
        for y in 0..<shot.height {
            let marked = (0..<shot.width).contains { BackdropShot.distance(shot.pixel($0, y), white) > 60 }
            if inLine, !marked { rows.append(CGFloat(y) / shot.scale) }
            inLine = marked
        }
        let lineHeight = TextLayout.lineHeight(for: style)
        // One line is blank.
        XCTAssertEqual(CGFloat(rows.count + 1) * lineHeight + style.padding * 2, height)
        let last = try XCTUnwrap(rows.last)
        XCTAssertLessThanOrEqual(last, 10 + height - style.padding)
        XCTAssertGreaterThan(last, 10 + height - style.padding - lineHeight)
    }

    func testHeightCountsEmptyLines() {
        let style = TextStyle(size: 16, padding: 0)
        let line = TextLayout.lineHeight(for: style)
        for (string, count) in [("", 1), ("a", 1), ("a\n", 2), ("a\n\nb", 3), ("\n", 2)] {
            XCTAssertEqual(TextLayout.height(of: string, style: style, width: 200), line * CGFloat(count), string)
        }
        XCTAssertGreaterThan(TextLayout.height(of: "wwww", style: style, width: 1), line * 3)
    }

    @MainActor
    func testTextViewWrapsTheSameWay() throws {
        let string = "The quick brown fox jumps over the lazy dog, twice.\n\nThen (as foxes do) it rests; "
            + "extraordinarily-long hyphenated words wrap too."
        for family in [nil, "Georgia", "Arial", "Courier New"] {
            for (bold, italic) in [(false, false), (true, true)] {
                for size in [CGFloat(11), 16, 27] {
                    // The largest size also gets the uneven spacing of ruled paper.
                    let style = TextStyle(fontFamily: family, size: size, isBold: bold, isItalic: italic,
                                          lineHeight: size == 27 ? 38.4 : nil)
                    let width: CGFloat = 230
                    let attributed = TextLayout.attributedString(string, style: style, color: .black)
                    let expected = TextLayout.lines(of: attributed, width: width - style.padding * 2)

                    let view = UITextView(usingTextLayoutManager: false)
                    view.isScrollEnabled = false
                    view.textContainerInset = UIEdgeInsets(top: style.padding, left: style.padding,
                                                           bottom: style.padding, right: style.padding)
                    view.textContainer.lineFragmentPadding = 0
                    view.layoutManager.usesFontLeading = false
                    view.attributedText = attributed
                    view.frame = CGRect(x: 0, y: 0, width: width,
                                        height: TextLayout.height(of: string, style: style, width: width))
                    view.layoutIfNeeded()
                    let manager = view.layoutManager
                    manager.ensureLayout(for: view.textContainer)

                    var starts: [Int] = [], baselines: [CGFloat] = []
                    manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) {
                        rect, _, _, glyphs, _ in
                        starts.append(manager.characterIndexForGlyph(at: glyphs.location))
                        baselines.append(rect.minY + manager.location(forGlyphAt: glyphs.location).y)
                    }
                    let name = "\(family ?? "system") \(size) \(bold)"
                    XCTAssertEqual(starts, expected.map(\.location), name)
                    let font = TextLayout.font(for: style), line = TextLayout.lineHeight(for: style)
                    for (i, baseline) in baselines.enumerated() where expected.indices.contains(i)
                        && expected[i].length > 0 {
                        XCTAssertEqual(baseline, CGFloat(i + 1) * line + font.descender, accuracy: 1, name)
                    }
                }
            }
        }
    }

    private func span(_ start: Int, _ length: Int, bold: Bool = false, italic: Bool = false,
                      color: InkColor? = nil) -> TextSpan {
        TextSpan(start: start, length: length, isBold: bold, isItalic: italic, isUnderlined: false, color: color)
    }

    @MainActor
    func testTextViewWrapsSpansAndListsTheSameWay() throws {
        let string = "\u{2022} The quick brown fox jumps over the lazy dog, twice.\n12. Then it rests for a while in the "
            + "shade\n\u{25CB} Short\n\u{2713} And here is one more item that needs two lines\nNo list, but still wrapping."
        for family in [nil, "Georgia"] {
            for alignment in TextStyle.Alignment.allCases {
                let style = TextStyle(fontFamily: family, size: 15, alignment: alignment)
                let box = TextBox(text: string, style: style,
                                  spans: [span(6, 9, bold: true), span(30, 40, italic: true, color: Self.red)])
                let width: CGFloat = 190
                let item = PageItem(frame: CGRect(x: 0, y: 0, width: width, height: 10), content: .text(box))
                let placement = try XCTUnwrap(TextLayout.placement(for: item, onDarkPaper: false))
                let expected = TextLayout.lines(of: placement.attributedText, width: width - style.padding * 2)
                XCTAssertEqual(placement.textFrame.height, TextLayout.height(for: box, width: width))

                let view = UITextView(usingTextLayoutManager: false)
                view.isScrollEnabled = false
                view.textContainerInset = UIEdgeInsets(top: style.padding, left: style.padding,
                                                       bottom: style.padding, right: style.padding)
                view.textContainer.lineFragmentPadding = 0
                view.layoutManager.usesFontLeading = false
                view.attributedText = placement.attributedText
                view.frame = placement.textFrame
                view.layoutIfNeeded()
                let manager = view.layoutManager
                manager.ensureLayout(for: view.textContainer)
                var starts: [Int] = []
                manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) {
                    _, _, _, glyphs, _ in
                    starts.append(manager.characterIndexForGlyph(at: glyphs.location))
                }
                XCTAssertEqual(starts, expected.map(\.location), "\(family ?? "system") \(alignment)")
            }
        }
    }

    func testWrappedListLinesHangUnderTheText() throws {
        let string = TextLayout.attributedString("\u{2022} one\nplain\n\u{25CB} two", style: TextStyle(), color: .black)
        func indent(_ location: Int) throws -> CGFloat {
            try XCTUnwrap(string.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle).headIndent
        }
        XCTAssertGreaterThan(try indent(0), 4)
        XCTAssertEqual(try indent(6), 0)
        XCTAssertGreaterThan(try indent(12), 4)
    }

    func testSpansAreKeptInOrderAndInsideTheText() {
        let style = TextStyle(color: Self.red)
        let tidy = TextLayout.tidy([span(8, 90, bold: true), span(0, 3, italic: true), span(3, 2, italic: true),
                                    span(5, 2), span(20, 4, bold: true), span(-3, 5, bold: true),
                                    span(6, 1, color: Self.red)], style: style, length: 10)
        XCTAssertEqual(tidy, [span(0, 5, italic: true), span(8, 2, bold: true)])
        let string = TextLayout.attributedString("0123456789", style: style, color: Self.red, spans: tidy)
        XCTAssertEqual(TextLayout.spans(in: string, style: style), tidy)
    }

    func testSpansAreDrawn() throws {
        let frame = CGRect(x: 20, y: 20, width: 200, height: 60)
        let box = TextBox(text: "HH", style: TextStyle(size: 40), spans: [span(1, 1, bold: true, color: Self.red)])
        let shot = try BackdropShot(page([PageItem(frame: frame, content: .text(box))]))
        var reds: [Int] = [], blacks: [Int] = []
        for y in 0..<shot.height {
            for x in 0..<shot.width {
                if BackdropShot.distance(shot.pixel(x, y), SIMD3(255, 0, 0)) < 30 { reds.append(x) }
                if BackdropShot.distance(shot.pixel(x, y), SIMD3(0, 0, 0)) < 30 { blacks.append(x) }
            }
        }
        XCTAssertGreaterThan(try XCTUnwrap(reds.min()), try XCTUnwrap(blacks.max()))
    }

    func testFontTraitsAndUnknownFamily() {
        let font = TextLayout.font(for: TextStyle(fontFamily: "Georgia", isBold: true, isItalic: true))
        XCTAssertEqual(font.familyName, "Georgia")
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains([.traitBold, .traitItalic]))
        XCTAssertEqual(TextLayout.font(for: TextStyle(fontFamily: "No Such Font")).familyName,
                       UIFont.systemFont(ofSize: 16).familyName)
    }

    func testTextColorsOnDarkPaper() throws {
        let frame = CGRect(x: 20, y: 20, width: 200, height: 60)
        func color(_ item: PageItem) throws -> InkColor {
            try XCTUnwrap(TextLayout.placement(for: item, onDarkPaper: true)).color
        }
        XCTAssertEqual(try color(text("a", frame: frame)), .white)
        XCTAssertEqual(try color(text("a", TextStyle(background: Self.yellow), frame: frame)), .black)
        XCTAssertEqual(try color(text("a", TextStyle(color: Self.red), frame: frame)), Self.red)
        let note = StickyNote(color: Self.yellow, text: TextBox(text: "a"))
        XCTAssertEqual(try color(PageItem(frame: frame, content: .stickyNote(note))), .black)

        let shape = ShapeItem(kind: .rectangle, width: 6)
        let shot = try BackdropShot(page([PageItem(frame: frame, content: .shape(shape))], dark: true))
        assertColor(shot, 100, 20, white)
    }

    // MARK: Images

    func testImagesAreUpright() throws {
        let frame = CGRect(x: 20, y: 20, width: 200, height: 200)
        let red = SIMD3(255, 0, 0), green = SIMD3(0, 255, 0), blue = SIMD3(0, 0, 255), yellow = SIMD3(255, 255, 0)
        // Orientation 6 is stored lying down and shown turned 90 degrees clockwise.
        for (orientation, corners) in [(1, [red, green, blue, yellow]), (6, [blue, red, yellow, green])] {
            let item = PageItem(frame: frame, content: .image(ImageItem(asset: try quarters(orientation: orientation))))
            let shot = try BackdropShot(page([item]))
            for (point, color) in zip([CGPoint(x: 60, y: 60), CGPoint(x: 180, y: 60),
                                       CGPoint(x: 60, y: 180), CGPoint(x: 180, y: 180)], corners) {
                assertColor(shot, point.x, point.y, color)
            }
            assertColor(shot, 10, 10, white)
        }
    }

    func testImagesAreCropped() throws {
        let crop = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1)]
        let item = PageItem(frame: CGRect(x: 20, y: 20, width: 200, height: 200),
                            content: .image(ImageItem(asset: try quarters(), crop: crop)))
        let shot = try BackdropShot(page([item]))
        assertColor(shot, 60, 60, SIMD3(255, 0, 0))
        assertColor(shot, 200, 200, white)
        assertColor(shot, 130, 130, white)
    }

    func testImageStoreStaysWithinItsLimit() throws {
        let store = ImageStore(byteLimit: 64 * 64 * 4 * 2 + 4096)
        for _ in 0..<5 {
            let image = try XCTUnwrap(store.image(for: try quarters(), pixels: 3000))
            XCTAssertEqual(image.width, 64)
        }
        XCTAssertLessThanOrEqual(store.usedBytes, 64 * 64 * 4 * 2 + 4096)
        XCTAssertGreaterThan(store.usedBytes, 0)
        XCTAssertNil(store.image(for: PageAsset(kind: .image, data: Data([1, 2, 3])), pixels: 100))
        let large = try quarters(side: 2000)
        XCTAssertEqual(store.image(for: large, pixels: 300)?.width, 512)
        XCTAssertEqual(store.image(for: large, pixels: 700)?.width, 1024)
    }

    // MARK: Placement

    func testRotationIsClockwiseAroundTheCentre() throws {
        let frame = CGRect(x: 40, y: 100, width: 160, height: 40)
        let upright = PageItem(frame: frame, content: .image(ImageItem(asset: try quarters())))
        let shot = try BackdropShot(page([upright.with(rotation: .pi / 2)]))
        // The left end is now at the top, and what was above is now on the right.
        assertColor(shot, 130, 60, SIMD3(255, 0, 0))
        assertColor(shot, 110, 60, SIMD3(0, 0, 255))
        assertColor(shot, 130, 180, SIMD3(0, 255, 0))
        assertColor(shot, 60, 120, white)
    }

    private func everyItem() throws -> [PageItem] {
        let green = InkColor(red: 0.35, green: 0.75, blue: 0.5), blue = InkColor(red: 0.2, green: 0.4, blue: 0.9)
        func shape(_ kind: ShapeItem.Kind, _ frame: CGRect, fill: InkColor? = nil,
                   pattern: StrokePattern = .solid, text: String? = nil) -> PageItem {
            PageItem(frame: frame, content: .shape(ShapeItem(
                kind: kind, color: fill == nil ? .black : blue, width: 2, pattern: pattern, fill: fill,
                text: text.map { TextBox(text: $0, style: TextStyle(size: 10, padding: 2)) })))
        }
        let boxed = TextStyle(fontFamily: "Georgia", size: 11, isBold: true, isItalic: true, isUnderlined: true,
                              alignment: .center, background: InkColor(red: 0.85, green: 0.92, blue: 1),
                              borderColor: blue, cornerRadius: 8, hasShadow: true)
        let note = TextBox(text: "Buy milk and bread", style: TextStyle(size: 11))
        let crop = (0..<24).map { i -> CGPoint in
            let angle = CGFloat(i) / 24 * 2 * .pi
            return CGPoint(x: 0.5 + 0.5 * cos(angle), y: 0.5 + 0.5 * sin(angle))
        }
        return [
            text("Plain text that wraps onto a second line", TextStyle(size: 11),
                 frame: CGRect(x: 8, y: 8, width: 100, height: 44)),
            text("Boxed", boxed, frame: CGRect(x: 124, y: 12, width: 100, height: 30), rotation: 0.1),
            PageItem(frame: CGRect(x: 10, y: 60, width: 50, height: 50), rotation: -0.2,
                     content: .image(ImageItem(asset: try quarters()))),
            PageItem(frame: CGRect(x: 70, y: 60, width: 50, height: 50),
                     content: .image(ImageItem(asset: try quarters(), crop: crop))),
            PageItem(frame: CGRect(x: 134, y: 58, width: 60, height: 60), rotation: 0.15,
                     content: .stickyNote(StickyNote(color: Self.yellow, text: note))),
            PageItem(frame: CGRect(x: 206, y: 64, width: 60, height: 60),
                     content: .stickyNote(StickyNote(color: Self.yellow, text: note, isCollapsed: true))),
            shape(.rectangle, CGRect(x: 10, y: 126, width: 50, height: 36), fill: green, text: "Text"),
            shape(.ellipse, CGRect(x: 70, y: 126, width: 50, height: 36), pattern: .dashed, text: "Text"),
            shape(.triangle, CGRect(x: 130, y: 126, width: 46, height: 40), pattern: .dotted),
            shape(.diamond, CGRect(x: 186, y: 126, width: 46, height: 40), fill: green),
            shape(.line, CGRect(x: 10, y: 180, width: 50, height: 40), pattern: .dashed),
            shape(.arrow, CGRect(x: 80, y: 180, width: 50, height: 40)),
            shape(.curvedArrow, CGRect(x: 150, y: 195, width: 70, height: 20)),
        ]
    }

    func testExtentCoversEveryChangedPixel() throws {
        let renderer = BackdropRenderer()
        for dark in [false, true] {
            let empty = try BackdropShot(page([], dark: dark))
            for item in try everyItem() {
                for rotation in [item.rotation, 0.7, .pi] {
                    // In the middle, so nothing is cut off by the page.
                    let turned = item.with(frame: CGRect(origin: CGPoint(x: 90, y: 90), size: item.frame.size),
                                           rotation: rotation)
                    let shot = try BackdropShot(page([turned], dark: dark))
                    let changed = try XCTUnwrap(shot.changes(from: empty), "\(item.content)")
                    let extent = renderer.extent(of: turned)
                    XCTAssertTrue(extent.contains(changed), "\(changed) is not inside \(extent)")
                }
            }
        }
    }

    func testTilesMatchOneLargeDrawing() throws {
        XCTAssertLessThan(try BackdropShot.seams(page(try everyItem())), 0.0005)
    }

    func testManyThreadsDrawTheSamePage() async throws {
        let page = self.page(try everyItem())
        let expected = try BackdropShot(page).pixels
        try await withThrowingTaskGroup(of: [UInt8].self) { group in
            for _ in 0..<8 { group.addTask { try BackdropShot(page).pixels } }
            for try await pixels in group { XCTAssertEqual(pixels, expected) }
        }
    }

    func testHiddenItemsAreLeftOut() throws {
        let item = text("Hello", frame: CGRect(x: 20, y: 20, width: 100, height: 40))
        let page = self.page([item])
        XCTAssertTrue(BackdropRenderer().hasContent(page, hiding: []))
        XCTAssertFalse(BackdropRenderer().hasContent(page, hiding: [item.id]))
        XCTAssertNil(try BackdropShot(page, hiding: [item.id]).changes(from: try BackdropShot(self.page([]))))
    }

    func testSavesPreviews() throws {
        for dark in [false, true] {
            let shot = try BackdropShot(page(try everyItem(), dark: dark), scale: 4)
            try BackdropShot.savePreview(shot.image(), name: "items-\(dark ? "dark" : "white")")
        }
    }
}
