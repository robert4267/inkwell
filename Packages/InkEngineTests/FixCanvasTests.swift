import CoreContracts
@testable import InkEngine
@testable import UI
import UIKit
import XCTest

/// Pencil, hand and fingers on the canvas and in the zoom window.
@MainActor
final class FixCanvasTests: XCTestCase {
    private final class FakeTouch: UITouch {
        private let kind: UITouch.TouchType
        private let place: CGPoint
        private let time = ProcessInfo.processInfo.systemUptime
        var radius: CGFloat

        init(_ kind: UITouch.TouchType, at place: CGPoint = CGPoint(x: 100, y: 100), radius: CGFloat = 20) {
            self.kind = kind
            self.place = place
            self.radius = radius
            super.init()
        }

        override var type: UITouch.TouchType { kind }
        override var timestamp: TimeInterval { time }
        override var majorRadius: CGFloat { radius }
        override func location(in view: UIView?) -> CGPoint { place }
        override func preciseLocation(in view: UIView?) -> CGPoint { place }
    }

    /// One canvas: its input, and the view that takes the touches.
    private struct Canvas {
        let input: InputCoordinator
        let viewport: ViewportController
        let host: UIView
        let touches: UIView

        @MainActor
        init(tool: ActiveTool = .eraser(EraserSettings())) throws {
            host = UIView(frame: CGRect(x: 0, y: 0, width: 600, height: 800))
            let ink = UIView(frame: host.bounds)
            host.addSubview(ink)
            input = InputCoordinator(mailbox: LiveInkMailbox(), counters: PerformanceCounters())
            input.tool = tool
            input.attach(to: ink)
            viewport = ViewportController()
            viewport.attach(to: host, input: input)
            viewport.showPage(size: CGSize(width: 600, height: 800))
            viewport.layout(in: host.bounds.size)
            touches = try XCTUnwrap(ink.subviews.first)
        }

        @MainActor
        func pan() throws -> UIPanGestureRecognizer {
            try XCTUnwrap(touches.gestureRecognizers?.lazy.compactMap { $0 as? UIPanGestureRecognizer }.first)
        }

        @MainActor
        func tap(fingers: Int, taps: Int = 1) throws -> UITapGestureRecognizer {
            try XCTUnwrap(touches.gestureRecognizers?.lazy.compactMap { $0 as? UITapGestureRecognizer }
                .first { $0.numberOfTouchesRequired == fingers && $0.numberOfTapsRequired == taps })
        }

        @MainActor
        func hold() throws -> UILongPressGestureRecognizer {
            try XCTUnwrap(touches.gestureRecognizers?.lazy.compactMap { $0 as? UILongPressGestureRecognizer }.first)
        }
    }

    private func line(_ x: Float, to endX: Float) -> Stroke {
        let points = (0...10).map { i in
            StrokePoint(x: x + (endX - x) * Float(i) / 10, y: 300, force: 0.5, altitude: 1, azimuth: 0,
                        rollAngle: 0, timestamp: Double(i) / 60)
        }
        return Stroke(style: InkStyle(tool: .ballPen, color: .black, width: 2), points: points)
    }

    /// Longer than fingers stay locked out after the pencil lifts.
    private func waitForHand() async throws { try await Task.sleep(for: .milliseconds(600)) }

    // MARK: Beside the page

    func testInkBesideThePageIsNotKept() throws {
        let model = try EditorModel()
        model.layout(in: CGSize(width: 1180, height: 720))
        let width = Float(model.page.size.width)
        model.inkInput(didFinish: line(-120, to: -40))
        model.inkInput(didFinish: line(width + 20, to: width + 90))
        XCTAssertTrue(model.page.strokes.isEmpty)
        XCTAssertFalse(model.canUndo)
        model.inkInput(didFinish: line(-40, to: 60))
        XCTAssertEqual(model.page.strokes.count, 1, "a stroke that reaches the page stays")
        XCTAssertTrue(model.canUndo)
    }

    // MARK: Pencil and hand

    func testAHandDoesNothingBesideThePencil() async throws {
        let canvas = try Canvas()
        let pencil = FakeTouch(.pencil), hand = FakeTouch(.direct)
        let undo = try canvas.tap(fingers: 2), pan = try canvas.pan()
        XCTAssertTrue(canvas.input.gestureRecognizer(undo, shouldReceive: hand))
        canvas.touches.touchesBegan([pencil], with: nil)
        XCTAssertFalse(canvas.input.gestureRecognizer(undo, shouldReceive: hand))
        XCTAssertFalse(pan.isEnabled)
        canvas.touches.touchesEnded([pencil], with: nil)
        XCTAssertFalse(canvas.input.gestureRecognizer(undo, shouldReceive: hand), "just after lifting")
        try await waitForHand()
        XCTAssertTrue(canvas.input.gestureRecognizer(undo, shouldReceive: hand))
        XCTAssertTrue(pan.isEnabled)
    }

    func testThePencilInOneViewKeepsTheHandOffTheOther() async throws {
        let page = try Canvas(), window = try Canvas()
        page.input.companion = window.input
        window.input.companion = page.input
        for (writes, rests) in [(window, page), (page, window)] {
            let pencil = FakeTouch(.pencil), pan = try rests.pan()
            writes.touches.touchesBegan([pencil], with: nil)
            XCTAssertTrue(rests.input.isRejectingFingers)
            XCTAssertFalse(pan.isEnabled)
            writes.touches.touchesEnded([pencil], with: nil)
            XCTAssertTrue(rests.input.isRejectingFingers, "just after lifting")
            try await waitForHand()
            XCTAssertFalse(rests.input.isRejectingFingers)
            XCTAssertTrue(pan.isEnabled)
        }
    }

    func testTheZoomWindowKeepsTheHandOffThePage() async throws {
        let model = try EditorModel()
        let window = try ZoomWindowView(model: model)
        window.input.tool = .eraser(EraserSettings())
        let touches = try XCTUnwrap(window.subviews.first?.subviews.first)
        touches.touchesBegan([FakeTouch(.pencil)], with: nil)
        XCTAssertTrue(model.input.isRejectingFingers)
        // Closed under the pencil, which the window then never sees lift.
        window.close()
        try await waitForHand()
        XCTAssertFalse(model.input.isRejectingFingers)
    }

    func testAPalmOpensNoMenuButAThumbDoes() throws {
        let canvas = try Canvas()
        let single = try canvas.tap(fingers: 1), hold = try canvas.hold()
        let others = [hold, try canvas.tap(fingers: 1, taps: 2), try canvas.tap(fingers: 2)]
        for recognizer in others {
            XCTAssertTrue(canvas.input.gestureRecognizer(recognizer, shouldReceive: FakeTouch(.direct, radius: 50)))
            XCTAssertFalse(canvas.input.gestureRecognizer(recognizer, shouldReceive: FakeTouch(.direct, radius: 90)))
        }
        XCTAssertTrue(canvas.input.gestureRecognizer(single, shouldReceive: FakeTouch(.direct, radius: 90)))

        // A hand that lands on a small spot and then spreads out.
        let hand = FakeTouch(.direct)
        canvas.touches.touchesBegan([hand], with: nil)
        XCTAssertTrue(canvas.input.gestureRecognizerShouldBegin(hold))
        hand.radius = 90
        canvas.touches.touchesMoved([hand], with: nil)
        XCTAssertFalse(canvas.input.gestureRecognizerShouldBegin(hold))
        XCTAssertTrue(canvas.input.gestureRecognizerShouldBegin(single))
        canvas.touches.touchesEnded([hand], with: nil)
        XCTAssertTrue(canvas.input.gestureRecognizerShouldBegin(hold))
    }

    // MARK: Reading and tapping

    func testThePencilScrollsWhileReading() throws {
        let canvas = try Canvas()
        let pan = try canvas.pan(), pencilType = NSNumber(value: UITouch.TouchType.pencil.rawValue)
        XCTAssertFalse(pan.allowedTouchTypes.contains(pencilType))
        canvas.input.tool = .readOnly
        XCTAssertTrue(pan.allowedTouchTypes.contains(pencilType))
        canvas.touches.touchesBegan([FakeTouch(.pencil)], with: nil)
        XCTAssertTrue(pan.isEnabled, "the pencil does not lock the page while reading")
        canvas.input.tool = .eraser(EraserSettings())
        XCTAssertFalse(pan.allowedTouchTypes.contains(pencilType))
    }

    func testATapCountsWhileThePageComesToRest() throws {
        try XCTSkipIf(UIAccessibility.isReduceMotionEnabled, "Nothing glides")
        let canvas = try Canvas()
        let single = try canvas.tap(fingers: 1)
        canvas.viewport.setZoom(3)
        XCTAssertTrue(canvas.viewport.isMoving)
        XCTAssertFalse(canvas.viewport.isScrolling)
        XCTAssertTrue(canvas.input.gestureRecognizer(single, shouldReceive: FakeTouch(.direct)))
    }
}
