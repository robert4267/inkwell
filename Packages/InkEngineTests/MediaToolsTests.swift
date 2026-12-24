import CoreContracts
import CoreGraphics
import DocumentStore
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import UI

@MainActor
final class MediaToolsTests: XCTestCase {
    private let page = CGSize(width: 595, height: 842)

    // MARK: Text

    func testTextBoxGrowsAndShrinksWithItsText() {
        let style = TextStyle(size: 14)
        let line = TextLayout.height(of: "", style: style, width: 150)
        let box = PageItem(frame: CGRect(x: 20, y: 30, width: 150, height: line),
                           content: .text(TextBox(text: "", style: style)))
        XCTAssertEqual(box.chosenHeight, 0)
        let long = box.withTextBox(TextBox(text: "one\ntwo\nthree", style: style)).fittingText(minimumHeight: 0)
        XCTAssertEqual(long.frame.height, line + TextLayout.lineHeight(for: style) * 2, accuracy: 0.01)
        XCTAssertEqual(long.frame.minY, 30, accuracy: 0.001)
        let short = long.withTextBox(TextBox(text: "one", style: style)).fittingText(minimumHeight: 0)
        XCTAssertEqual(short.frame.height, line, accuracy: 0.01)
        XCTAssertEqual(box.fittingText(minimumHeight: 200).frame.height, 200)
    }

    func testRotatedBoxGrowsAwayFromItsTopEdge() {
        let box = PageItem(frame: CGRect(x: 100, y: 100, width: 80, height: 40), rotation: 1.1,
                           content: .text(TextBox(text: "")))
        let taller = box.withHeight(90)
        let before = box.frame.origin.applying(box.rotationTransform)
        let after = taller.frame.origin.applying(taller.rotationTransform)
        XCTAssertEqual(before.x, after.x, accuracy: 0.001)
        XCTAssertEqual(before.y, after.y, accuracy: 0.001)
    }

    func testRoundShapeGrowsUntilItsTextFits() throws {
        let text = TextBox(text: "a\nb\nc\nd\ne", style: TextStyle(size: 16))
        let shape = PageItem(frame: CGRect(x: 0, y: 0, width: 200, height: 40),
                             content: .shape(ShapeItem(kind: .ellipse, text: text))).fittingText(minimumHeight: 40)
        let place = try XCTUnwrap(TextLayout.placement(for: shape, onDarkPaper: false))
        XCTAssertEqual(place.frame.height, TextLayout.height(for: text, width: place.frame.width), accuracy: 0.1)
    }

    func testPageTypingFollowsTheWritingLines() throws {
        let sheet = PageDocument(size: page, paper: Paper(template: PaperTemplate(kind: .ruledWide)))
        let grid = try XCTUnwrap(BackdropRenderer().lineGrid(for: sheet))
        let box = PageTyping.box(for: sheet, style: TextStyle(), grid: grid)
        XCTAssertEqual(box.frame.minX, grid.leftMargin)
        XCTAssertEqual(box.frame.maxX, page.width - grid.rightMargin, accuracy: 0.001)
        let style = try XCTUnwrap(box.textBox?.style)
        XCTAssertEqual(TextLayout.lineHeight(for: style), grid.spacing, accuracy: 0.001)
        let baseline = box.frame.minY + TextLayout.lineHeight(for: style) + TextLayout.font(for: style).descender
        XCTAssertEqual(baseline, grid.firstLine, accuracy: 2)
    }

    func testAddressesAreCompleted() {
        XCTAssertEqual(LinkText.url(from: " example.com/a ")?.absoluteString, "https://example.com/a")
        XCTAssertEqual(LinkText.url(from: "http://example.com")?.absoluteString, "http://example.com")
        XCTAssertNil(LinkText.url(from: "two words"))
        XCTAssertNil(LinkText.url(from: "word"))
    }

    // MARK: Images

    private func jpeg(width: Int, height: Int, orientation: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let file = try XCTUnwrap(CGImageDestinationCreateWithData(
            data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, try XCTUnwrap(context.makeImage()),
                                   [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(file))
        return data as Data
    }

    func testLargePhotosShrinkAndStandUpright() throws {
        let asset = try XCTUnwrap(ImageImport.asset(from: jpeg(width: 800, height: 400, orientation: 6), largestSide: 200))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(asset.data as CFData, nil))
        let info = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertEqual(info[kCGImagePropertyPixelWidth] as? Int, 100)
        XCTAssertEqual(info[kCGImagePropertyPixelHeight] as? Int, 200)
        XCTAssertEqual(info[kCGImagePropertyOrientation] as? Int ?? 1, 1)
    }

    func testSmallUprightPhotoIsKeptAsItIs() throws {
        let data = try jpeg(width: 120, height: 80, orientation: 1)
        XCTAssertEqual(ImageImport.asset(from: data)?.data, data)
        XCTAssertNil(ImageImport.asset(from: Data("no picture".utf8)))
    }

    func testImportedImagesFitThePage() {
        let large = ImageImport.frame(for: CGSize(width: 3000, height: 1000), around: CGPoint(x: 10, y: 10), on: page)
        XCTAssertEqual(large.width, page.width * 0.6, accuracy: 0.01)
        XCTAssertEqual(large.width / large.height, 3, accuracy: 0.001)
        XCTAssertEqual(large.origin, .zero)
        let small = ImageImport.frame(for: CGSize(width: 50, height: 40), around: CGPoint(x: 300, y: 300), on: page)
        XCTAssertEqual(small, CGRect(x: 275, y: 280, width: 50, height: 40))
    }

    // MARK: Crop

    func testCropConvertsBetweenViewAndImage() {
        let place = CGRect(x: 40, y: 100, width: 400, height: 200)
        let unit = CropMath.unit(CGPoint(x: 140, y: 250), in: place)
        XCTAssertEqual(unit, CGPoint(x: 0.25, y: 0.75))
        XCTAssertEqual(CropMath.place(unit, in: place), CGPoint(x: 140, y: 250))
        XCTAssertEqual(CropMath.unit(CGPoint(x: -50, y: 900), in: place), CGPoint(x: 0, y: 1))
    }

    func testCropRectangleStaysInsideTheImage() {
        let box = CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5)
        let moved = CropMath.moved(box, corner: nil, by: CGVector(dx: 5, dy: -5))
        XCTAssertEqual(moved.maxX, 1, accuracy: 1e-9)
        XCTAssertEqual(moved.minY, 0, accuracy: 1e-9)
        XCTAssertEqual(moved.width, 0.5, accuracy: 1e-9)
        let corner = CropMath.moved(box, corner: 0, by: CGVector(dx: 5, dy: 5))
        XCTAssertEqual(corner.width, 0.05, accuracy: 1e-9)
        XCTAssertEqual(corner.maxX, box.maxX, accuracy: 1e-9)
        XCTAssertTrue(CropMath.crop(for: CGRect(x: 0, y: 0, width: 1, height: 1)).isEmpty)
        XCTAssertEqual(CropMath.crop(for: box).count, 4)
    }

    // MARK: Stickers

    func testStickersSurviveSavingAndLoading() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "stickers.json")

        let library = StickerLibrary(file: file)
        XCTAssertFalse(library.collections.isEmpty)
        XCTAssertTrue(library.collections.allSatisfy { !$0.stickers.isEmpty })
        let id = library.addCollection(named: "  Mine ")
        let sticker = try XCTUnwrap(Sticker(items: [PageItem(
            frame: CGRect(x: 300, y: 400, width: 40, height: 30), content: .shape(ShapeItem(kind: .diamond)))]))
        library.add(sticker, to: id)
        library.rename(id, to: "Ours")
        await library.finishSaving()
        XCTAssertFalse(library.saveFailed)

        let again = StickerLibrary(file: file)
        XCTAssertEqual(again.collections, library.collections)
        XCTAssertEqual(again.collection(id)?.name, "Ours")
        XCTAssertEqual(again.collection(id)?.stickers, [sticker])
        again.remove(sticker.id, from: id)
        again.removeCollection(id)
        XCTAssertNil(again.collection(id))
        await again.finishSaving()
    }

    func testStickerStartsAtItsOwnCorner() throws {
        let sticker = try XCTUnwrap(Sticker(items: [PageItem(
            frame: CGRect(x: 300, y: 400, width: 40, height: 30), content: .shape(ShapeItem(kind: .rectangle)))]))
        XCTAssertLessThan(sticker.page.items[0].frame.minX, 4)
        XCTAssertEqual(sticker.page.size.width, 40, accuracy: 6)
        XCTAssertNil(Sticker(items: []))
    }
}
