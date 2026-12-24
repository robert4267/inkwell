import CoreContracts
@testable import UI
import XCTest

final class RulerGeometryTests: XCTestCase {
    private let quarter = CGFloat.pi / 2

    func testMarksAreTrueToThePage() {
        let cm = RulerScale.marks(.centimetre, in: 0...RulerUnit.centimetre.length, zoom: 4)
        XCTAssertEqual(cm.count, 301)
        XCTAssertEqual(cm[10].position, 28.3465, accuracy: 0.001)
        XCTAssertEqual(cm[10], RulerMark(position: cm[10].position, size: .unit, number: 1))
        XCTAssertEqual(cm[5].size, .half)
        XCTAssertEqual(cm[6].size, .small)
        XCTAssertNil(cm[6].number)
        let inches = RulerScale.marks(.inch, in: 0...RulerUnit.inch.length, zoom: 4)
        XCTAssertEqual(inches.count, 193)
        XCTAssertEqual(inches[16].position, 72, accuracy: 0.001)
        XCTAssertEqual(inches.last?.number, 12)
    }

    func testMarksThinOutWhenSmallButStayInPlace() {
        for unit in RulerUnit.allCases {
            for zoom: CGFloat in [0.3, 0.7, 1, 2, 8] {
                let marks = RulerScale.marks(unit, in: 0...unit.length, zoom: zoom)
                XCTAssertGreaterThanOrEqual((marks[1].position - marks[0].position) * zoom, RulerScale.closest - 0.001)
                XCTAssertEqual(marks.compactMap(\.number), Array(0...unit.count))
            }
        }
    }

    func testOnlyVisibleMarks() {
        let marks = RulerScale.marks(.centimetre, in: 100...200, zoom: 4)
        XCTAssertTrue(marks.allSatisfy { $0.position > 99.9 && $0.position < 200.1 })
        XCTAssertEqual(marks.compactMap(\.number), [4, 5, 6, 7])
        XCTAssertTrue(RulerScale.marks(.centimetre, in: -50 ... -10, zoom: 4).isEmpty)
    }

    func testAngleReadout() {
        XCTAssertEqual(RulerAngle.text(0), "0°")
        XCTAssertEqual(RulerAngle.text(-.pi / 4), "45°")
        XCTAssertEqual(RulerAngle.text(.pi / 4), "135°")
        XCTAssertEqual(RulerAngle.text(.pi), "0°")
        XCTAssertEqual(RulerAngle.text(RulerAngle.radians(12.5)), "12.5°")
        XCTAssertEqual(RulerAngle.degrees(0.00001), 0)
    }

    func testAngleSnapping() {
        let degree = CGFloat.pi / 180
        XCTAssertEqual(RulerAngle.snapped(47 * degree), 45 * degree, accuracy: 0.0001)
        XCTAssertEqual(RulerAngle.snapped(-13 * degree), -15 * degree, accuracy: 0.0001)
        XCTAssertEqual(RulerAngle.snapped(1 * degree), 0, accuracy: 0.0001)
        XCTAssertEqual(RulerAngle.snapped(361 * degree), 360 * degree, accuracy: 0.0001)
        XCTAssertEqual(RulerAngle.snapped(50 * degree), 50 * degree, accuracy: 0.0001)
        XCTAssertEqual(RulerAngle.snapped(47.51 * degree), 45.02 * degree, accuracy: 0.0001, "lets go without a step")
        XCTAssertEqual(RulerAngle.snapped(41 * degree), 42 * degree, accuracy: 0.0001)
    }

    func testTypedAngles() throws {
        XCTAssertEqual(RulerAngle.degrees(try XCTUnwrap(RulerAngle.parse(" 37,5° "))), 37.5, accuracy: 0.001)
        XCTAssertEqual(RulerAngle.degrees(try XCTUnwrap(RulerAngle.parse("-30"))), 150, accuracy: 0.001)
        XCTAssertNil(RulerAngle.parse(""))
        XCTAssertNil(RulerAngle.parse("abc"))
        XCTAssertNil(RulerAngle.parse("nan"))
        XCTAssertNil(RulerAngle.parse("1000"))
    }

    func testTextIsNeverUpsideDown() {
        for degrees in stride(from: CGFloat(-720), through: 720, by: 25) {
            let upright = RulerAngle.upright(degrees * .pi / 180)
            XCTAssertLessThanOrEqual(abs(upright), quarter + 0.0001)
            XCTAssertEqual(sin(upright - degrees * .pi / 180), 0, accuracy: 0.0001)
        }
    }

    func testTouchesOnTheBodyOnly() {
        let ruler = RulerEdge(center: CGPoint(x: 300, y: 400), angle: quarter, thickness: 40)
        XCTAssertTrue(ruler.contains(CGPoint(x: 315, y: 600), length: 500))
        XCTAssertFalse(ruler.contains(CGPoint(x: 325, y: 600), length: 500))
        XCTAssertFalse(ruler.contains(CGPoint(x: 300, y: 660), length: 500))
    }

    func testTurningKeepsThePivotInPlace() {
        let ruler = RulerEdge(center: CGPoint(x: 100, y: 100), angle: 0, thickness: 40)
        let pivot = CGPoint(x: 160, y: 110)
        let turned = ruler.moved(by: .zero, rotation: quarter, around: pivot)
        XCTAssertEqual(turned.angle, quarter)
        XCTAssertEqual(turned.local(pivot).x, 60, accuracy: 0.001)
        XCTAssertEqual(turned.local(pivot).y, 10, accuracy: 0.001)
        let moved = ruler.moved(by: CGVector(dx: 5, dy: -7), rotation: 0, around: pivot)
        XCTAssertEqual(moved.center.x, 105, accuracy: 0.001)
        XCTAssertEqual(moved.center.y, 93, accuracy: 0.001)
    }

    func testBodyKeepsItsHeightOnScreen() {
        for zoom: CGFloat in [0.5, 1, 4] {
            XCTAssertEqual(RulerEdge.level(at: .zero, zoom: zoom).thickness * zoom, 88, accuracy: 0.001)
        }
    }
}
