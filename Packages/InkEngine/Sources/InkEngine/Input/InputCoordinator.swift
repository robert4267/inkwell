import CoreContracts
import UIKit

/// Turns pencil and finger touches into strokes, eraser paths and commands.
@MainActor
public final class InputCoordinator: NSObject {
    public weak var delegate: (any InkInputDelegate)?
    /// Changing it mid-stroke takes effect from the next stroke.
    public var tool: ActiveTool = .ink(InkStyle(tool: .ballPen, color: .black, width: 1.5))
    public var transform: PageTransform = .identity
    public var fingerDraws = false

    private struct Settling {
        var accumulator: StrokeAccumulator
        let delivered: Stroke
    }

    private static let palmCooldown: TimeInterval = 0.25
    private static let correctionWindow: Duration = .milliseconds(500)
    /// Ordinary writing pressure, for touches that cannot measure force.
    private static let neutralForce: CGFloat = 0.25

    private let mailbox: LiveInkMailbox
    private let counters: PerformanceCounters
    private var captureView: TouchCaptureView?
    private var feedback: UICanvasFeedbackGenerator?

    private var activeTouch: UITouch?
    /// Nil while the active touch erases.
    private var ink: StrokeAccumulator?
    private var eraserTail: CGPoint?
    /// Finished strokes still waiting for force or angle corrections.
    private var settling: [StrokeID: Settling] = [:]
    private var lastPencilLift = -TimeInterval.infinity
    private var rate = SampleRateMeter()
    private var isHovering = false

    public init(mailbox: LiveInkMailbox, counters: PerformanceCounters) {
        self.mailbox = mailbox
        self.counters = counters
        super.init()
    }

    /// Covers `view` with a transparent layer that takes its touches.
    public func attach(to view: UIView) {
        cancelStroke()
        captureView?.removeFromSuperview()

        let capture = TouchCaptureView(frame: view.bounds)
        capture.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        capture.backgroundColor = .clear
        capture.isMultipleTouchEnabled = true
        capture.coordinator = self
        view.addSubview(capture)
        captureView = capture
        feedback = UICanvasFeedbackGenerator(view: capture)

        let undo = fingerTap(fingers: 2, action: #selector(undoTapped))
        let redo = fingerTap(fingers: 3, action: #selector(redoTapped))
        let display = fingerTap(fingers: 4, taps: 2, action: #selector(performanceDisplayTapped))
        undo.require(toFail: redo)
        undo.require(toFail: display)
        redo.require(toFail: display)
        for recognizer in [undo, redo, display] { capture.addGestureRecognizer(recognizer) }

        capture.addGestureRecognizer(
            UIHoverGestureRecognizer(target: self, action: #selector(hoverChanged(_:))))
        capture.addInteraction(UIPencilInteraction(delegate: self))
    }

    private func fingerTap(fingers: Int, taps: Int = 1, action: Selector) -> UITapGestureRecognizer {
        let recognizer = UITapGestureRecognizer(target: self, action: action)
        recognizer.numberOfTouchesRequired = fingers
        recognizer.numberOfTapsRequired = taps
        recognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesEnded = false
        recognizer.delegate = self
        return recognizer
    }

    // MARK: Touches

    fileprivate func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let pencil = touches.first(where: { $0.type == .pencil }) {
            guard !isPencilDown else { return }
            cancelStroke()
            begin(pencil, with: event)
            return
        }
        guard !isRejectingFingers, touches.contains(where: { $0.type == .direct }) else { return }
        if activeTouch != nil {
            cancelStroke()
        } else if fingerDraws, let finger = touches.first, fingerCount(in: event) == 1 {
            begin(finger, with: event)
        }
    }

    fileprivate func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        advance(touch, with: event, phase: .moved)
    }

    fileprivate func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        advance(touch, with: event, phase: .ended)
        releaseTouch()
        if let finished = ink {
            ink = nil
            finish(finished)
        }
    }

    fileprivate func touchesCancelled(_ touches: Set<UITouch>) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        cancelStroke()
    }

    fileprivate func estimatesUpdated(_ touches: Set<UITouch>) {
        var liveChanged = false
        for touch in touches {
            guard let index = touch.estimationUpdateIndex?.intValue else { continue }
            let update = point(from: touch)
            let isFinal = touch.estimatedPropertiesExpectingUpdates.isEmpty
            if ink?.resolve(index, with: update, isFinal: isFinal) == true {
                liveChanged = true
                continue
            }
            for id in Array(settling.keys)
            where settling[id]?.accumulator.resolve(index, with: update, isFinal: isFinal) == true {
                break
            }
        }
        if liveChanged { publish() }
        for (id, entry) in settling where entry.accumulator.isSettled { settle(id) }
    }

    private var isPencilDown: Bool { activeTouch?.type == .pencil }

    private var isRejectingFingers: Bool {
        isPencilDown || ProcessInfo.processInfo.systemUptime - lastPencilLift < Self.palmCooldown
    }

    private func fingerCount(in event: UIEvent?) -> Int {
        guard let capture = captureView, let touches = event?.touches(for: capture) else { return 0 }
        return touches.filter { $0.type == .direct && $0.phase != .ended && $0.phase != .cancelled }.count
    }

    private func begin(_ touch: UITouch, with event: UIEvent?) {
        activeTouch = touch
        eraserTail = nil
        rate = SampleRateMeter()
        if case .ink(let style) = tool { ink = StrokeAccumulator(style: style) } else { ink = nil }
        endHover()
        advance(touch, with: event, phase: .began)
    }

    private func advance(_ touch: UITouch, with event: UIEvent?, phase: InputPhase) {
        var touches = event?.coalescedTouches(for: touch) ?? []
        if touches.isEmpty { touches = [touch] }
        if touch.type == .pencil, let hertz = rate.record(touches.map(\.timestamp)) {
            counters.update { $0.pencilHertz = hertz }
        }

        guard ink != nil else {
            var path = touches.map { pageLocation(of: $0) }
            if let eraserTail { path.insert(eraserTail, at: 0) }
            eraserTail = path.last
            delegate?.inkInput(didErase: path, phase: phase)
            return
        }
        ink?.append(touches.map { sample(from: $0) })
        if phase != .ended {
            let predictions = event?.predictedTouches(for: touch) ?? []
            ink?.replacePredictions(predictions.map { point(from: $0) })
        }
        publish()
    }

    private func publish() {
        guard let live = ink?.live else { return }
        mailbox.post(live)
        delegate?.inkInput(didUpdate: live)
    }

    private func releaseTouch() {
        if isPencilDown { lastPencilLift = ProcessInfo.processInfo.systemUptime }
        activeTouch = nil
        eraserTail = nil
    }

    private func cancelStroke() {
        guard activeTouch != nil else { return }
        releaseTouch()
        if let cancelled = ink {
            ink = nil
            mailbox.clear(cancelled.id)
            delegate?.inkInputDidCancel(cancelled.id)
        } else {
            delegate?.inkInput(didErase: [], phase: .cancelled)
        }
    }

    private func finish(_ finished: StrokeAccumulator) {
        var accumulator = finished
        let stroke = accumulator.finish()
        if !accumulator.isSettled {
            let id = stroke.id
            settling[id] = Settling(accumulator: accumulator, delivered: stroke)
            Task { [weak self] in
                try? await Task.sleep(for: Self.correctionWindow)
                self?.settle(id)
            }
        }
        delegate?.inkInput(didFinish: stroke)
    }

    private func settle(_ id: StrokeID) {
        guard let entry = settling.removeValue(forKey: id) else { return }
        let revised = entry.accumulator.stroke
        if revised != entry.delivered { delegate?.inkInput(didRevise: revised) }
    }

    // MARK: Samples

    private func pageLocation(of touch: UITouch) -> CGPoint {
        transform.toPage(touch.preciseLocation(in: captureView))
    }

    private func point(from touch: UITouch) -> StrokePoint {
        let location = pageLocation(of: touch)
        let limit = touch.maximumPossibleForce
        let force = limit > 0 ? min(max(touch.force / limit, 0), 1) : Self.neutralForce
        return StrokePoint(x: Float(location.x), y: Float(location.y), force: Float(force),
                           altitude: Float(touch.altitudeAngle),
                           azimuth: Float(touch.azimuthAngle(in: captureView)),
                           rollAngle: Float(touch.rollAngle), timestamp: touch.timestamp)
    }

    private func sample(from touch: UITouch) -> StrokeAccumulator.Sample {
        let expected = touch.estimatedPropertiesExpectingUpdates
        return StrokeAccumulator.Sample(
            point: point(from: touch),
            estimationIndex: expected.isEmpty ? nil : touch.estimationUpdateIndex?.intValue,
            awaitsLocation: expected.contains(.location))
    }

    // MARK: Gestures

    @objc private func undoTapped() { delegate?.inkInput(didRequest: .undo) }
    @objc private func redoTapped() { delegate?.inkInput(didRequest: .redo) }
    @objc private func performanceDisplayTapped() {
        delegate?.inkInput(didRequest: .togglePerformanceHUD)
    }

    @objc private func hoverChanged(_ recognizer: UIHoverGestureRecognizer) {
        guard activeTouch == nil, recognizer.state == .began || recognizer.state == .changed else {
            endHover()
            return
        }
        isHovering = true
        delegate?.inkInput(didHover: HoverPreview(
            location: transform.toPage(recognizer.location(in: captureView)),
            altitude: Float(recognizer.altitudeAngle),
            azimuth: Float(recognizer.azimuthAngle(in: captureView)),
            rollAngle: Float(recognizer.rollAngle)))
    }

    private func endHover() {
        guard isHovering else { return }
        isHovering = false
        delegate?.inkInput(didHover: nil)
    }
}

extension InputCoordinator: UIGestureRecognizerDelegate {
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                                  shouldReceive touch: UITouch) -> Bool {
        !isRejectingFingers
    }

    /// Checked again because the pencil may have landed after the fingers did.
    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        !isRejectingFingers
    }
}

extension InputCoordinator: UIPencilInteractionDelegate {
    public func pencilInteraction(_ interaction: UIPencilInteraction,
                                  didReceiveTap tap: UIPencilInteraction.Tap) {
        let action = UIPencilInteraction.preferredTapAction
        guard !isPencilDown, action != .ignore, action != .runSystemShortcut else { return }
        if let capture = captureView {
            let centre = CGPoint(x: capture.bounds.midX, y: capture.bounds.midY)
            feedback?.alignmentOccurred(at: tap.hoverPose?.location ?? centre)
        }
        delegate?.inkInput(didRequest: .toggleEraser)
    }

    public func pencilInteraction(_ interaction: UIPencilInteraction,
                                  didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        let action = UIPencilInteraction.preferredSqueezeAction
        guard squeeze.phase == .ended, !isPencilDown,
              action != .ignore, action != .runSystemShortcut else { return }
        delegate?.inkInput(didRequest: .showPalette(at: squeeze.hoverPose?.location))
    }
}

/// A view rather than a gesture recognizer: recognizers are reset when the touch ends,
/// but views keep receiving the estimate corrections that arrive afterwards.
private final class TouchCaptureView: UIView {
    weak var coordinator: InputCoordinator?

    /// Turns off the system's three-finger undo, copy and paste gestures.
    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        coordinator?.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        coordinator?.touchesMoved(touches, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        coordinator?.touchesEnded(touches, with: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        coordinator?.touchesCancelled(touches)
    }

    override func touchesEstimatedPropertiesUpdated(_ touches: Set<UITouch>) {
        coordinator?.estimatesUpdated(touches)
    }
}

/// Averages real pencil samples over short windows.
struct SampleRateMeter: Sendable {
    private var windowStart: TimeInterval?
    private var count = 0

    /// Returns samples per second each time a window of at least 0.1 s completes.
    mutating func record(_ timestamps: [TimeInterval]) -> Double? {
        guard let last = timestamps.last else { return nil }
        guard let start = windowStart else {
            windowStart = last
            return nil
        }
        count += timestamps.count
        let elapsed = last - start
        guard elapsed >= 0.1 else { return nil }
        defer {
            windowStart = last
            count = 0
        }
        return Double(count) / elapsed
    }
}
