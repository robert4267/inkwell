import CoreContracts
@testable import InkEngine
import UIKit
import XCTest

final class CameraGlideTests: XCTestCase {
    private func assertEqual(_ a: PageTransform, _ b: PageTransform, accuracy: CGFloat = 0.001,
                             line: UInt = #line) {
        XCTAssertEqual(a.zoom, b.zoom, accuracy: accuracy, line: line)
        XCTAssertEqual(a.origin.x, b.origin.x, accuracy: accuracy, line: line)
        XCTAssertEqual(a.origin.y, b.origin.y, accuracy: accuracy, line: line)
    }

    private func transform(_ zoom: CGFloat, placing point: CGPoint, at anchor: CGPoint) -> PageTransform {
        PageTransform(zoom: zoom, origin: CGPoint(x: anchor.x - point.x * zoom, y: anchor.y - point.y * zoom))
    }

    func testGoesFromOneToTheOtherAndKeepsTheCommonPoint() {
        let point = CGPoint(x: 200, y: 300), anchor = CGPoint(x: 250, y: 350)
        let from = transform(1, placing: point, at: anchor), to = transform(4, placing: point, at: anchor)
        let glide = CameraGlide(from: from, to: to, at: 10)
        assertEqual(glide.applied(to: to, at: 10), from)
        assertEqual(glide.applied(to: to, at: 12), to)
        for time in [10.05, 10.1, 10.3] {
            let shown = glide.applied(to: to, at: time).toView(point)
            XCTAssertEqual(shown.x, anchor.x, accuracy: 0.001)
            XCTAssertEqual(shown.y, anchor.y, accuracy: 0.001)
        }
        XCTAssertFalse(glide.isAtRest(at: 10))
        XCTAssertFalse(glide.isAtRest(at: 10.1))
        XCTAssertTrue(glide.isAtRest(at: 11))
    }

    func testAnInterruptedGlideKeepsItsSpeed() {
        let a = PageTransform(zoom: 1, origin: .zero)
        let b = PageTransform(zoom: 1, origin: CGPoint(x: -200, y: 0))
        let c = PageTransform(zoom: 1, origin: CGPoint(x: -400, y: 0))
        let first = CameraGlide(from: a, to: b, at: 0)
        let shown = first.applied(to: b, at: 0.1)
        let second = CameraGlide(from: shown, to: c, at: 0.1, after: first)
        assertEqual(second.applied(to: c, at: 0.1), shown)
        let step = 0.0001
        let before = shown.origin.x - first.applied(to: b, at: 0.1 - step).origin.x
        let after = second.applied(to: c, at: 0.1 + step).origin.x - shown.origin.x
        XCTAssertEqual(after / before, 1, accuracy: 0.02)
    }

    func testAMovingTargetIsFollowedOneToOne() {
        let from = PageTransform(zoom: 1, origin: .zero)
        let to = PageTransform(zoom: 1, origin: CGPoint(x: 100, y: 0))
        let moved = PageTransform(zoom: 1, origin: CGPoint(x: 130, y: 5))
        let glide = CameraGlide(from: from, to: to, at: 0)
        let a = glide.applied(to: to, at: 0.08), b = glide.applied(to: moved, at: 0.08)
        XCTAssertEqual(b.origin.x - a.origin.x, 30, accuracy: 0.001)
        XCTAssertEqual(b.origin.y - a.origin.y, 5, accuracy: 0.001)
    }

    func testSpringSpeedMatchesItsPath() {
        let spring = Spring(displacement: 120, velocity: -700)
        for time in [0, 0.05, 0.2] as [CGFloat] {
            let slope = (spring.value(at: time + 0.0001) - spring.value(at: time)) / 0.0001
            XCTAssertEqual(spring.velocity(at: time), slope, accuracy: 5)
        }
    }

    func testPinchCarriesOnAndSnapsToTheWholePage() {
        let view = ViewportGeometry(viewSize: CGSize(width: 600, height: 800),
                                    pageSize: CGSize(width: 600, height: 800))
        XCTAssertEqual(PinchRules.rate(velocity: 0.2, scale: 1), 0, "held still before letting go")
        XCTAssertEqual(PinchRules.rate(velocity: 2, scale: 2), 1)
        XCTAssertEqual(PinchRules.rate(velocity: 1000, scale: 1), 5)
        XCTAssertEqual(PinchRules.rate(velocity: .nan, scale: 1), 0)
        XCTAssertEqual(PinchRules.restingZoom(from: 2, rate: 0, in: view), 2)
        XCTAssertEqual(PinchRules.restingZoom(from: 2, rate: 2, in: view), 2.2, accuracy: 0.001)
        XCTAssertEqual(PinchRules.restingZoom(from: 7.9, rate: 5, in: view), 8)
        XCTAssertEqual(PinchRules.restingZoom(from: 1.03, rate: 0, in: view), 1)
        XCTAssertEqual(PinchRules.restingZoom(from: 1.1, rate: 0, in: view), 1.1)
    }

    func testDoubleTapGoesToThePageWidthInLandscape() {
        let page = CGSize(width: 595, height: 842)
        let landscape = ViewportGeometry(viewSize: CGSize(width: 1180, height: 760), pageSize: page)
        XCTAssertEqual(landscape.closerZoom, 1180 / 595, accuracy: 0.0001)
        let portrait = ViewportGeometry(viewSize: CGSize(width: 820, height: 1120), pageSize: page)
        XCTAssertEqual(portrait.closerZoom, portrait.fitPageZoom * 2, accuracy: 0.0001)
    }

    func testThrowingAPageBackAlwaysWins() {
        XCTAssertFalse(PageTurnRules.commits(distance: 700, velocity: -500, extent: 800))
        XCTAssertTrue(PageTurnRules.commits(distance: 700, velocity: -50, extent: 800))
    }

    func testResistedSpeedMatchesTheRubberBand() {
        let slope = (PageTurnRules.resisted(150.01, extent: 800) - PageTurnRules.resisted(150, extent: 800)) / 0.01
        XCTAssertEqual(PageTurnRules.resistedShare(at: 150, extent: 800), slope, accuracy: 0.001)
    }
}

@MainActor
final class ViewportMotionTests: XCTestCase {
    private final class Reader: ViewportDelegate {
        let pages: Int
        var current = 0
        var transforms: [PageTransform] = []

        init(pages: Int) { self.pages = pages }

        func viewport(_ viewport: ViewportController, didChange transform: PageTransform) {
            transforms.append(transform)
        }

        func viewport(_ viewport: ViewportController, neighbourAt turn: PageTurn) -> NeighbourPage? {
            let index = turn == .next ? current + 1 : current - 1
            guard index >= 0, index < pages else { return nil }
            return NeighbourPage(size: CGSize(width: 600, height: 800), paper: .white)
        }

        func viewport(_ viewport: ViewportController, pictureOf turn: PageTurn,
                      scale: CGFloat) async -> UIImage? { nil }

        func viewport(_ viewport: ViewportController, didTurn turn: PageTurn) {
            current += turn == .next ? 1 : -1
        }

        func viewportDidRequestPage(_ viewport: ViewportController) {}
    }

    private func makeViewport(_ reader: Reader) throws -> ViewportController {
        try XCTSkipIf(UIAccessibility.isReduceMotionEnabled, "Nothing glides")
        let viewport = ViewportController()
        viewport.delegate = reader
        viewport.showPage(size: CGSize(width: 600, height: 800))
        viewport.layout(in: CGSize(width: 600, height: 800))
        reader.transforms = []
        return viewport
    }

    private func settle(_ viewport: ViewportController) async throws {
        for _ in 0..<300 where viewport.isMoving { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(viewport.isMoving)
    }

    func testZoomGlidesAndArrivesExactly() async throws {
        let reader = Reader(pages: 1)
        let viewport = try makeViewport(reader)
        viewport.setZoom(3, around: CGPoint(x: 300, y: 400))
        XCTAssertLessThan(viewport.zoom, 3)
        try await settle(viewport)
        XCTAssertEqual(viewport.zoom, 3, accuracy: 0.0001)
        XCTAssertEqual(reader.transforms.last, viewport.transform)
        for (a, b) in zip(reader.transforms, reader.transforms.dropFirst()) {
            XCTAssertLessThanOrEqual(a.zoom, b.zoom + 0.0001, "never steps back")
        }
    }

    func testANewViewSizeGlidesToTheNewFit() async throws {
        let reader = Reader(pages: 1)
        let viewport = try makeViewport(reader)
        viewport.layout(in: CGSize(width: 300, height: 800))
        let first = try XCTUnwrap(reader.transforms.first, "the canvas has its new size already")
        XCTAssertEqual(first.origin.x, -150, accuracy: 5, "the page keeps its middle")
        XCTAssertGreaterThan(first.zoom, 0.9)
        try await settle(viewport)
        XCTAssertEqual(viewport.zoom, 0.5, accuracy: 0.0001)
        XCTAssertEqual(viewport.transform.origin.x, 0, accuracy: 0.5)
        XCTAssertEqual(viewport.transform.origin.y, 200, accuracy: 0.5)
        XCTAssertEqual(reader.transforms.last, viewport.transform)
    }

    func testThePencilStopsTheZoomWhereItIsSeen() throws {
        let reader = Reader(pages: 1)
        let viewport = try makeViewport(reader)
        viewport.setZoom(4)
        let seen = viewport.transform
        viewport.pencilDidLand()
        XCTAssertFalse(viewport.isMoving)
        XCTAssertLessThan(viewport.zoom, 3.5)
        XCTAssertEqual(viewport.zoom, seen.zoom, accuracy: 0.5)
    }

    func testTurningAgainDuringATurnCountsBoth() async throws {
        let reader = Reader(pages: 3)
        let viewport = try makeViewport(reader)
        XCTAssertTrue(viewport.turnPage(.next))
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertTrue(viewport.turnPage(.next))
        XCTAssertEqual(reader.current, 1)
        try await settle(viewport)
        XCTAssertEqual(reader.current, 2)
        XCTAssertEqual(viewport.transform.origin.x, 0, accuracy: 0.5)
        XCTAssertEqual(viewport.zoom, 1, accuracy: 0.001)
    }

    func testANewPageIsNotShownAtTheOldPlace() async throws {
        let reader = Reader(pages: 2)
        let viewport = try makeViewport(reader)
        viewport.turnPage(.next)
        try await settle(viewport)
        XCTAssertEqual(reader.current, 1)
        XCTAssertEqual(viewport.transform.origin.x, 0, accuracy: 0.5)
    }
}
