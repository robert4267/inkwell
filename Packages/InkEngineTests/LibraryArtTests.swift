import CoreContracts
import CoreGraphics
@testable import UI
import UIKit
import XCTest

final class LibraryArtTests: XCTestCase {
    private func pixels(_ sheet: CGSize, _ draw: (CGContext) -> Void) throws -> [UInt8] {
        let width = Int(sheet.width), height = Int(sheet.height)
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.translateBy(x: 0, y: sheet.height)
        context.scaleBy(x: 1, y: -1)
        draw(context)
        let data = try XCTUnwrap(context.data)
        return Array(UnsafeRawBufferPointer(start: data, count: width * height * 4))
    }

    private func cover(_ style: CoverDesign.Style, _ tint: CoverDesign.Tint) throws -> [UInt8] {
        try pixels(CoverPainter.sheet) { CoverPainter.draw(CoverDesign(style: style, tint: tint), in: $0) }
    }

    private func folder(_ tint: FolderLook.Tint, _ icon: FolderLook.Icon) throws -> [UInt8] {
        try pixels(FolderPainter.sheet) { FolderPainter.draw(FolderLook(tint: tint, icon: icon), in: $0) }
    }

    func testEveryCoverDrawsItsOwnPicture() throws {
        for tint in CoverDesign.Tint.allCases {
            var seen: Set<[UInt8]> = []
            for style in CoverDesign.Style.allCases {
                let isNew = seen.insert(try cover(style, tint)).inserted
                XCTAssertTrue(isNew, "\(style) in \(tint)")
            }
        }
        let plain = try CoverDesign.Tint.allCases.map { try cover(.plain, $0) }
        XCTAssertEqual(Set(plain).count, CoverDesign.Tint.allCases.count)
    }

    func testEveryFolderDrawsItsOwnPicture() throws {
        let icons = try FolderLook.Icon.allCases.map { try folder(.blue, $0) }
        XCTAssertEqual(Set(icons).count, FolderLook.Icon.allCases.count)
        let tints = try FolderLook.Tint.allCases.map { try folder($0, .none) }
        XCTAssertEqual(Set(tints).count, FolderLook.Tint.allCases.count)
    }

    func testIconsStayInTheirSquare() {
        let square = CGRect(x: 0, y: 0, width: 24, height: 24)
        for icon in FolderLook.Icon.allCases where icon != .none {
            let box = PathNotation.path(icon.notation).boundingBoxOfPath
            XCTAssertTrue(square.contains(box), "\(icon): \(box)")
            XCTAssertGreaterThan(max(box.width, box.height), 12, "\(icon)")
        }
    }

    // MARK: Path notation

    private func assertBox(_ notation: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat,
                           line: UInt = #line) {
        let box = PathNotation.path(notation).boundingBoxOfPath
        XCTAssertEqual(box.minX, x, accuracy: 0.01, line: line)
        XCTAssertEqual(box.minY, y, accuracy: 0.01, line: line)
        XCTAssertEqual(box.width, width, accuracy: 0.01, line: line)
        XCTAssertEqual(box.height, height, accuracy: 0.01, line: line)
    }

    func testNumbersMayStickTogether() {
        assertBox("M-6-3L2-6L7 1L1 6L-5 4z", -6, -6, 13, 12)
        assertBox("M1.5.5l.8-.25", 1.5, 0.25, 0.8, 0.25)
    }

    func testArcsAreCircles() {
        assertBox("M12 3a9 9 0 100 18a9 9 0 000-18", 3, 3, 18, 18)
        // Above the line for a clockwise half circle that starts at the left.
        assertBox("M38 100a14 14 0 0128 0", 38, 86, 28, 14)
        // The large way round, with flags that stick to the next number.
        assertBox("M10 0A10 10 0 110 10", 0, 0, 20, 20)
    }

    func testSmoothCurvesMirrorTheControlPoint() {
        assertBox("M0 0q10-10 20 0t20 0", 0, -5, 40, 10)
    }

    // MARK: Pictures

    @MainActor
    func testPicturesAreKept() {
        let design = CoverDesign(style: .cat, tint: .mint)
        XCTAssertTrue(LibraryArt.picture(of: design) === LibraryArt.picture(of: design))
        XCTAssertEqual(LibraryArt.picture(of: FolderLook()).size, CGSize(width: 400, height: 320))
    }

    func testEverySymbolExists() {
        for icon in LibraryIcon.allCases { XCTAssertNotNil(UIImage(systemName: icon.rawValue), icon.rawValue) }
    }

    /// One sheet with all covers and folders for the previews.
    @MainActor
    func testPicture() throws {
        let covers = CoverDesign.Style.allCases, icons = FolderLook.Icon.allCases
        let sheet = UIGraphicsImageRenderer(size: CGSize(width: 1000, height: 920)).image { drawing in
            UIColor.white.setFill()
            drawing.fill(CGRect(x: 0, y: 0, width: 1000, height: 920))
            for (i, style) in covers.enumerated() {
                let tint = CoverDesign.Tint.allCases[i % CoverDesign.Tint.allCases.count]
                LibraryArt.picture(of: CoverDesign(style: style, tint: tint))
                    .draw(in: CGRect(x: 14 + CGFloat(i % 7) * 140, y: 14 + CGFloat(i / 7) * 180, width: 120, height: 162))
            }
            for (i, icon) in icons.enumerated() {
                let tint = FolderLook.Tint.allCases[i % FolderLook.Tint.allCases.count]
                LibraryArt.picture(of: FolderLook(tint: tint, icon: icon))
                    .draw(in: CGRect(x: 14 + CGFloat(i % 8) * 122, y: 570 + CGFloat(i / 8) * 104, width: 112, height: 90))
            }
        }
        try BackdropShot.savePreview(try XCTUnwrap(sheet.cgImage), name: "library-art")
    }
}
