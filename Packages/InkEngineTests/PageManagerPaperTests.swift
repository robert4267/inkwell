import CoreContracts
@testable import DocumentStore
import XCTest

/// A turned page shows its printed paper turned.
final class PageManagerPaperTests: XCTestCase {
    private static let size = CGSize(width: 320, height: 448)

    private func page(_ kind: PaperTemplate.Kind, turns: Int) -> PageDocument {
        let size = Self.size, isSideways = turns % 2 == 1
        return PageDocument(size: isSideways ? CGSize(width: size.height, height: size.width) : size,
                            paper: Paper(template: PaperTemplate(kind: kind), quarterTurns: turns))
    }

    /// Fraction of pixels further than `tolerance` from the upright drawing turned by hand.
    private func difference(_ kind: PaperTemplate.Kind, turns: Int, tolerance: Int) throws -> Double {
        let upright = try BackdropShot(page(kind, turns: 0)), turned = try BackdropShot(page(kind, turns: turns))
        XCTAssertEqual(turned.width, turns % 2 == 1 ? upright.height : upright.width)
        XCTAssertEqual(turned.height, turns % 2 == 1 ? upright.width : upright.height)
        var different = 0
        for y in 0..<upright.height {
            for x in 0..<upright.width {
                let place = switch turns {
                case 1: (x: upright.height - 1 - y, y: x)
                case 2: (x: upright.width - 1 - x, y: upright.height - 1 - y)
                default: (x: y, y: upright.width - 1 - x)
                }
                if BackdropShot.distance(upright.pixel(x, y), turned.pixel(place.x, place.y)) > tolerance {
                    different += 1
                }
            }
        }
        return Double(different) / Double(upright.width * upright.height)
    }

    func testTurnedLinesEqualTheUprightOnesTurned() throws {
        for kind in [PaperTemplate.Kind.ruledMargin, .ruledWide, .smallSquares, .music] {
            for turns in 1...3 {
                XCTAssertLessThan(try difference(kind, turns: turns, tolerance: 8), 0.001, "\(kind) \(turns)")
            }
        }
    }

    /// Letters and curves get slightly different edges when they are drawn sideways.
    func testTurnedFormsEqualTheUprightOnesTurned() throws {
        for kind in [PaperTemplate.Kind.cornell, .weeklyPlanner, .hexagons] {
            for turns in 1...3 {
                XCTAssertLessThan(try difference(kind, turns: turns, tolerance: 60), 0.01, "\(kind) \(turns)")
            }
        }
    }

    func testATurnedMarginLiesAlongTheTop() throws {
        // Upright, the red margin line runs down the left side.
        func isRed(_ pixel: SIMD3<Int>) -> Bool { pixel.x - pixel.y > 40 }
        let shot = try BackdropShot(page(.ruledMargin, turns: 1))
        let column = (0..<shot.height).filter { isRed(shot.pixel(shot.width / 2 + 3, $0)) }
        XCTAssertFalse(column.isEmpty)
        XCTAssertTrue(column.allSatisfy { $0 < shot.height / 2 })
    }

    func testDrawingATurnedPageInTilesLeavesNoSeams() throws {
        for turns in 1...3 {
            XCTAssertLessThan(try BackdropShot.seams(page(.cornell, turns: turns), scale: 1), 0.001, "\(turns)")
        }
    }
}
