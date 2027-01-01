import CoreContracts
import UIKit

/// What a page turn needs to know about the page it leads to.
public struct NeighbourPage: Sendable {
    public let size: CGSize
    /// Shown until the picture arrives.
    public let paper: UIColor

    public init(size: CGSize, paper: UIColor) {
        self.size = size
        self.paper = paper
    }
}

@MainActor
public protocol ViewportDelegate: AnyObject {
    /// Called on every scroll, zoom and animation step.
    func viewport(_ viewport: ViewportController, didChange transform: PageTransform)
    /// Nil when there is no page on that side.
    func viewport(_ viewport: ViewportController, neighbourAt turn: PageTurn) -> NeighbourPage?
    /// The whole neighbouring page. `scale` is pixels per page point.
    func viewport(_ viewport: ViewportController, pictureOf turn: PageTurn, scale: CGFloat) async -> UIImage?
    /// The turn is complete. Switch the renderer to that page before returning. The viewport
    /// already has its size and reports the new transform right afterwards.
    func viewport(_ viewport: ViewportController, didTurn turn: PageTurn)
    /// The last page was pulled far enough. If the new page exists on return, the pull turns to it.
    func viewportDidRequestPage(_ viewport: ViewportController)
    /// Returns when the canvas shows the page turned to in full. Until then its picture covers the
    /// canvas, so give up after about half a second.
    func viewportCanvasIsReady(_ viewport: ViewportController) async
}

extension ViewportDelegate {
    /// Long enough for most pages.
    public func viewportCanvasIsReady(_ viewport: ViewportController) async {
        try? await Task.sleep(for: .milliseconds(150))
    }
}

/// Zooming, scrolling and page turning. The Metal view never moves: a hidden scroll view
/// supplies the physics, and its offset and zoom are reported as a `PageTransform`.
@MainActor
public final class ViewportController: NSObject {
    public weak var delegate: (any ViewportDelegate)?

    public var turnAxis: PageTurnAxis {
        didSet {
            guard turnAxis != oldValue else { return }
            finishTurn()
            updateBounce()
        }
    }
    /// Whether pulling past the last page offers to add one.
    public var offersNewPage = true

    /// Where the page is shown now. While the clock ticks, the delegate hears of it once per refresh.
    public private(set) var transform = PageTransform.identity

    /// View points per page point.
    public var zoom: CGFloat { transform.zoom }
    /// The number for the interface: 1 means the page is as wide as the view.
    public var zoomReadout: CGFloat { geometry.isReady ? transform.zoom / geometry.fitWidthZoom : 1 }
    public var fitPageZoom: CGFloat { geometry.isReady ? geometry.fitPageZoom : 1 }
    public var fitWidthZoom: CGFloat { geometry.isReady ? geometry.fitWidthZoom : 1 }

    private struct Turn {
        enum Phase {
            case dragging
            case settling(Spring, start: TimeInterval, commits: Bool)
            /// Reduce Motion: the new page fades in where it belongs.
            case fading
        }

        let direction: PageTurn
        /// Nil while pulling for a new page.
        let page: NeighbourPage?
        let landingZoom: CGFloat
        let landingOffset: CGPoint
        /// Finger travel past the edge.
        var distance: CGFloat
        /// `distance` when the finger's travel was zero.
        var base: CGFloat
        var phase = Phase.dragging

        var isCommitted: Bool {
            switch phase {
            case .dragging: false
            case .settling(_, _, let commits): commits
            case .fading: true
            }
        }
    }

    private static let pageGap: CGFloat = 24
    private static let turnFrequency: CGFloat = 16
    private static let revealMargin: CGFloat = 24
    private static let maximumPictureSide: CGFloat = 4096

    private let scrollView = UIScrollView()
    private let content = UIView()
    private let overlay = TurnOverlay(frame: .zero)
    private lazy var clock = AnimationClock { [weak self] in self?.tick() ?? false }
    private lazy var haptics = UIImpactFeedbackGenerator(style: .medium, view: overlay)
    private weak var input: InputCoordinator?

    private var geometry = ViewportGeometry()
    /// Carries the shown transform to where the scroll view already is.
    private var glide: CameraGlide?
    /// The transform the delegate has.
    private var delivered = PageTransform.identity
    /// Middle of the fingers of the current pinch, in the view.
    private var pinchCenter = CGPoint.zero
    private var turn: Turn?
    /// Ignores the scroll view's callbacks while its values are being set.
    private var isPlacing = false
    private var fingersAllowed = true
    private var cooldown: Task<Void, Never>?
    private var pictureTask: Task<Void, Never>?
    private var coverRemoval: Task<Void, Never>?

    public init(turnAxis: PageTurnAxis = .horizontal) {
        self.turnAxis = turnAxis
        super.init()
        scrollView.isHidden = true
        scrollView.delegate = self
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.scrollsToTop = false
        // Page Up and Page Down turn the page instead.
        scrollView.allowsKeyboardScrolling = false
        scrollView.isDirectionalLockEnabled = true
        scrollView.minimumZoomScale = 0.5
        scrollView.maximumZoomScale = ViewportGeometry.maximumZoom
        scrollView.addSubview(content)
        scrollView.panGestureRecognizer.addTarget(self, action: #selector(panned(_:)))
        updateBounce()
    }

    /// Call after `input.attach(to:)`, and again whenever that is called again.
    /// `host` contains the Metal view and has the same bounds.
    public func attach(to host: UIView, input: InputCoordinator) {
        host.insertSubview(scrollView, at: 0)
        host.addSubview(overlay)
        self.input = input
        input.viewport = self
        claimRecognizers()
        fingerRoleChanged()
    }

    // MARK: Page and size

    /// Shows the top of a page the user did not turn to. Keeps the zoom relative to the width.
    public func showPage(size: CGSize) {
        dropTurn()
        removeCover()
        let old = geometry
        let oldZoom = scrollView.zoomScale
        geometry.pageSize = size
        guard geometry.isReady else { return }
        let zoom = !old.isReady || old.fitsPage(at: oldZoom)
            ? geometry.fitPageZoom
            : geometry.clampedZoom(oldZoom / old.fitWidthZoom * geometry.fitWidthZoom)
        place(zoom: zoom, offset: geometry.offsetLimits(at: zoom).low)
        report(jump: true)
    }

    /// Call from the host view's `layoutSubviews`. A page that has to change its size glides there,
    /// from where it is seen when the view grows or shrinks evenly to the left and right.
    public func layout(in size: CGSize) {
        guard size != geometry.viewSize else { return }
        finishTurn()
        let old = geometry
        let oldZoom = scrollView.zoomScale
        let center = old.isReady ? settledTransform.toPage(old.visibleCenter) : .zero
        geometry.viewSize = size
        isPlacing = true
        scrollView.frame = CGRect(origin: .zero, size: size)
        overlay.frame = scrollView.frame
        isPlacing = false
        guard geometry.isReady else { return }
        let shown = PageTransform(zoom: transform.zoom, origin: CGPoint(
            x: transform.origin.x + (size.width - old.viewSize.width) / 2, y: transform.origin.y))
        if !old.isReady || old.fitsPage(at: oldZoom) {
            let zoom = geometry.fitPageZoom
            place(zoom: zoom, offset: geometry.offsetLimits(at: zoom).low)
        } else {
            let zoom = geometry.clampedZoom(oldZoom)
            place(zoom: zoom, offset: geometry.offset(placing: center, at: geometry.visibleCenter,
                                                      zoom: zoom))
        }
        guard old.isReady, glide != nil || abs(scrollView.zoomScale / oldZoom - 1) > 0.001,
              !UIAccessibility.isReduceMotionEnabled else {
            report(jump: true)
            return
        }
        startGlide(from: shown, to: settledTransform)
        // At once, because the canvas already has its new size.
        report(now: true)
    }

    /// Space covered at the bottom. The page keeps its zoom and can scroll clear of it.
    public func setBottomInset(_ inset: CGFloat, animated: Bool = true) {
        guard inset != geometry.bottomInset else { return }
        finishTurn()
        geometry.bottomInset = max(0, inset)
        guard geometry.isReady else { return }
        move(zoom: scrollView.zoomScale, offset: scrollView.contentOffset, animated: animated)
    }

    // MARK: Moving in code

    /// `zoom` is view points per page point. The page point at `anchor`, by default the middle
    /// of the visible area, stays put.
    public func setZoom(_ zoom: CGFloat, around anchor: CGPoint? = nil, animated: Bool = true) {
        guard geometry.isReady, zoom.isFinite else { return }
        finishTurn()
        let anchor = anchor ?? geometry.visibleCenter
        let target = geometry.clampedZoom(zoom)
        let point = transform.toPage(anchor)
        move(zoom: target, offset: geometry.offset(placing: point, at: anchor, zoom: target),
             animated: animated)
    }

    /// Scrolls as little as possible to show a page rectangle. With a zoom, centres it instead.
    public func reveal(_ rect: CGRect, zoom: CGFloat? = nil, animated: Bool = true) {
        guard geometry.isReady else { return }
        finishTurn()
        if let zoom {
            let target = geometry.clampedZoom(zoom)
            let center = CGPoint(x: rect.midX, y: rect.midY)
            move(zoom: target, offset: geometry.offset(placing: center, at: geometry.visibleCenter,
                                                       zoom: target), animated: animated)
        } else {
            let current = scrollView.zoomScale
            let offset = geometry.offset(revealing: rect, from: scrollView.contentOffset,
                                         zoom: current, margin: Self.revealMargin)
            move(zoom: current, offset: offset, animated: animated)
        }
    }

    /// Follows a finger on a view that lies over the canvas. Stops at the edges of the page.
    public func scroll(by way: CGVector) {
        guard geometry.isReady else { return }
        finishTurn()
        let offset = scrollView.contentOffset
        move(zoom: scrollView.zoomScale, offset: CGPoint(x: offset.x - way.dx, y: offset.y - way.dy), animated: false)
    }

    /// Turns the page as if it had been dragged. Returns false when there is none on that side.
    @discardableResult
    public func turnPage(_ direction: PageTurn, animated: Bool = true) -> Bool {
        guard geometry.isReady else { return false }
        finishTurn()
        guard let page = delegate?.viewport(self, neighbourAt: direction) else { return false }
        startTurn(direction, to: page, distance: 0, base: 0)
        if animated { settleTurn(commits: true, velocity: 0) } else { completeTurn() }
        return true
    }

    private func move(zoom: CGFloat, offset: CGPoint, animated: Bool) {
        let from = transform
        place(zoom: zoom, offset: offset)
        if animated, !UIAccessibility.isReduceMotionEnabled {
            startGlide(from: from, to: settledTransform)
            report()
        } else {
            report(jump: true)
        }
    }

    // MARK: Called by the input coordinator

    /// True while fingers are scrolling or pinching.
    var isGesturing: Bool { scrollView.isDragging || isPinching }

    /// Without the short way to rest after a zoom, a turn or a move in code.
    var isScrolling: Bool { isGesturing || scrollView.isDecelerating || turn != nil }

    var isMoving: Bool { isScrolling || glide != nil }

    /// Freezes the page where it is seen, so nothing moves under the pencil.
    func pencilDidLand() {
        cooldown?.cancel()
        let wasMoving = isMoving
        setFingersAllowed(false)
        guard wasMoving, geometry.isReady else {
            removeCover()
            return
        }
        finishTurn()
        removeCover()
        let center = geometry.visibleCenter
        let zoom = geometry.clampedZoom(transform.zoom)
        place(zoom: zoom, offset: geometry.offset(placing: transform.toPage(center), at: center, zoom: zoom))
        report(jump: true)
    }

    /// Only keeps fingers out. The page may still be on its way to what the zoom window shows.
    func pencilDidLandElsewhere() {
        cooldown?.cancel()
        setFingersAllowed(false)
    }

    func pencilDidLift(cooldown seconds: TimeInterval) {
        cooldown?.cancel()
        cooldown = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.setFingersAllowed(true)
        }
    }

    /// One finger scrolls unless it does the tool's work. While reading, the pencil scrolls too.
    func fingerRoleChanged() {
        claimRecognizers()
        scrollView.panGestureRecognizer.minimumNumberOfTouches = input?.fingerActs == true ? 2 : 1
    }

    /// Double tap: show the whole page, or go closer to the tapped point.
    func toggleZoom(at point: CGPoint) {
        guard geometry.isReady else { return }
        let fit = geometry.fitPageZoom
        setZoom(transform.zoom > fit * 1.05 ? fit : geometry.closerZoom, around: point)
    }

    // MARK: Scroll view

    private var isPinching: Bool {
        guard let pinch = scrollView.pinchGestureRecognizer else { return false }
        return pinch.state == .began || pinch.state == .changed
    }

    /// The recognizers work from any view, so they sit on the one that takes the touches.
    /// The scroll view may put its pinch recognizer back when the zoom limits change.
    private func claimRecognizers() {
        guard let target = input?.touchView else { return }
        for recognizer in [scrollView.panGestureRecognizer, scrollView.pinchGestureRecognizer] {
            guard let recognizer else { continue }
            if recognizer.view !== target { target.addGestureRecognizer(recognizer) }
            var types = [UITouch.TouchType.direct]
            if recognizer === scrollView.panGestureRecognizer, input?.tool == .readOnly { types.append(.pencil) }
            recognizer.allowedTouchTypes = types.map { NSNumber(value: $0.rawValue) }
            if recognizer.isEnabled != fingersAllowed { recognizer.isEnabled = fingersAllowed }
        }
        // Adding the same target again has no effect.
        scrollView.pinchGestureRecognizer?.addTarget(self, action: #selector(pinched(_:)))
    }

    /// Disabling also cancels a scroll in progress, and fingers already down when the
    /// recognizers come back are not picked up again.
    private func setFingersAllowed(_ allowed: Bool) {
        fingersAllowed = allowed
        claimRecognizers()
    }

    private func updateBounce() {
        scrollView.alwaysBounceHorizontal = turnAxis == .horizontal
        scrollView.alwaysBounceVertical = turnAxis == .vertical
    }

    /// Puts the scroll view somewhere allowed, at once, and stops any motion of its own.
    private func place(zoom: CGFloat, offset: CGPoint) {
        isPlacing = true
        let range = geometry.zoomRange
        if content.bounds.size != geometry.pageSize {
            scrollView.minimumZoomScale = min(1, range.lowerBound)
            scrollView.maximumZoomScale = max(1, range.upperBound)
            scrollView.zoomScale = 1
            content.frame = CGRect(origin: .zero, size: geometry.pageSize)
            scrollView.contentSize = geometry.pageSize
        }
        scrollView.minimumZoomScale = range.lowerBound
        scrollView.maximumZoomScale = range.upperBound
        scrollView.zoomScale = zoom
        updateInsets()
        scrollView.setContentOffset(geometry.clampedOffset(offset, zoom: zoom), animated: false)
        claimRecognizers()
        isPlacing = false
    }

    private func updateInsets() {
        let margin = geometry.margins(at: scrollView.zoomScale)
        let insets = UIEdgeInsets(top: margin.height, left: margin.width,
                                  bottom: margin.height + geometry.bottomInset, right: margin.width)
        if scrollView.contentInset != insets { scrollView.contentInset = insets }
    }

    /// Where the page is or is heading, apart from a turn in progress.
    private var settledTransform: PageTransform {
        var offset = scrollView.contentOffset
        let zoom = scrollView.zoomScale
        if turn != nil {
            // The turn shows this part of the drag itself.
            let inside = geometry.clampedOffset(offset, zoom: zoom)
            switch turnAxis {
            case .horizontal: offset.x = inside.x
            case .vertical: offset.y = inside.y
            }
        }
        return geometry.transform(offset: offset, zoom: zoom)
    }

    /// Works out what to show. A jump ends a glide. While the clock ticks, the delegate only hears
    /// from it: a pinch changes offset and zoom one after the other, and more than one frame per
    /// refresh piles up in front of the display.
    private func report(jump: Bool = false, now: Bool = false) {
        guard !isPlacing, geometry.isReady else { return }
        let target = settledTransform
        if jump {
            glide = nil
        } else if glide == nil, turn == nil, !isPinching, target.zoom != transform.zoom {
            // The scroll view animates its return from past the zoom limits in Core Animation
            // and only reports the end, so the way there is made up here.
            startGlide(from: transform, to: target)
        }
        let settled = glide?.applied(to: target, at: clock.now) ?? target
        let shift = turnShift
        transform = PageTransform(zoom: settled.zoom, origin: CGPoint(x: settled.origin.x + shift.dx,
                                                                      y: settled.origin.y + shift.dy))
        if jump || now || !clock.isTicking { deliver() }
    }

    private func deliver() {
        placeOverlay()
        guard transform != delivered else { return }
        delivered = transform
        delegate?.viewport(self, didChange: transform)
    }

    private func startGlide(from shown: PageTransform, to target: PageTransform) {
        glide = CameraGlide(from: shown, to: target, at: clock.now, after: glide)
        clock.start()
    }

    private func tick() -> Bool {
        if glide?.isAtRest(at: clock.now) == true { report(jump: true) }
        advanceTurn()
        report(now: true)
        if let turn, case .settling = turn.phase { return true }
        return glide != nil || isPinching
    }

    // MARK: Pinching

    @objc private func pinched(_ pinch: UIPinchGestureRecognizer) {
        guard geometry.isReady else { return }
        switch pinch.state {
        case .began:
            pinchCenter = pinch.location(in: pinch.view)
            leaveTurn()
            clock.start()
        case .changed:
            // With one finger left this would be that finger.
            if pinch.numberOfTouches > 1 { pinchCenter = pinch.location(in: pinch.view) }
        case .ended:
            coast(rate: PinchRules.rate(velocity: pinch.velocity, scale: pinch.scale))
        default:
            break
        }
    }

    /// A pinch that starts out as a drag has usually begun to pull at the page's edge.
    private func leaveTurn() {
        guard turn != nil else { return }
        finishTurn()
        report()
    }

    /// Lets a zoom that was still moving run out. The scroll view would stop it dead.
    private func coast(rate: CGFloat) {
        let zoom = scrollView.zoomScale
        let range = geometry.zoomRange
        // Past the limits the scroll view brings the page back.
        guard turn == nil, !UIAccessibility.isReduceMotionEnabled,
              zoom > range.lowerBound * 1.0005, zoom < range.upperBound * 0.9995 else { return }
        let target = PinchRules.restingZoom(from: zoom, rate: rate, in: geometry)
        guard abs(target / zoom - 1) > 0.001 else { return }

        // Placing the page ends the scroll view's own deceleration, so its speed goes along.
        let pan = scrollView.panGestureRecognizer
        let hasLetGo = pan.state == .ended && !scrollView.isDragging
        let push: CGPoint = hasLetGo ? pan.velocity(in: pan.view) : .zero
        let point = transform.toPage(pinchCenter)
        let speed = CameraGlide.Speed(zoom: zoom * rate, x: push.x - point.x * zoom * rate,
                                      y: push.y - point.y * zoom * rate)
        let end = CGPoint(x: pinchCenter.x + push.x / CameraGlide.frequency,
                          y: pinchCenter.y + push.y / CameraGlide.frequency)
        place(zoom: target, offset: geometry.offset(placing: point, at: end, zoom: target))
        glide = CameraGlide(from: transform, to: settledTransform, speed: speed, at: clock.now)
        clock.start()
        report()
    }

    // MARK: Page turns

    private var turnExtent: CGFloat {
        turnAxis == .horizontal ? geometry.viewSize.width : geometry.viewSize.height
    }

    /// From one page at rest to the next.
    private var turnSpan: CGFloat { turnExtent + Self.pageGap }

    private func vector(_ along: CGFloat) -> CGVector {
        turnAxis == .horizontal ? CGVector(dx: along, dy: 0) : CGVector(dx: 0, dy: along)
    }

    /// How far the turn has pushed the current page.
    private var turnShift: CGVector {
        guard let turn else { return .zero }
        let shown = turn.page == nil
            ? PageTurnRules.resisted(turn.distance, extent: turnExtent) : turn.distance
        return vector(turn.direction == .next ? -shown : shown)
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        guard geometry.isReady else { return }
        switch pan.state {
        case .began, .changed:
            if isPinching {
                releaseTurn(velocity: 0, mayCommit: false)
            } else {
                let travel = pan.translation(in: pan.view)
                followFinger(CGVector(dx: travel.x, dy: travel.y))
            }
        case .ended:
            let velocity = pan.velocity(in: pan.view)
            let towardsNext = turnAxis == .horizontal ? -velocity.x : -velocity.y
            releaseTurn(velocity: turn?.direction == .previous ? -towardsNext : towardsNext,
                        mayCommit: true)
        case .cancelled, .failed:
            releaseTurn(velocity: 0, mayCommit: false)
        default:
            break
        }
    }

    private func followFinger(_ travel: CGVector) {
        let towardsNext = turnAxis == .horizontal ? -travel.dx : -travel.dy
        guard var current = turn else {
            startTurn(travel: travel, towardsNext: towardsNext)
            return
        }
        let pull = current.direction == .next ? towardsNext : -towardsNext
        switch current.phase {
        case .dragging:
            break
        case .settling:
            // The finger takes hold of the pages where they are.
            current.phase = .dragging
            current.base = current.distance - pull
        case .fading:
            completeTurn()
            return
        }
        let wasReady = current.distance >= PageTurnRules.addDistance
        current.distance = current.base + pull
        if current.page == nil, !wasReady, current.distance >= PageTurnRules.addDistance {
            haptics.impactOccurred()
        }
        guard current.distance > 0 else {
            dropTurn()
            // The scroll view followed the finger too, which the turn has hidden so far.
            place(zoom: scrollView.zoomScale, offset: scrollView.contentOffset)
            report()
            return
        }
        turn = current
        if current.page != nil, current.distance >= turnSpan {
            passPage(pull: pull)
        } else {
            report()
        }
    }

    /// The finger pulled a whole page past, which happens in quick succession. It goes straight on
    /// to the page after that, or scrolls when there is more of this one to see.
    private func passPage(pull: CGFloat) {
        guard let passed = turn else { return }
        let excess = passed.distance - turnSpan
        completeTurn()
        let zoom = scrollView.zoomScale
        let limits = geometry.offsetLimits(at: zoom)
        let room = turnAxis == .horizontal ? limits.high.x - limits.low.x : limits.high.y - limits.low.y
        if room > 0.5 {
            let step = vector(passed.direction == .next ? excess : -excess)
            place(zoom: zoom, offset: CGPoint(x: scrollView.contentOffset.x + step.dx,
                                              y: scrollView.contentOffset.y + step.dy))
        } else if let page = delegate?.viewport(self, neighbourAt: passed.direction) {
            startTurn(passed.direction, to: page, distance: excess, base: excess - pull)
        }
        report()
    }

    private func startTurn(travel: CGVector, towardsNext: CGFloat) {
        guard PageTurnRules.starts(travel: travel, axis: turnAxis) else { return }
        let past = geometry.overscroll(scrollView.contentOffset, zoom: scrollView.zoomScale)
        let edge = turnAxis == .horizontal ? past.dx : past.dy
        guard abs(edge) > 0.5, edge * towardsNext > 0 else { return }
        let direction: PageTurn = edge > 0 ? .next : .previous
        let page = delegate?.viewport(self, neighbourAt: direction)
        guard page != nil || (direction == .next && offersNewPage) else { return }
        let distance = page == nil
            ? PageTurnRules.unresisted(abs(edge), extent: turnExtent) : abs(edge)
        if page == nil { haptics.prepare() }
        startTurn(direction, to: page, distance: distance, base: distance - abs(towardsNext))
        report()
    }

    private func startTurn(_ direction: PageTurn, to page: NeighbourPage?, distance: CGFloat,
                           base: CGFloat) {
        let zoom = scrollView.zoomScale
        let offset = geometry.clampedOffset(scrollView.contentOffset, zoom: zoom)
        let landing = geometry.landing(on: page?.size ?? geometry.pageSize, turn: direction,
                                       axis: turnAxis, zoom: zoom, offset: offset)
        turn = Turn(direction: direction, page: page, landingZoom: landing.zoom,
                    landingOffset: landing.offset, distance: distance, base: base)
        pictureTask?.cancel()
        guard let page else { return }
        let picture = overlay.showPage(paper: page.paper)
        let scale = min(landing.zoom * max(overlay.traitCollection.displayScale, 1),
                        Self.maximumPictureSide / max(page.size.width, page.size.height))
        pictureTask = Task { [weak self] in
            guard let self,
                  let image = await self.delegate?.viewport(self, pictureOf: direction, scale: scale),
                  !Task.isCancelled else { return }
            // Otherwise the main thread unpacks it in the middle of the turn.
            let prepared = await image.byPreparingForDisplay() ?? image
            guard !Task.isCancelled else { return }
            self.overlay.fill(picture, with: prepared)
        }
    }

    /// `velocity` is positive when pulling further.
    private func releaseTurn(velocity: CGFloat, mayCommit: Bool) {
        guard let current = turn, case .dragging = current.phase else { return }
        guard current.page == nil else {
            settleTurn(commits: mayCommit && PageTurnRules.commits(
                distance: current.distance, velocity: velocity, extent: turnExtent), velocity: velocity)
            return
        }
        if mayCommit, current.distance >= PageTurnRules.addDistance {
            delegate?.viewportDidRequestPage(self)
            // The app may have moved to the page by itself.
            guard turn != nil else { return }
            if let page = delegate?.viewport(self, neighbourAt: .next) {
                let shown = PageTurnRules.resisted(current.distance, extent: turnExtent)
                let share = PageTurnRules.resistedShare(at: current.distance, extent: turnExtent)
                startTurn(.next, to: page, distance: shown, base: 0)
                settleTurn(commits: true, velocity: velocity * share)
                return
            }
        }
        settleTurn(commits: false, velocity: velocity)
    }

    private func settleTurn(commits: Bool, velocity: CGFloat) {
        guard var current = turn else { return }
        if UIAccessibility.isReduceMotionEnabled {
            guard commits else {
                cancelTurn()
                return
            }
            current.distance = 0
            current.phase = .fading
            turn = current
            report()
            overlay.fadePageIn { [weak self] in
                guard let self, let turn = self.turn, case .fading = turn.phase else { return }
                self.completeTurn()
            }
            return
        }
        let left = commits ? max(0, turnSpan - current.distance) : current.distance
        // Any faster towards the resting place and the page would shoot past it.
        let spring = Spring(displacement: left,
                            velocity: max(commits ? -velocity : velocity, -left * Self.turnFrequency),
                            frequency: Self.turnFrequency)
        current.phase = .settling(spring, start: clock.now, commits: commits)
        turn = current
        clock.start()
        report()
    }

    private func advanceTurn() {
        let time = clock.now
        guard var current = turn,
              case .settling(let spring, let start, let commits) = current.phase else { return }
        let left = spring.value(at: time - start)
        current.distance = commits ? turnSpan - left : max(0, left)
        turn = current
        guard spring.isAtRest(at: time - start, tolerance: 0.5) else { return }
        if commits {
            completeTurn()
        } else {
            let past = geometry.overscroll(scrollView.contentOffset, zoom: scrollView.zoomScale)
            let edge = turnAxis == .horizontal ? past.dx : past.dy
            // The scroll view's own bounce is hidden by the turn, so let it end first.
            if abs(edge) < 0.5 || !scrollView.isDecelerating { cancelTurn() }
        }
    }

    /// The new page becomes the current one. If it was still on its way, it goes on from there.
    private func completeTurn() {
        guard let current = turn, let page = current.page else { return }
        turn = nil
        geometry.pageSize = page.size
        place(zoom: current.landingZoom, offset: current.landingOffset)
        overlay.keepPageAsCover()
        delegate?.viewport(self, didTurn: current.direction)

        let left = turnSpan - current.distance
        if case .settling(let spring, let start, _) = current.phase, left > 1 {
            let sign: CGFloat = current.direction == .next ? 1 : -1
            let away = vector(left * sign)
            let speed = vector(spring.velocity(at: clock.now - start) * sign)
            let target = settledTransform
            let shown = PageTransform(zoom: target.zoom, origin: CGPoint(x: target.origin.x + away.dx,
                                                                         y: target.origin.y + away.dy))
            glide = CameraGlide(from: shown, to: target, speed: .init(x: speed.dx, y: speed.dy), at: clock.now)
            clock.start()
            report(now: true)
        } else {
            report(jump: true)
        }

        coverRemoval?.cancel()
        coverRemoval = Task { [weak self] in
            guard let self else { return }
            await self.delegate?.viewportCanvasIsReady(self)
            guard !Task.isCancelled else { return }
            self.overlay.fadeCover()
        }
    }

    private func cancelTurn() {
        guard turn != nil else { return }
        let shown = transform
        dropTurn()
        if !scrollView.isDragging {
            place(zoom: geometry.clampedZoom(scrollView.zoomScale), offset: scrollView.contentOffset)
        }
        if !UIAccessibility.isReduceMotionEnabled { startGlide(from: shown, to: settledTransform) }
        report()
    }

    /// Ends a turn at once: a committed one arrives, any other one goes back.
    private func finishTurn() {
        if turn?.isCommitted == true { completeTurn() } else { cancelTurn() }
    }

    private func dropTurn() {
        turn = nil
        pictureTask?.cancel()
        overlay.removePage()
    }

    private func removeCover() {
        coverRemoval?.cancel()
        overlay.removeCover()
    }

    private func placeOverlay() {
        overlay.placeCover(transform.toView(CGRect(origin: .zero, size: geometry.pageSize)))
        guard let turn else { return }
        guard let page = turn.page else {
            overlay.showHint(progress: turn.distance / PageTurnRules.addDistance, axis: turnAxis,
                             visible: CGSize(width: geometry.viewSize.width,
                                             height: geometry.visibleHeight))
            return
        }
        let landing = geometry.transform(offset: turn.landingOffset, zoom: turn.landingZoom)
        var frame = landing.toView(CGRect(origin: .zero, size: page.size))
        if case .fading = turn.phase {} else {
            let left = turnSpan - turn.distance
            let shift = vector(turn.direction == .next ? left : -left)
            frame = frame.offsetBy(dx: shift.dx, dy: shift.dy)
        }
        overlay.placePage(frame)
    }
}

extension ViewportController: UIScrollViewDelegate {
    public func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }

    public func scrollViewDidScroll(_ scrollView: UIScrollView) { report() }

    public func scrollViewDidZoom(_ scrollView: UIScrollView) {
        guard !isPlacing, geometry.isReady else { return }
        isPlacing = true
        updateInsets()
        isPlacing = false
        report()
    }
}
