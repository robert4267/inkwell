import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Points and distances are in the coordinates of the area.
enum FingerDrag: Equatable, Sendable {
    case began(CGPoint)
    /// Movement since the last call. The rotation, in radians, is around `center`.
    case moved(by: CGVector, rotation: CGFloat, around: CGPoint)
    case ended
}

/// Lets fingers drag something drawn over a canvas, while the pencil still reaches the canvas.
///
/// The area itself takes no touches. It watches those that land on the view of class `surface`
/// below it, and takes over when a finger that started inside `contains` moves.
struct FingerDragArea: UIViewRepresentable {
    let surface: AnyClass
    var maximumFingers = 1
    /// Whether a tap stops here, instead of reaching the canvas.
    var takesTaps = false
    let contains: @MainActor (CGPoint) -> Bool
    let onDrag: @MainActor (FingerDrag) -> Void

    func makeUIView(context: Context) -> FingerDragAreaView {
        FingerDragAreaView(surface: surface, maximumFingers: maximumFingers)
    }

    func updateUIView(_ view: FingerDragAreaView, context: Context) {
        view.contains = contains
        view.recognizer.onDrag = onDrag
        view.recognizer.takesTaps = takesTaps
    }
}

final class FingerDragAreaView: UIView, UIGestureRecognizerDelegate {
    let recognizer: FingerDragRecognizer
    var contains: @MainActor (CGPoint) -> Bool = { _ in false }
    private let surface: AnyClass

    init(surface: AnyClass, maximumFingers: Int) {
        self.surface = surface
        recognizer = FingerDragRecognizer(maximumFingers: maximumFingers)
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        recognizer.area = self
        recognizer.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    /// The window is the one view certain to contain both this area and the canvas.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        recognizer.view?.removeGestureRecognizer(recognizer)
        window?.addGestureRecognizer(recognizer)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        isOnSurface(touch.view) && contains(touch.location(in: self))
    }

    /// Scrolling, pinching and taps of the canvas wait until this has given up. That only
    /// concerns touches the recognizer received.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        isOnSurface(other.view)
    }

    private func isOnSurface(_ view: UIView?) -> Bool {
        var next = view
        while let current = next {
            if current.isKind(of: surface) { return true }
            next = current.superview
        }
        return false
    }
}

final class FingerDragRecognizer: UIGestureRecognizer {
    /// Less than a scroll view waits for, so the page does not start to scroll first.
    private static let slop: CGFloat = 5

    weak var area: FingerDragAreaView?
    var onDrag: (@MainActor (FingerDrag) -> Void)?
    var takesTaps = false

    private let maximumFingers: Int
    private var fingers: [(touch: UITouch, start: CGPoint)] = []
    private var last: (center: CGPoint, angle: CGFloat?) = (.zero, nil)

    init(maximumFingers: Int) {
        self.maximumFingers = maximumFingers
        super.init(target: nil, action: nil)
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
    }

    private var isDragging: Bool { state == .began || state == .changed }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches {
            if fingers.count < maximumFingers {
                fingers.append((touch, touch.location(in: area)))
            } else if isDragging {
                ignore(touch, for: event)
            } else {
                state = .failed
                return
            }
        }
        // One finger here and one elsewhere is a pinch of the page.
        if !isDragging, isPencilDown(event) || fingerCount(event) > fingers.count {
            state = .failed
            return
        }
        last = pose()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard !fingers.isEmpty else { return }
        // A hand holding still while the pencil draws must not move anything.
        if isPencilDown(event) {
            stop(isDragging ? .cancelled : .failed)
            return
        }
        guard isDragging else {
            let hasMoved = fingers.contains { finger in
                let now = finger.touch.location(in: area)
                return hypot(now.x - finger.start.x, now.y - finger.start.y) > Self.slop
            }
            guard hasMoved else { return }
            let start = fingers[0].start
            last = pose()
            state = .began
            onDrag?(.began(start))
            return
        }
        let now = pose()
        var rotation: CGFloat = 0
        if let new = now.angle, let old = last.angle { rotation = remainder(new - old, 2 * .pi) }
        let delta = CGVector(dx: now.center.x - last.center.x, dy: now.center.y - last.center.y)
        last = now
        state = .changed
        onDrag?(.moved(by: delta, rotation: rotation, around: now.center))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        lift(touches, as: isDragging || takesTaps ? .ended : .failed)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        lift(touches, as: isDragging ? .cancelled : .failed)
    }

    override func reset() {
        super.reset()
        fingers = []
    }

    private func lift(_ touches: Set<UITouch>, as end: UIGestureRecognizer.State) {
        fingers.removeAll { touches.contains($0.touch) }
        if fingers.isEmpty { stop(end) } else { last = pose() }
    }

    private func stop(_ end: UIGestureRecognizer.State) {
        let wasDragging = isDragging
        state = end
        if wasDragging { onDrag?(.ended) }
    }

    private func pose() -> (center: CGPoint, angle: CGFloat?) {
        let points = fingers.map { $0.touch.location(in: area) }
        guard let first = points.first else { return last }
        guard points.count > 1 else { return (first, nil) }
        let second = points[1]
        return (CGPoint(x: (first.x + second.x) / 2, y: (first.y + second.y) / 2),
                atan2(second.y - first.y, second.x - first.x))
    }

    private func isPencilDown(_ event: UIEvent) -> Bool {
        event.allTouches?.contains { $0.type == .pencil && Self.isDown($0) } == true
    }

    private func fingerCount(_ event: UIEvent) -> Int {
        event.allTouches?.filter { $0.type == .direct && Self.isDown($0) }.count ?? 0
    }

    private static func isDown(_ touch: UITouch) -> Bool {
        touch.phase == .began || touch.phase == .moved || touch.phase == .stationary
    }
}
