import CoreContracts
import InkEngine
import SwiftUI

/// Outline and handles of the selection. Stays in place without one, so that the frame can fade
/// out while it follows the page, but then takes no touches.
struct SelectionLayer: View {
    let model: EditorModel

    var body: some View {
        SelectionHost(model: model, selection: model.selection, page: model.page,
                      transform: model.selectionTransform, camera: model.camera.transform,
                      connector: model.media.connector)
            .allowsHitTesting(model.selection != nil)
    }
}

private struct SelectionHost: UIViewRepresentable {
    let model: EditorModel
    let selection: PageSelection?
    let page: PageDocument
    let transform: CGAffineTransform
    let camera: PageTransform
    let connector: PageItem?

    func makeUIView(context: Context) -> SelectionView { SelectionView(model: model) }

    func updateUIView(_ view: SelectionView, context: Context) {
        view.update(selection, page: page, transform: transform, camera: camera, connector: connector)
    }
}

extension UIColor {
    static let mediaAccent = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.37, green: 0.69, blue: 0.96, alpha: 1)
            : UIColor(red: 0.12, green: 0.47, blue: 0.78, alpha: 1)
    }
}

/// Takes touches on handles and inside the selection only. The canvas gets all others.
final class SelectionView: UIView {
    private struct Drag {
        let touch: UITouch
        let handle: SelectionHandle
        /// View space.
        let start: CGPoint
        var hasMoved = false
    }

    private struct Pinch {
        let first: UITouch
        let second: UITouch
        /// Page space.
        let firstStart: CGPoint
        let secondStart: CGPoint
        /// What the first finger had done before the second one landed.
        let base: CGAffineTransform
    }

    /// Smallest side after resizing, page points.
    static let minimumSide: CGFloat = 16
    private static let slop: CGFloat = 4
    private static let snapReach: CGFloat = 6
    private static let anchorReach: CGFloat = 20

    private let model: EditorModel
    private var selection: PageSelection?
    private var page: PageDocument?
    private var camera = PageTransform.identity
    private var box: SelectionFrame?
    private var quad: SelectionQuad?
    private var connector: PageItem?
    private var drag: Drag? {
        didSet {
            let isPencil = drag?.touch.type == .pencil
            if isPencil != (oldValue?.touch.type == .pencil) { model.input.overlayPencil(isDown: isPencil) }
        }
    }
    private var pinch: Pinch?
    private var guides: [SnapGuide] = []
    /// What a dragged item can line up with. Collected once per drag.
    private var targets: [CGRect] = []
    /// Last thing snapped to, so that the pencil taps once per catch.
    private var caught: [CGPoint] = []

    /// Holds everything drawn, and fades as a whole.
    private let chrome = UIView()
    private var isShown = false
    private let outline = CAShapeLayer()
    private let guideLines = CAShapeLayer()
    private let anchorDots = CAShapeLayer()
    private let knobs = CAShapeLayer()
    private let turnIcon = UIImageView()
    private lazy var feedback = UICanvasFeedbackGenerator(view: self)

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        outline.fillColor = nil
        outline.lineWidth = 1.5
        guideLines.fillColor = nil
        guideLines.lineWidth = 1
        guideLines.opacity = 0
        anchorDots.lineWidth = 1.5
        knobs.lineWidth = 1.5
        knobs.shadowOpacity = 0.2
        knobs.shadowRadius = 2
        knobs.shadowOffset = CGSize(width: 0, height: 1)
        chrome.isUserInteractionEnabled = false
        chrome.alpha = 0
        addSubview(chrome)
        for layer in [outline, guideLines, anchorDots, knobs] { chrome.layer.addSublayer(layer) }
        turnIcon.image = UIImage(systemName: "arrow.clockwise",
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        turnIcon.contentMode = .center
        turnIcon.tintColor = .mediaAccent
        chrome.addSubview(turnIcon)
        accessibilityLabel = "Selection"
        accessibilityHint = "Drag to move. Use the menu next to it for more."
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: SelectionView, _: UITraitCollection) in
            view.redraw()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    func update(_ new: PageSelection?, page: PageDocument, transform: CGAffineTransform,
                camera: PageTransform, connector: PageItem?) {
        guard let new else { return leave(page: page, camera: camera) }
        if selection?.items != new.items || selection?.strokes != new.strokes {
            reset()
            appear()
        }
        if new != selection || page != self.page {
            box = SelectionFrame(new, in: page)
            selection = new
            self.page = page
        }
        self.camera = camera
        self.connector = connector
        if let connector, let ends = ItemEditor.ends(of: connector) {
            quad = SelectionFrame(rect: connector.frame, handles: [.start, .end], ends: [ends.start, ends.end])
                .quad(moved: .identity, camera: camera)
        } else {
            quad = box?.quad(moved: transform, camera: camera)
        }
        redraw()
    }

    // MARK: Appearance

    /// A frame around something else starts from nothing instead of jumping there.
    /// Around the selection, not the whole page that this view covers.
    override var accessibilityFrame: CGRect {
        get { quad.map { UIAccessibility.convertToScreenCoordinates($0.bounds, in: self) } ?? .zero }
        set { super.accessibilityFrame = newValue }
    }

    private func appear() {
        isShown = true
        isAccessibilityElement = true
        chrome.layer.removeAllAnimations()
        chrome.alpha = 0
        UIView.animate(withDuration: 0.16, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.chrome.alpha = 1
        }
    }

    private func leave(page new: PageDocument, camera: PageTransform) {
        guard box != nil else { return }
        self.camera = camera
        if isShown {
            isShown = false
            isAccessibilityElement = false
            reset()
            selection = nil
            connector = nil
            UIView.animate(withDuration: 0.14, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                self.chrome.alpha = 0
            } completion: { [weak self] _ in
                if let self, !self.isShown { self.vanish() }
            }
        }
        // The frame belongs to the page it was on.
        guard page?.id == new.id else { return vanish() }
        quad = box?.quad(moved: .identity, camera: camera)
        redraw()
    }

    private func vanish() {
        box = nil
        quad = nil
        page = nil
        redraw()
    }

    private func redraw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let accent = UIColor.mediaAccent.resolvedColor(with: traitCollection).cgColor
        outline.strokeColor = accent
        guideLines.strokeColor = UIColor.systemPink.resolvedColor(with: traitCollection).cgColor
        anchorDots.strokeColor = accent
        knobs.fillColor = UIColor.white.cgColor
        knobs.strokeColor = accent
        guard let quad else {
            for layer in [outline, guideLines, anchorDots, knobs] { layer.path = nil }
            knobs.shadowPath = nil
            turnIcon.isHidden = true
            return
        }

        let edge = CGMutablePath()
        if quad.ends.isEmpty {
            edge.addLines(between: quad.corners)
            edge.closeSubpath()
        }
        let knobPath = CGMutablePath()
        for handle in SelectionHandle.allCases {
            guard let place = quad.position(of: handle) else { continue }
            var radius: CGFloat = 6
            if handle == .rotate { radius = 12 } else if SelectionHandle.sides.contains(handle) { radius = 4.5 }
            knobPath.addEllipse(in: CGRect(x: place.x - radius, y: place.y - radius, width: radius * 2, height: radius * 2))
        }
        outline.path = edge
        knobs.path = knobPath
        // Without it the shadow is worked out from the pixels in every frame.
        knobs.shadowPath = knobPath
        let turn = quad.position(of: .rotate)
        turnIcon.isHidden = turn == nil
        if let turn { turnIcon.frame = CGRect(x: turn.x - 12, y: turn.y - 12, width: 24, height: 24) }

        // Without guides the last ones stay while they fade.
        if !guides.isEmpty {
            let lines = CGMutablePath()
            for guide in guides {
                lines.move(to: camera.toView(guide.from))
                lines.addLine(to: camera.toView(guide.to))
            }
            guideLines.path = lines
        }
        let strength: Float = guides.isEmpty ? 0 : 1
        if guideLines.opacity != strength { guideLines.fade(to: strength, duration: 0.12) }
        drawAnchors(accent)
    }

    /// Places a dragged line end can hold on to. The ones in use are filled.
    private func drawAnchors(_ accent: CGColor) {
        guard let connector, let page, case .shape(let shape) = connector.content,
              let ends = ItemEditor.ends(of: connector) else {
            anchorDots.path = nil
            return
        }
        var used: [CGPoint] = []
        if shape.startItem != nil { used.append(ends.start) }
        if shape.endItem != nil { used.append(ends.end) }
        let path = CGMutablePath()
        for item in page.items where item.id != connector.id {
            for anchor in ItemEditor.anchors(of: item) {
                let place = camera.toView(anchor)
                let isUsed = used.contains { hypot($0.x - anchor.x, $0.y - anchor.y) < 0.5 }
                let radius: CGFloat = isUsed ? 10 : 4
                path.addEllipse(in: CGRect(x: place.x - radius, y: place.y - radius, width: radius * 2, height: radius * 2))
            }
        }
        anchorDots.fillColor = accent.copy(alpha: 0.35)
        anchorDots.path = path
    }

    // MARK: Touches

    /// Without a window the end of a drag never comes, and the canvas would wait for it.
    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil { reset() }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        selection != nil && quad?.hit(point) != nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let pencil = touches.first(where: { $0.type == .pencil }) {
            // A resting hand must not fight the pencil.
            guard drag?.touch.type != .pencil else { return }
            cancel()
            begin(pencil)
            return
        }
        // A finger beside the pencil, or just after it, is a resting hand.
        guard !model.input.isRejectingFingers else { return }
        // Both fingers may land together.
        var waiting = Array(touches)
        if drag == nil, !waiting.isEmpty { begin(waiting.removeFirst()) }
        guard let drag, let touch = waiting.first else { return }
        if drag.touch.type != .pencil, drag.handle == .body, pinch == nil, box?.handles.contains(.topLeft) == true {
            startPinch(drag.touch, touch)
        }
    }

    private func begin(_ touch: UITouch) {
        let place = touch.location(in: self)
        guard let handle = quad?.hit(place) else { return }
        drag = Drag(touch: touch, handle: handle, start: place)
        caught = []
        targets = []
        guard handle == .body || handle.unit != nil, let selection, let page, !selection.items.isEmpty else { return }
        let own = Set(selection.items)
        targets = page.items.filter { !own.contains($0.id) && !$0.isConnector }.map(\.bounds)
    }

    private func startPinch(_ first: UITouch, _ second: UITouch) {
        pinch = Pinch(first: first, second: second, firstStart: camera.toPage(first.location(in: self)),
                      secondStart: camera.toPage(second.location(in: self)), base: model.selectionTransform)
        drag?.hasMoved = true
        guides = []
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let pinch {
            follow(pinch)
            return
        }
        guard var current = drag, touches.contains(current.touch) else { return }
        let place = current.touch.location(in: self)
        if !current.hasMoved {
            guard hypot(place.x - current.start.x, place.y - current.start.y) >= Self.slop else { return }
            current.hasMoved = true
            drag = current
        }
        follow(current, to: place)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let pinch {
            guard touches.contains(pinch.first) || touches.contains(pinch.second) else { return }
            finish()
            return
        }
        guard let current = drag, touches.contains(current.touch) else { return }
        if current.hasMoved {
            finish()
        } else {
            drag = nil
            tapped(at: camera.toPage(current.start), count: current.touch.tapCount)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let drag, touches.contains(drag.touch) || pinch.map({ touches.contains($0.second) }) == true
        else { return }
        cancel()
    }

    // MARK: Dragging

    private func follow(_ pinch: Pinch) {
        let a = camera.toPage(pinch.first.location(in: self)), b = camera.toPage(pinch.second.location(in: self))
        let change = Self.pinch(from: (pinch.firstStart, pinch.secondStart), to: (a, b))
        guard let box, change.a > 0 else { return }
        let total = pinch.base.concatenating(change)
        let longest = max(box.rect.width, box.rect.height)
        guard longest * total.a >= min(Self.minimumSide, longest) else { return }
        model.transformSelection(total)
    }

    /// Scales and moves so that both fingers stay on what they touched. Does not turn.
    static func pinch(from old: (CGPoint, CGPoint), to new: (CGPoint, CGPoint)) -> CGAffineTransform {
        let before = hypot(old.1.x - old.0.x, old.1.y - old.0.y)
        guard before > 0.01 else { return .identity }
        let scale = hypot(new.1.x - new.0.x, new.1.y - new.0.y) / before
        return CGAffineTransform(translationX: -(old.0.x + old.1.x) / 2, y: -(old.0.y + old.1.y) / 2)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: (new.0.x + new.1.x) / 2, y: (new.0.y + new.1.y) / 2))
    }

    private func follow(_ drag: Drag, to place: CGPoint) {
        guard let box else { return }
        let start = camera.toPage(drag.start), now = camera.toPage(place)
        let delta = CGVector(dx: now.x - start.x, dy: now.y - start.y)
        switch drag.handle {
        case .start, .end:
            moveEnd(drag.handle, by: delta, at: place)
        case .body:
            let shift = aligned(delta)
            catchGuides(at: place)
            model.transformSelection(CGAffineTransform(translationX: shift.dx, y: shift.dy))
        case .rotate:
            let turn = box.rotating(from: start, to: now)
            let degrees = (atan2(turn.transform.b, turn.transform.a) * 180 / .pi).rounded()
            catches(turn.isSnapped ? [CGPoint(x: degrees, y: 0)] : [], at: place)
            model.transformSelection(turn.transform)
        case .topLeft, .topRight, .bottomRight, .bottomLeft, .top, .right, .bottom, .left:
            var pull = delta
            guides = []
            if let page, selection?.items.isEmpty == false {
                let snap = Snapping.resize(box, drag.handle, by: delta, minimum: Self.minimumSide, with: targets,
                                           page: page.size, reach: Self.snapReach / camera.zoom)
                pull = snap.delta
                guides = snap.guides
            }
            catchGuides(at: place)
            model.transformSelection(box.resizing(drag.handle, by: pull, minimum: Self.minimumSide))
        }
    }

    /// Only the coordinate that lines up counts. The length of a guide changes all the time.
    private func catchGuides(at place: CGPoint) {
        catches(guides.map { $0.from.x == $0.to.x ? CGPoint(x: $0.from.x, y: 0) : CGPoint(x: 0, y: $0.from.y) }, at: place)
    }

    /// Handwriting moves freely. Items line up with the page centre and each other.
    private func aligned(_ delta: CGVector) -> CGVector {
        guides = []
        guard let selection, let page, !selection.items.isEmpty else { return delta }
        let snap = Snapping.align(selection.bounds.offsetBy(dx: delta.dx, dy: delta.dy), with: targets,
                                  page: page.size, reach: Self.snapReach / camera.zoom)
        guides = snap.guides
        return CGVector(dx: delta.dx + snap.offset.dx, dy: delta.dy + snap.offset.dy)
    }

    private func moveEnd(_ handle: SelectionHandle, by delta: CGVector, at place: CGPoint) {
        guard let page, let id = selection?.items.first, let item = page.items.first(where: { $0.id == id }),
              case .shape(let shape) = item.content, let ends = ItemEditor.ends(of: item) else { return }
        let old = handle == .start ? ends.start : ends.end
        let wanted = CGPoint(x: old.x + delta.dx, y: old.y + delta.dy)
        let other = handle == .start ? ends.end : ends.start
        var anchor = ItemEditor.nearestAnchor(to: wanted, in: page, within: Self.anchorReach / camera.zoom,
                                              excluding: [id])
        if anchor?.point == other { anchor = nil }
        catches(anchor.map { [$0.point] } ?? [], at: place)
        let point = anchor?.point ?? wanted
        // An identity transform makes the renderer leave the old line out.
        if !model.isTransformingSelection { model.transformSelection(.identity) }
        model.media.connector = handle == .start
            ? ItemEditor.connector(item, from: point, to: ends.end, startItem: anchor?.item, endItem: shape.endItem)
            : ItemEditor.connector(item, from: ends.start, to: point, startItem: shape.startItem, endItem: anchor?.item)
    }

    private func catches(_ new: [CGPoint], at place: CGPoint) {
        if new.contains(where: { !caught.contains($0) }) { feedback.alignmentOccurred(at: place) }
        caught = new
    }

    private func finish() {
        reset()
        if let changed = model.media.connector {
            model.media.connector = nil
            model.replace(changed)
            model.commitSelectionTransform()
            return
        }
        let ids = selection?.items ?? []
        let resized = !model.selectionTransform.isOnlyMove
        model.group {
            model.commitSelectionTransform()
            guard resized else { return }
            for item in SelectionPreview.refitted(ids, in: model.page) { model.replace(item) }
        }
    }

    private func cancel() {
        let isActive = drag?.hasMoved == true
        reset()
        guard isActive else { return }
        model.media.connector = nil
        model.transformSelection(.identity)
        model.commitSelectionTransform()
    }

    private func reset() {
        drag = nil
        pinch = nil
        guides = []
        caught = []
    }

    // MARK: Taps

    private func tapped(at point: CGPoint, count: Int) {
        if let item = model.singleItem, item.isCollapsedNote {
            model.toggleCollapsed(item)
        } else if count == 2, let item = model.singleItem, item.holdsText {
            model.editText(of: item)
        } else if model.tools.active == .pointer, model.singleItem != nil {
            model.inkInput(didTapAt: point)
        } else {
            model.media.hidesMenu.toggle()
        }
    }
}
