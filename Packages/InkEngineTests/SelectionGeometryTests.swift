import CoreContracts
import CoreGraphics
import XCTest
@testable import UI

@MainActor
final class SelectionGeometryTests: XCTestCase {
    private let rect = CGRect(x: 100, y: 200, width: 120, height: 80)
    private let all = Set(SelectionHandle.corners + SelectionHandle.sides + [.rotate])
    private let cameras = [PageTransform(zoom: 0.5, origin: CGPoint(x: 40, y: 10)),
                           PageTransform(zoom: 1, origin: .zero),
                           PageTransform(zoom: 4, origin: CGPoint(x: -300, y: -700))]

    private func frame(_ rotation: CGFloat = 0) -> SelectionFrame {
        SelectionFrame(rect: rect, rotation: rotation, handles: all)
    }

    private func assertClose(_ a: CGPoint?, _ b: CGPoint?, _ tolerance: CGFloat = 0.01, line: UInt = #line) throws {
        let a = try XCTUnwrap(a, line: line), b = try XCTUnwrap(b, line: line)
        XCTAssertEqual(a.x, b.x, accuracy: tolerance, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: tolerance, line: line)
    }

    /// Where a finger that lands on a handle and moves by `drag` view points takes that handle.
    func testDraggedHandlesFollowTheFingerAtEveryZoomAndRotation() throws {
        let pairs: [(SelectionHandle, SelectionHandle)] = [(.right, .left), (.bottom, .top), (.left, .right), (.top, .bottom)]
        for camera in cameras {
            for rotation in [0, 0.4, 2.5] as [CGFloat] {
                let frame = self.frame(rotation)
                let before = SelectionQuad(corners: frame.quad(moved: .identity, camera: camera).corners, ends: [],
                                           handles: all)
                for (handle, opposite) in pairs {
                    // The middle of a side exists in the geometry even where it is too short to show.
                    let unit = try XCTUnwrap(handle.unit)
                    let outward = CGPoint(x: unit.x * 2 - 1, y: unit.y * 2 - 1)
                        .applying(CGAffineTransform(rotationAngle: rotation))
                    let travel = CGVector(dx: outward.x * 20, dy: outward.y * 20)
                    let change = frame.resizing(handle, by: travel, minimum: 16)
                    let after = frame.quad(moved: change, camera: camera)
                    let moved = middle(of: handle, after), start = middle(of: handle, before)
                    try assertClose(moved, CGPoint(x: start.x + travel.dx * camera.zoom,
                                                   y: start.y + travel.dy * camera.zoom))
                    try assertClose(middle(of: opposite, after), middle(of: opposite, before))
                }
            }
        }
    }

    private func middle(of handle: SelectionHandle, _ quad: SelectionQuad) -> CGPoint {
        let c = quad.corners
        let first: Int
        switch handle {
        case .top: first = 0
        case .right: first = 1
        case .bottom: first = 2
        default: first = 3
        }
        let a = c[first], b = c[(first + 1) % 4]
        return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    }

    func testCornersKeepProportionsAndTheOppositeCorner() throws {
        for rotation in [0, -0.7] as [CGFloat] {
            let frame = self.frame(rotation)
            let diagonal = CGPoint(x: rect.width, y: rect.height).applying(CGAffineTransform(rotationAngle: rotation))
            let change = frame.resizing(.bottomRight, by: CGVector(dx: diagonal.x / 2, dy: diagonal.y / 2), minimum: 16)
            let before = frame.quad(moved: .identity, camera: .identity), after = frame.quad(moved: change, camera: .identity)
            try assertClose(after.corners[0], before.corners[0])
            XCTAssertEqual(after.width, rect.width * 1.5, accuracy: 0.01)
            XCTAssertEqual(after.height, rect.height * 1.5, accuracy: 0.01)
        }
    }

    func testResizingStopsAtTheMinimum() {
        let frame = self.frame()
        let small = frame.quad(moved: frame.resizing(.bottomRight, by: CGVector(dx: -500, dy: -500), minimum: 16),
                               camera: .identity)
        XCTAssertEqual(small.width, 16, accuracy: 0.01)
        let thin = frame.quad(moved: frame.resizing(.left, by: CGVector(dx: 500, dy: 0), minimum: 16), camera: .identity)
        XCTAssertEqual(thin.width, 16, accuracy: 0.01)
        XCTAssertEqual(thin.height, rect.height, accuracy: 0.01)
    }

    func testRotationSnapsToFifteenDegreesAndLevel() {
        let degree = CGFloat.pi / 180
        XCTAssertEqual(SelectionFrame.snapped(3.5 * degree).angle, 0, accuracy: 1e-9)
        XCTAssertEqual(SelectionFrame.snapped(46.5 * degree).angle, 45 * degree, accuracy: 1e-9)
        XCTAssertFalse(SelectionFrame.snapped(37 * degree).isSnapped)

        let frame = self.frame(10 * degree)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let start = CGPoint(x: center.x + 100, y: center.y)
        let end = CGPoint(x: center.x + 100 * cos(50 * degree), y: center.y + 100 * sin(50 * degree))
        let turn = frame.rotating(from: start, to: end)
        XCTAssertTrue(turn.isSnapped)
        XCTAssertEqual(atan2(turn.transform.b, turn.transform.a), 50 * degree, accuracy: 1e-6)
        let kept = center.applying(turn.transform)
        XCTAssertEqual(kept.x, center.x, accuracy: 0.001)
        XCTAssertEqual(kept.y, center.y, accuracy: 0.001)
    }

    func testPinchKeepsTheFingersInPlace() {
        let old = (CGPoint(x: 10, y: 10), CGPoint(x: 50, y: 10)), new = (CGPoint(x: 0, y: 20), CGPoint(x: 80, y: 20))
        let change = SelectionView.pinch(from: old, to: new)
        XCTAssertEqual(change.a, 2, accuracy: 0.001)
        XCTAssertEqual(old.0.applying(change).x, new.0.x, accuracy: 0.001)
        XCTAssertEqual(old.1.applying(change).y, new.1.y, accuracy: 0.001)
    }

    // MARK: Hit areas

    func testTouchesOutsideFallThrough() throws {
        for camera in cameras {
            for rotation in [0, 0.6] as [CGFloat] {
                let quad = frame(rotation).quad(moved: .identity, camera: camera)
                XCTAssertEqual(quad.hit(quad.center), .body)
                let corner = quad.corners[0], center = quad.center
                let length = hypot(corner.x - center.x, corner.y - center.y)
                let ux = (corner.x - center.x) / length, uy = (corner.y - center.y) / length
                XCTAssertEqual(quad.hit(CGPoint(x: corner.x + ux * 10, y: corner.y + uy * 10)), .topLeft)
                XCTAssertNil(quad.hit(CGPoint(x: corner.x + ux * 60, y: corner.y + uy * 60)))
                XCTAssertEqual(quad.hit(try XCTUnwrap(quad.position(of: .rotate))), .rotate)
            }
        }
    }

    func testSmallSelectionCanStillBeMoved() {
        let quad = SelectionFrame(rect: CGRect(x: 50, y: 50, width: 12, height: 2)).quad(moved: .identity, camera: .identity)
        XCTAssertEqual(quad.hit(CGPoint(x: 56, y: 40)), .body)
        XCTAssertNil(quad.hit(CGPoint(x: 56, y: 5)))
    }

    func testConnectorShowsItsEndsOnly() {
        let quad = SelectionFrame(rect: CGRect(x: 0, y: 0, width: 200, height: 200), handles: [.start, .end],
                                  ends: [.zero, CGPoint(x: 200, y: 200)]).quad(moved: .identity, camera: .identity)
        XCTAssertEqual(quad.hit(CGPoint(x: 3, y: 3)), .start)
        XCTAssertEqual(quad.hit(CGPoint(x: 198, y: 199)), .end)
        XCTAssertEqual(quad.hit(CGPoint(x: 100, y: 105)), .body)
        XCTAssertNil(quad.hit(CGPoint(x: 180, y: 20)))
    }

    func testRotatedItemKeepsItsOwnFrame() throws {
        let item = PageItem(frame: rect, rotation: 0.5, content: .shape(ShapeItem(kind: .rectangle)))
        let page = PageDocument(size: CGSize(width: 600, height: 800), items: [item])
        let found = try XCTUnwrap(SelectionFrame(PageSelection(strokes: [], items: [item.id], bounds: item.bounds), in: page))
        XCTAssertEqual(found.rotation, 0.5)
        XCTAssertEqual(found.rect.width, rect.width, accuracy: 0.001)
        XCTAssertTrue(found.handles.contains(.right))
    }

    // MARK: Snapping

    func testSnapsToThePageCentreAndToOtherItems() {
        let page = CGSize(width: 600, height: 800)
        let near = CGRect(x: 253, y: 100, width: 100, height: 50)
        let centred = Snapping.align(near, with: [], page: page, reach: 6)
        XCTAssertEqual(centred.offset.dx, -3, accuracy: 0.001)
        XCTAssertEqual(centred.offset.dy, 0)
        XCTAssertEqual(centred.guides.count, 1)

        let other = CGRect(x: 40, y: 98, width: 70, height: 90)
        let aligned = Snapping.align(CGRect(x: 160, y: 100, width: 30, height: 20), with: [other], page: page, reach: 6)
        XCTAssertEqual(aligned.offset.dy, -2, accuracy: 0.001)
        XCTAssertEqual(aligned.offset.dx, 0)

        let free = Snapping.align(CGRect(x: 160, y: 300, width: 30, height: 20), with: [other], page: page, reach: 6)
        XCTAssertTrue(free.guides.isEmpty)
        XCTAssertEqual(free.offset, .zero)
    }

    func testMenuStaysOnTheCanvas() {
        let canvas = CGSize(width: 320, height: 700), size = CGSize(width: 300, height: 52)
        for target in [CGRect(x: 0, y: 300, width: 40, height: 40), CGRect(x: 280, y: 10, width: 40, height: 40),
                       CGRect(x: -500, y: -500, width: 2000, height: 2000)] {
            let center = MenuPlacement.center(for: size, near: target, in: canvas)
            XCTAssertGreaterThanOrEqual(center.x - 150, 0)
            XCTAssertLessThanOrEqual(center.x + 150, canvas.width)
            XCTAssertGreaterThanOrEqual(center.y - 26, 0)
            XCTAssertLessThanOrEqual(center.y + 26, canvas.height)
        }
    }

    // MARK: Previews

    func testLinesFollowTheItemTheyHoldOnTo() throws {
        let shape = PageItem(frame: rect, content: .shape(ShapeItem(kind: .rectangle)))
        let line = PageItem(frame: CGRect(x: 220, y: 240, width: 100, height: 60), content: .shape(
            ShapeItem(kind: .arrow, startItem: shape.id)))
        let page = PageDocument(size: CGSize(width: 600, height: 800), items: [shape, line])
        let preview = SelectionPreview(PageSelection(strokes: [], items: [shape.id], bounds: rect), in: page)
        XCTAssertEqual(preview.followers, [line.id])
        let moved = preview.moved(by: CGAffineTransform(translationX: 10, y: 20))
        let after = try XCTUnwrap(moved.items.first { $0.id == line.id })
        try assertClose(after.frame.origin, CGPoint(x: 230, y: 260))
    }
}
