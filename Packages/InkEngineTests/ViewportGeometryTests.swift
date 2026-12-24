import CoreContracts
@testable import InkEngine
import UIKit
import XCTest

final class ViewportGeometryTests: XCTestCase {
    private let page = CGSize(width: 600, height: 800)

    private func geometry(_ width: CGFloat, _ height: CGFloat, inset: CGFloat = 0) -> ViewportGeometry {
        ViewportGeometry(viewSize: CGSize(width: width, height: height), pageSize: page, bottomInset: inset)
    }

    private func assertEqual(_ a: CGPoint, _ b: CGPoint, line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: 0.001, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: 0.001, line: line)
    }

    func testZoomLimits() {
        let wide = geometry(1200, 800)
        XCTAssertEqual(wide.fitPageZoom, 1)
        XCTAssertEqual(wide.fitWidthZoom, 2)
        XCTAssertEqual(wide.clampedZoom(0.2), 1)
        XCTAssertEqual(wide.clampedZoom(20), 8)
        XCTAssertTrue(wide.fitsPage(at: 1))
        XCTAssertFalse(wide.fitsPage(at: 1.1))
        XCTAssertFalse(ViewportGeometry().isReady)
    }

    func testSmallPageIsCentred() {
        let wide = geometry(1200, 800)
        let offset = wide.clampedOffset(CGPoint(x: 500, y: -90), zoom: 1)
        let transform = wide.transform(offset: offset, zoom: 1)
        assertEqual(transform.origin, CGPoint(x: 300, y: 0))
        XCTAssertEqual(transform.zoom, 1)
    }

    func testLargePageStopsAtItsEdges() {
        let view = geometry(600, 800)
        assertEqual(view.clampedOffset(CGPoint(x: 9999, y: 9999), zoom: 2), CGPoint(x: 600, y: 800))
        assertEqual(view.clampedOffset(CGPoint(x: -5, y: -5), zoom: 2), .zero)
        let past = view.overscroll(CGPoint(x: 630, y: -10), zoom: 2)
        XCTAssertEqual(past.dx, 30, accuracy: 0.001)
        XCTAssertEqual(past.dy, -10, accuracy: 0.001)
    }

    func testBottomInsetLetsThePageScrollClearOfIt() {
        let view = geometry(600, 800, inset: 300)
        XCTAssertEqual(view.fitPageZoom, 1, "the zoom does not change")
        assertEqual(view.clampedOffset(CGPoint(x: 0, y: 9999), zoom: 1), CGPoint(x: 0, y: 300))
        assertEqual(view.visibleCenter, CGPoint(x: 300, y: 250))
    }

    func testAnchorStaysPut() {
        let view = geometry(600, 800)
        let point = CGPoint(x: 123, y: 456)
        let anchor = CGPoint(x: 300, y: 200)
        for zoom: CGFloat in [1, 2.5, 8] {
            let offset = view.offset(placing: point, at: anchor, zoom: zoom)
            assertEqual(view.transform(offset: offset, zoom: zoom).toView(point), anchor)
        }
    }

    func testRevealScrollsAsLittleAsPossible() {
        let view = geometry(600, 800)
        let start = CGPoint(x: 100, y: 100)
        func reveal(_ rect: CGRect) -> CGPoint {
            view.offset(revealing: rect, from: start, zoom: 2, margin: 10)
        }
        assertEqual(reveal(CGRect(x: 100, y: 100, width: 50, height: 50)), start)
        assertEqual(reveal(CGRect(x: 10, y: 100, width: 50, height: 50)), CGPoint(x: 10, y: 100))
        assertEqual(reveal(CGRect(x: 100, y: 500, width: 50, height: 50)), CGPoint(x: 100, y: 310))
        assertEqual(reveal(CGRect(x: 50, y: 100, width: 500, height: 50)), CGPoint(x: 90, y: 100))
    }

    func testMixedTransformsKeepTheCommonPoint() {
        let view = geometry(600, 800)
        let point = CGPoint(x: 200, y: 300)
        let anchor = CGPoint(x: 250, y: 350)
        let a = view.transform(offset: view.offset(placing: point, at: anchor, zoom: 1), zoom: 1)
        let b = view.transform(offset: view.offset(placing: point, at: anchor, zoom: 4), zoom: 4)
        XCTAssertEqual(a.mixed(with: b, 0), a)
        XCTAssertEqual(a.mixed(with: b, 1), b)
        assertEqual(a.mixed(with: b, 0.3).toView(point), anchor)
    }

    func testLandingUsesTheNearEdge() {
        let view = geometry(600, 800)
        let from = CGPoint(x: 200, y: 300)
        let next = view.landing(on: page, turn: .next, axis: .horizontal, zoom: 2, offset: from)
        XCTAssertEqual(next.zoom, 2)
        assertEqual(next.offset, CGPoint(x: 0, y: 300))
        let previous = view.landing(on: page, turn: .previous, axis: .horizontal, zoom: 2, offset: from)
        assertEqual(previous.offset, CGPoint(x: 600, y: 300))
        let up = view.landing(on: page, turn: .previous, axis: .vertical, zoom: 2, offset: from)
        assertEqual(up.offset, CGPoint(x: 200, y: 800))
        let wide = view.landing(on: CGSize(width: 1200, height: 800), turn: .next, axis: .horizontal,
                                zoom: 1, offset: .zero)
        XCTAssertEqual(wide.zoom, 0.5, "a page shown whole leads to a page shown whole")
        assertEqual(wide.offset, CGPoint(x: 0, y: -200))
    }

    func testPageTurnThresholds() {
        XCTAssertTrue(PageTurnRules.starts(travel: CGVector(dx: -40, dy: 10), axis: .horizontal))
        XCTAssertFalse(PageTurnRules.starts(travel: CGVector(dx: -40, dy: 40), axis: .horizontal))
        XCTAssertTrue(PageTurnRules.starts(travel: CGVector(dx: 0, dy: 40), axis: .vertical))
        XCTAssertTrue(PageTurnRules.commits(distance: 300, velocity: 0, extent: 800))
        XCTAssertFalse(PageTurnRules.commits(distance: 100, velocity: 0, extent: 800))
        XCTAssertTrue(PageTurnRules.commits(distance: 60, velocity: 900, extent: 800), "a flick")
        XCTAssertFalse(PageTurnRules.commits(distance: 300, velocity: -900, extent: 800), "thrown back")
        XCTAssertFalse(PageTurnRules.commits(distance: 0, velocity: 5000, extent: 800))
    }

    func testResistanceGrowsAndCanBeUndone() {
        let near = PageTurnRules.resisted(50, extent: 800)
        let far = PageTurnRules.resisted(100, extent: 800)
        XCTAssertGreaterThan(far, near)
        XCTAssertLessThan(far, near * 2)
        XCTAssertLessThan(PageTurnRules.resisted(1_000_000, extent: 800), 800)
        XCTAssertEqual(PageTurnRules.unresisted(near, extent: 800), 50, accuracy: 0.001)
    }

    func testSpringComesToRest() {
        let spring = Spring(displacement: 200, velocity: 0)
        XCTAssertEqual(spring.value(at: 0), 200)
        XCTAssertGreaterThan(spring.value(at: 0.1), 0)
        XCTAssertLessThan(spring.value(at: 0.1), 200)
        XCTAssertFalse(spring.isAtRest(at: 0, tolerance: 1))
        XCTAssertTrue(spring.isAtRest(at: 1, tolerance: 1))
    }
}

@MainActor
final class ViewportControllerTests: XCTestCase {
    private final class Recorder: ViewportDelegate {
        var pages = 2
        var current = 0
        var transforms: [PageTransform] = []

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

        func viewportDidRequestPage(_ viewport: ViewportController) { pages += 1 }
    }

    private func makeViewport(_ recorder: Recorder) -> ViewportController {
        let viewport = ViewportController()
        viewport.delegate = recorder
        viewport.showPage(size: CGSize(width: 600, height: 800))
        viewport.layout(in: CGSize(width: 600, height: 800))
        return viewport
    }

    func testStartsWithTheWholePage() {
        let recorder = Recorder()
        let viewport = makeViewport(recorder)
        XCTAssertEqual(viewport.zoom, 1, accuracy: 0.001)
        XCTAssertEqual(viewport.zoomReadout, 1, accuracy: 0.001)
        viewport.layout(in: CGSize(width: 1200, height: 800))
        XCTAssertEqual(viewport.zoom, 1, accuracy: 0.001)
        XCTAssertEqual(viewport.zoomReadout, 0.5, accuracy: 0.001)
        XCTAssertEqual(viewport.transform.origin.x, 300, accuracy: 0.5)
        XCTAssertEqual(recorder.transforms.last, viewport.transform)
    }

    func testResizeKeepsTheCentre() {
        let recorder = Recorder()
        let viewport = makeViewport(recorder)
        viewport.reveal(CGRect(x: 290, y: 390, width: 20, height: 20), zoom: 4, animated: false)
        let before = viewport.transform.toPage(CGPoint(x: 300, y: 400))
        XCTAssertEqual(before.x, 300, accuracy: 0.5)
        XCTAssertEqual(before.y, 400, accuracy: 0.5)
        viewport.layout(in: CGSize(width: 400, height: 700))
        let after = viewport.transform.toPage(CGPoint(x: 200, y: 350))
        XCTAssertEqual(viewport.zoom, 4, accuracy: 0.001)
        XCTAssertEqual(after.x, before.x, accuracy: 0.5)
        XCTAssertEqual(after.y, before.y, accuracy: 0.5)
    }

    func testZoomKeepsTheAnchorAndTheLimits() {
        let recorder = Recorder()
        let viewport = makeViewport(recorder)
        let anchor = CGPoint(x: 200, y: 500)
        let point = viewport.transform.toPage(anchor)
        viewport.setZoom(3, around: anchor, animated: false)
        XCTAssertEqual(viewport.transform.toPage(anchor).x, point.x, accuracy: 0.5)
        XCTAssertEqual(viewport.transform.toPage(anchor).y, point.y, accuracy: 0.5)
        viewport.setZoom(100, animated: false)
        XCTAssertEqual(viewport.zoom, 8, accuracy: 0.001)
        viewport.setZoom(0.01, animated: false)
        XCTAssertEqual(viewport.zoom, 1, accuracy: 0.001)
    }

    func testTurningPagesInCode() {
        let recorder = Recorder()
        let viewport = makeViewport(recorder)
        XCTAssertFalse(viewport.turnPage(.previous, animated: false))
        XCTAssertTrue(viewport.turnPage(.next, animated: false))
        XCTAssertEqual(recorder.current, 1)
        XCTAssertFalse(viewport.turnPage(.next, animated: false))
        XCTAssertEqual(viewport.transform.origin.x, 0, accuracy: 0.5)
    }

    func testRecognizersMoveToTheTouchView() {
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 600, height: 800))
        let ink = UIView(frame: host.bounds)
        host.addSubview(ink)
        let input = InputCoordinator(mailbox: LiveInkMailbox(), counters: PerformanceCounters())
        input.attach(to: ink)
        let recorder = Recorder()
        let viewport = makeViewport(recorder)
        viewport.attach(to: host, input: input)

        func scrollPan() -> UIPanGestureRecognizer? {
            input.touchView?.gestureRecognizers?.lazy.compactMap { $0 as? UIPanGestureRecognizer }.first
        }
        XCTAssertTrue(input.touchView?.gestureRecognizers?.contains { $0 is UIPinchGestureRecognizer } == true)
        XCTAssertEqual(scrollPan()?.minimumNumberOfTouches, 1)
        input.options.fingerDraws = true
        XCTAssertEqual(scrollPan()?.minimumNumberOfTouches, 2)
        input.tool = .readOnly
        XCTAssertEqual(scrollPan()?.minimumNumberOfTouches, 1)

        viewport.pencilDidLand()
        XCTAssertEqual(scrollPan()?.isEnabled, false)
        viewport.setZoom(2, animated: false)
        XCTAssertEqual(scrollPan()?.isEnabled, false, "zooming in code must not let the palm scroll")
    }
}
