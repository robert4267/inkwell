import CoreContracts
import UIKit

/// Turns pencil and finger touches into strokes, eraser paths and commands.
@MainActor
public final class InputCoordinator: NSObject {
    public weak var delegate: (any InkInputDelegate)?
    /// Changing it mid-stroke takes effect from the next stroke.
    public var tool: ActiveTool = .ink(InkStyle(tool: .ballPen, color: .black, width: 1.5)) {
        didSet { if tool != oldValue { updateFingerRole() } }
    }
    public var transform: PageTransform = .identity
    /// Changing them mid-stroke takes effect from the next stroke.
    public var options = InputOptions() {
        didSet { if options.fingerDraws != oldValue.fingerDraws { updateFingerRole() } }
    }
    /// Without one, draw and hold is off.
    public var recognizer: (any ShapeRecognizing)?
    /// Asked when a drawing touch rests where it landed: the place on the page and when it landed there.
    /// True takes the touch, and what it drew goes.
    public var takesRest: ((CGPoint, TimeInterval) -> Bool)?

    /// The input of another view of the same page. While the pencil works on one, a hand on the other does nothing.
    public weak var companion: InputCoordinator? {
        didSet { if companion !== oldValue { pencilElsewhere(isDown: false) } }
    }

    weak var viewport: ViewportController?
    /// The view that takes the touches.
    var touchView: UIView? { captureView }
    /// Whether a single finger does the tool's work instead of scrolling.
    var fingerActs: Bool { options.fingerDraws && tool != .readOnly }

    private struct Settling {
        var accumulator: StrokeAccumulator
        let delivered: Stroke
        let guide: RulerGuide?
    }

    private static let palmCooldown: TimeInterval = 0.25
    private static let correctionWindow: Duration = .milliseconds(500)
    /// Ordinary writing pressure, for touches that cannot measure force.
    private static let neutralForce: CGFloat = 0.25
    /// View points from a ruler edge within which ink follows it.
    private static let rulerReach: CGFloat = 12

    private let mailbox: LiveInkMailbox
    private let counters: PerformanceCounters
    private var captureView: TouchCaptureView?
    private var feedback: UICanvasFeedbackGenerator?

    private var singleTap: UITapGestureRecognizer?
    private var fingerHold: UILongPressGestureRecognizer?
    private var doubleTap: UITapGestureRecognizer?

    private var activeTouch: UITouch?
    /// A pencil still on the screen whose work is done.
    private var spentPencil: UITouch?
    private var isPencilOnOverlay = false
    /// The pencil is down on the companion's view.
    private var isPencilElsewhere = false
    /// A resting hand among the fingers on the screen.
    private weak var palm: UITouch?
    /// What a finger touched while the page was still gliding, in page space.
    private var glidingTap: CGPoint?
    private var restWatch: Task<Void, Never>?
    /// The tool the active touch started with.
    private var activeTool: ActiveTool = .readOnly
    /// Nil unless the active touch draws.
    private var ink: StrokeAccumulator?
    private var guide: RulerGuide?
    /// First sample of a stroke that is kept straight.
    private var lineStart: StrokePoint?
    /// Nil when the stroke cannot turn into a shape.
    private var hold: HoldDetector?
    private var heldShape: HeldShape?
    private var holdWatch: Task<Void, Never>?
    private var eraserTail: CGPoint?
    private var tap = TapDetector()
    /// Path held back until it is clear that the touch is not a tap.
    private var unsentTrace: [CGPoint]?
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
        let ghost = fingerTap(fingers: 4, taps: 3, action: #selector(ghostOverlayTapped))
        undo.require(toFail: redo)
        undo.require(toFail: display)
        redo.require(toFail: display)
        display.require(toFail: ghost)
        let single = fingerTap(fingers: 1, action: #selector(fingerTapped(_:)))
        let double = fingerTap(fingers: 1, taps: 2, action: #selector(fingerDoubleTapped(_:)))
        single.require(toFail: double)
        singleTap = single
        doubleTap = double
        for recognizer in [undo, redo, display, ghost, single, double] {
            capture.addGestureRecognizer(recognizer)
        }
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(fingerHeld(_:)))
        hold.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        hold.cancelsTouchesInView = false
        hold.delaysTouchesEnded = false
        hold.delegate = self
        fingerHold = hold
        capture.addGestureRecognizer(hold)
        updateFingerRole()

        capture.addGestureRecognizer(
            UIHoverGestureRecognizer(target: self, action: #selector(hoverChanged(_:))))
        capture.addInteraction(UIPencilInteraction(delegate: self))
    }

    private func updateFingerRole() {
        // Touches of an acting finger arrive in the capture view, taps included.
        singleTap?.isEnabled = !fingerActs
        fingerHold?.isEnabled = !fingerActs && tool != .readOnly
        // The pointer tool's taps should not have to wait for a possible second one.
        doubleTap?.isEnabled = !fingerActs && tool != .pointer
        viewport?.fingerRoleChanged()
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
            spentPencil = nil
            cancelStroke()
            // While reading, the pencil scrolls like a finger.
            if tool != .readOnly { pencilLanded() }
            begin(pencil, with: event)
            return
        }
        notePalm(in: touches)
        guard !isRejectingFingers, touches.contains(where: { $0.type == .direct }) else { return }
        if activeTouch != nil {
            cancelStroke()
        } else if fingerActs, let finger = touches.first, fingerCount(in: event) == 1 {
            begin(finger, with: event)
        }
    }

    fileprivate func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        notePalm(in: touches)
        guard let touch = activeTouch, touches.contains(touch) else { return }
        advance(touch, with: event, phase: .moved)
    }

    fileprivate func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        dropSpentPencil(in: touches)
        dropPalm(in: touches)
        guard let touch = activeTouch, touches.contains(touch) else { return }
        advance(touch, with: event, phase: .ended)
        let finished = ink
        let guide = self.guide
        releaseTouch()
        if let finished { finish(finished, guide: guide) }
    }

    fileprivate func touchesCancelled(_ touches: Set<UITouch>) {
        dropSpentPencil(in: touches)
        dropPalm(in: touches)
        guard let touch = activeTouch, touches.contains(touch) else { return }
        cancelStroke()
    }

    fileprivate func estimatesUpdated(_ touches: Set<UITouch>) {
        var liveChanged = false
        for touch in touches {
            guard let index = touch.estimationUpdateIndex?.intValue else { continue }
            let update = point(from: touch)
            let isFinal = touch.estimatedPropertiesExpectingUpdates.isEmpty
            if ink?.resolve(index, with: guide?.project(update) ?? update, isFinal: isFinal) == true {
                liveChanged = true
                continue
            }
            for (id, entry) in settling {
                let guided = entry.guide?.project(update) ?? update
                if settling[id]?.accumulator.resolve(index, with: guided, isFinal: isFinal) == true { break }
            }
        }
        if liveChanged { publish() }
        for (id, entry) in settling where entry.accumulator.isSettled { settle(id) }
    }

    private var isPencilDown: Bool { activeTouch?.type == .pencil }

    /// While the pencil works, and just after, a finger is a resting hand.
    public var isRejectingFingers: Bool {
        isPencilDown || spentPencil != nil || isPencilOnOverlay || isPencilElsewhere
            || ProcessInfo.processInfo.systemUptime - lastPencilLift < Self.palmCooldown
    }

    /// For views over the canvas that take the pencil themselves, so that the hand beside it does nothing.
    public func overlayPencil(isDown: Bool) {
        guard isDown != isPencilOnOverlay else { return }
        isPencilOnOverlay = isDown
        if isDown {
            cancelStroke()
            viewport?.pencilDidLand()
        } else {
            pencilLifted()
        }
    }

    private func pencilElsewhere(isDown: Bool) {
        guard isDown != isPencilElsewhere else { return }
        isPencilElsewhere = isDown
        if isDown {
            cancelStroke()
            viewport?.pencilDidLandElsewhere()
        } else {
            pencilLifted()
        }
    }

    private func pencilLanded() {
        viewport?.pencilDidLand()
        companion?.pencilElsewhere(isDown: true)
    }

    /// A hand often lands on a small spot and only then spreads out.
    private func notePalm(in touches: Set<UITouch>) {
        if let found = touches.first(where: { $0.type == .direct && PalmRules.isPalm(radius: $0.majorRadius) }) {
            palm = found
        }
    }

    private func dropPalm(in touches: Set<UITouch>) {
        if let palm, touches.contains(palm) { self.palm = nil }
    }

    private func pencilLifted() {
        lastPencilLift = ProcessInfo.processInfo.systemUptime
        viewport?.pencilDidLift(cooldown: Self.palmCooldown)
    }

    private func dropSpentPencil(in touches: Set<UITouch>) {
        guard let spentPencil, touches.contains(spentPencil) else { return }
        self.spentPencil = nil
        pencilLifted()
        companion?.pencilElsewhere(isDown: false)
    }

    private func fingerCount(in event: UIEvent?) -> Int {
        guard let capture = captureView, let touches = event?.touches(for: capture) else { return 0 }
        return touches.filter { $0.type == .direct && $0.phase != .ended && $0.phase != .cancelled }.count
    }

    private func begin(_ touch: UITouch, with event: UIEvent?) {
        activeTouch = touch
        activeTool = tool
        rate = SampleRateMeter()
        tap = TapDetector(at: touch.location(in: captureView), time: touch.timestamp)
        switch tool {
        case .ink(let style): beginInk(style, at: touch)
        case .lasso, .pointer: unsentTrace = []
        case .eraser, .laser, .readOnly: break
        }
        endHover()
        advance(touch, with: event, phase: .began)
        watchForRest()
    }

    // MARK: Resting

    /// Like `watchForHold`, but for a touch that has not moved since it landed.
    private func watchForRest() {
        let wait: Duration
        switch activeTool {
        case .ink:
            guard takesRest != nil else { return }
            wait = .milliseconds(350)
        case .lasso, .pointer: wait = .milliseconds(500)
        case .eraser, .laser, .readOnly: return
        }
        restWatch = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            self?.rested()
        }
    }

    private func rested() {
        guard let touch = activeTouch, !tap.hasMoved else { return }
        let place = transform.toPage(tap.start)
        if ink != nil {
            guard takesRest?(place, tap.startTime) == true else { return }
            feedback?.pathCompleted(at: tap.start)
            spend(touch)
        } else if unsentTrace != nil {
            spend(touch)
            delegate?.inkInput(didRequest: .showPageMenu(at: place))
        }
    }

    /// The touch stays on the screen, but nothing more comes of it.
    private func spend(_ touch: UITouch) {
        cancelStroke()
        guard touch.type == .pencil else { return }
        spentPencil = touch
        pencilLanded()
    }

    private func beginInk(_ style: InkStyle, at touch: UITouch) {
        ink = StrokeAccumulator(style: style)
        guide = options.ruler.flatMap {
            RulerGuide($0, near: pageLocation(of: touch), reach: Self.rulerReach / transform.zoom)
        }
        if options.straightTools.contains(style.tool) {
            lineStart = inkPoint(from: touch)
        } else if guide == nil, options.drawAndHold, recognizer != nil {
            hold = HoldDetector()
            watchForHold()
        }
    }

    private func advance(_ touch: UITouch, with event: UIEvent?, phase: InputPhase) {
        var touches = event?.coalescedTouches(for: touch) ?? []
        if touches.isEmpty { touches = [touch] }
        if touch.type == .pencil, let hertz = rate.record(touches.map(\.timestamp)) {
            counters.update { $0.pencilHertz = hertz }
        }

        for touch in touches { tap.move(to: touch.location(in: captureView)) }

        switch activeTool {
        case .ink:
            draw(touches, of: touch, with: event, phase: phase)
        case .eraser:
            var path = touches.map { pageLocation(of: $0) }
            if let eraserTail { path.insert(eraserTail, at: 0) }
            eraserTail = path.last
            delegate?.inkInput(didErase: path, phase: phase)
        case .lasso, .laser, .pointer:
            trace(touches, of: touch, phase: phase)
        case .readOnly:
            if phase == .ended, tap.isTap(at: touch.timestamp) {
                delegate?.inkInput(didTapAt: transform.toPage(tap.start))
            }
        }
    }

    private func draw(_ touches: [UITouch], of touch: UITouch, with event: UIEvent?, phase: InputPhase) {
        let last = touches.last ?? touch
        if let lineStart {
            let target = pageLocation(of: last)
            let end = guide?.project(target) ?? StraightLine.end(from: lineStart.location, to: target)
            ink?.replace(with: StraightLine.points(from: lineStart, to: end, at: last.timestamp))
        } else if let heldShape {
            ink?.replace(with: heldShape.points(draggedTo: pageLocation(of: last)))
        } else {
            for touch in touches {
                hold?.add(touch.preciseLocation(in: captureView), at: touch.timestamp)
            }
            ink?.append(touches.map { sample(from: $0) })
            if phase != .ended {
                let predictions = event?.predictedTouches(for: touch) ?? []
                ink?.replacePredictions(predictions.map { inkPoint(from: $0) })
            }
        }
        publish()
    }

    /// With these tools a pencil tap picks what it touches.
    private var pencilTaps: Bool {
        switch activeTool {
        case .pointer, .lasso: true
        case .ink, .eraser, .laser, .readOnly: false
        }
    }

    private func trace(_ touches: [UITouch], of touch: UITouch, phase: InputPhase) {
        let path = touches.map { pageLocation(of: $0) }
        guard let held = unsentTrace else {
            delegate?.inkInput(didTrace: path, phase: phase)
            return
        }
        let all = held + path
        if phase == .ended {
            unsentTrace = nil
            if tap.isTap(at: touch.timestamp), touch.type != .pencil || pencilTaps {
                delegate?.inkInput(didTapAt: transform.toPage(tap.start))
            } else if pencilTaps, tap.isHold(at: touch.timestamp) {
                delegate?.inkInput(didRequest: .showPageMenu(at: transform.toPage(tap.start)))
            } else {
                delegate?.inkInput(didTrace: all, phase: .began)
                delegate?.inkInput(didTrace: [], phase: .ended)
            }
        } else if tap.hasMoved {
            unsentTrace = nil
            delegate?.inkInput(didTrace: all, phase: .began)
        } else {
            unsentTrace = all
        }
    }

    // MARK: Draw and hold

    /// A resting pencil may send no events, so its stillness has to be checked by the clock.
    private func watchForHold() {
        holdWatch = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = self?.checkHold() else { return }
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    /// Returns when to look again, in seconds. Nil once there is nothing left to wait for.
    private func checkHold() -> TimeInterval? {
        guard let touch = activeTouch, let drawn = ink, let hold, let recognizer else { return nil }
        let wait = hold.remaining(at: ProcessInfo.processInfo.systemUptime)
        guard wait <= 0 else { return max(wait, 0.02) }

        let original = drawn.stroke.points
        guard let shape = recognizer.recognize(original) else {
            self.hold?.ignoreCurrentRest()
            return HoldDetector.duration
        }
        let points = recognizer.points(for: shape, like: original)
        guard points.count > 1 else { return nil }
        self.hold = nil
        heldShape = HeldShape(kind: shape.kind, points: points, grip: pageLocation(of: touch),
                              slop: HoldDetector.radius / transform.zoom)
        ink?.replace(with: points)
        publish()
        feedback?.pathCompleted(at: touch.location(in: captureView))
        return nil
    }

    private func publish() {
        guard let live = ink?.live else { return }
        mailbox.post(live)
        delegate?.inkInput(didUpdate: live)
    }

    private func releaseTouch() {
        if isPencilDown {
            pencilLifted()
            companion?.pencilElsewhere(isDown: false)
        }
        activeTouch = nil
        ink = nil
        guide = nil
        lineStart = nil
        hold = nil
        heldShape = nil
        holdWatch?.cancel()
        holdWatch = nil
        restWatch?.cancel()
        restWatch = nil
        eraserTail = nil
        unsentTrace = nil
    }

    private func cancelStroke() {
        guard activeTouch != nil else { return }
        let cancelled = ink
        let traceWasSent = unsentTrace == nil
        releaseTouch()
        switch activeTool {
        case .ink:
            guard let cancelled else { return }
            mailbox.clear(cancelled.id)
            delegate?.inkInputDidCancel(cancelled.id)
        case .eraser:
            delegate?.inkInput(didErase: [], phase: .cancelled)
        case .lasso, .laser, .pointer:
            if traceWasSent { delegate?.inkInput(didTrace: [], phase: .cancelled) }
        case .readOnly:
            break
        }
    }

    private func finish(_ finished: StrokeAccumulator, guide: RulerGuide?) {
        var accumulator = finished
        let stroke = accumulator.finish()
        if !accumulator.isSettled {
            let id = stroke.id
            settling[id] = Settling(accumulator: accumulator, delivered: stroke, guide: guide)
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

    /// Kept on the ruler while one guides the stroke.
    private func inkPoint(from touch: UITouch) -> StrokePoint {
        let free = point(from: touch)
        return guide?.project(free) ?? free
    }

    private func sample(from touch: UITouch) -> StrokeAccumulator.Sample {
        let expected = touch.estimatedPropertiesExpectingUpdates
        return StrokeAccumulator.Sample(
            point: inkPoint(from: touch),
            estimationIndex: expected.isEmpty ? nil : touch.estimationUpdateIndex?.intValue,
            awaitsLocation: expected.contains(.location))
    }

    // MARK: Gestures

    @objc private func undoTapped() { delegate?.inkInput(didRequest: .undo) }
    @objc private func redoTapped() { delegate?.inkInput(didRequest: .redo) }
    @objc private func performanceDisplayTapped() {
        delegate?.inkInput(didRequest: .togglePerformanceHUD)
    }

    @objc private func ghostOverlayTapped() { delegate?.inkInput(didRequest: .toggleGhostOverlay) }

    @objc private func fingerTapped(_ recognizer: UITapGestureRecognizer) {
        let place = glidingTap ?? transform.toPage(recognizer.location(in: captureView))
        glidingTap = nil
        delegate?.inkInput(didTapAt: place)
    }

    @objc private func fingerDoubleTapped(_ recognizer: UITapGestureRecognizer) {
        viewport?.toggleZoom(at: recognizer.location(in: captureView))
    }

    @objc private func fingerHeld(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        delegate?.inkInput(didRequest: .showPageMenu(at: transform.toPage(recognizer.location(in: captureView))))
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
        guard !isRejectingFingers else { return false }
        if gestureRecognizer !== singleTap, PalmRules.isPalm(radius: touch.majorRadius) { return false }
        // Touching a page in motion only stops it. One that is merely coming to rest takes taps already.
        let isPlainTap = gestureRecognizer === singleTap || gestureRecognizer === doubleTap
            || gestureRecognizer === fingerHold
        if isPlainTap, viewport?.isScrolling == true { return false }
        if gestureRecognizer === singleTap {
            glidingTap = viewport?.isMoving == true ? transform.toPage(touch.location(in: captureView)) : nil
        }
        return true
    }

    /// Checked again because the pencil may have landed, or a hand spread out, after the fingers did.
    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        !isRejectingFingers && viewport?.isGesturing != true && (palm == nil || gestureRecognizer === singleTap)
    }
}

extension InputCoordinator: UIPencilInteractionDelegate {
    public func pencilInteraction(_ interaction: UIPencilInteraction,
                                  didReceiveTap tap: UIPencilInteraction.Tap) {
        guard !isPencilDown,
              let request = command(for: UIPencilInteraction.preferredTapAction, at: tap.hoverPose?.location)
        else { return }
        if let capture = captureView {
            let centre = CGPoint(x: capture.bounds.midX, y: capture.bounds.midY)
            feedback?.alignmentOccurred(at: tap.hoverPose?.location ?? centre)
        }
        delegate?.inkInput(didRequest: request)
    }

    public func pencilInteraction(_ interaction: UIPencilInteraction,
                                  didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard squeeze.phase == .ended, !isPencilDown,
              let request = command(for: UIPencilInteraction.preferredSqueezeAction,
                                    at: squeeze.hoverPose?.location) else { return }
        delegate?.inkInput(didRequest: request)
    }

    /// Follows the choices in the iPad's Apple Pencil settings.
    private func command(for action: UIPencilPreferredAction, at point: CGPoint?) -> InkCommand? {
        switch action {
        case .ignore, .runSystemShortcut: nil
        case .switchEraser, .switchPrevious: .toggleEraser
        default: .showPalette(at: point)
        }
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
