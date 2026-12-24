import CoreContracts
import DocumentStore
import InkEngine
import SwiftUI

/// A short move that joins the page before a change to the page after it. It only covers the page:
/// the change itself is already made, so nothing waits for it.
struct PageMotion {
    struct Pose: Equatable {
        /// Page space.
        var transform = CGAffineTransform.identity
        var opacity: CGFloat = 1
    }

    let id = UUID()
    /// The page after the change. Any further change ends the motion.
    let page: PageDocument
    /// Shown still behind the picture, which hides when the renderer catches up. Nil shows the page itself.
    let still: PageDocument?
    let picture: ItemPicture
    let from: Pose
    let to: Pose

    /// More ink than this takes too long to draw for a short motion.
    private static let strokeLimit = 400

    private init?(page: PageDocument, still: PageDocument?, picture: ItemPicture, from: Pose, to: Pose) {
        let area = picture.extent
        guard !area.isNull else { return nil }
        if let still {
            if still.paper.template.kind == .imported { return nil }
            var count = 0
            for stroke in still.strokes where stroke.bounds?.intersects(area) == true {
                count += 1
                if count > Self.strokeLimit { return nil }
            }
        }
        self.page = page
        self.still = still
        self.picture = picture
        self.from = from
        self.to = to
    }

    /// A sticky note folds into its marker or unfolds out of it.
    static func note(_ id: ItemID, from old: PageDocument, to new: PageDocument) -> PageMotion? {
        guard let before = old.items.first(where: { $0.id == id }), let after = new.items.first(where: { $0.id == id }),
              before.isCollapsedNote != after.isCollapsedNote else { return nil }
        let opens = before.isCollapsedNote
        let item = opens ? after : before, page = opens ? new : old
        let ink = Set(ItemEditor.strokes(onNote: id, in: page))
        let picture = ItemPicture(items: [item], strokes: page.strokes.filter { ink.contains($0.id) }, paper: page.paper)
        let folded = Pose(transform: folding(item), opacity: 0)
        return PageMotion(page: new, still: opens ? old : new, picture: picture,
                          from: opens ? folded : Pose(), to: opens ? Pose() : folded)
    }

    /// Shrinks an open note to the size of its marker, towards the same corner.
    static func folding(_ item: PageItem) -> CGAffineTransform {
        let frame = item.frame, marker = BackdropRenderer.markerFrame(ofNoteIn: frame)
        let scale = min(1, marker.width / max(frame.width, frame.height, 1))
        return item.rotationTransform.inverted()
            .concatenating(scaling(scale, around: marker.origin))
            .concatenating(item.rotationTransform)
    }

    /// The tape fades from the answer. Covering it again happens at once.
    static func tape(_ id: StrokeID, from old: PageDocument, to new: PageDocument) -> PageMotion? {
        guard let i = old.strokes.firstIndex(where: { $0.id == id }), !TapeEditor.isRevealed(old.strokes[i]),
              let after = new.strokes.first(where: { $0.id == id }), TapeEditor.isRevealed(after),
              let area = old.strokes[i].bounds else { return nil }
        // Ink written on the tape stays above it.
        let strokes = old.strokes[i...].filter { $0.bounds?.intersects(area) == true }
        guard strokes.count <= strokeLimit else { return nil }
        return PageMotion(page: new, still: nil, picture: ItemPicture(items: [], strokes: strokes, paper: old.paper),
                          from: Pose(), to: Pose(opacity: 0))
    }

    /// New things settle into their place.
    static func placed(items: [PageItem], strokes: [Stroke], from old: PageDocument, to new: PageDocument) -> PageMotion? {
        let picture = ItemPicture(items: items, strokes: strokes, paper: new.paper), box = picture.extent
        return PageMotion(page: new, still: old, picture: picture,
                          from: Pose(transform: scaling(0.88, around: CGPoint(x: box.midX, y: box.midY)), opacity: 0),
                          to: Pose())
    }

    private static func scaling(_ scale: CGFloat, around point: CGPoint) -> CGAffineTransform {
        CGAffineTransform(translationX: -point.x, y: -point.y)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: point.x, y: point.y))
    }
}

/// Plays one motion at a time, where the page is on screen when it starts.
final class PageMotionView: UIView {
    /// Longer than the renderer needs to paint the change.
    private static let duration: TimeInterval = 0.24

    private let still = PageAreaView(frame: .zero)
    /// Moved and faded as a whole.
    private let holder = UIView()
    private let picture = ItemPictureView(frame: .zero)
    private(set) var playing: PageMotion?
    private var camera = PageTransform.identity

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isHidden = true
        // Transforms then work from the corner, as in page space.
        holder.layer.anchorPoint = .zero
        holder.addSubview(picture)
        addSubview(still)
        addSubview(holder)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    func play(_ motion: PageMotion, camera: PageTransform) {
        stop()
        playing = motion
        self.camera = camera
        isHidden = false
        holder.bounds = CGRect(origin: .zero, size: bounds.size)
        holder.center = .zero
        picture.show(motion.picture, camera: camera, canvas: bounds)
        still.show(motion.still, area: motion.picture.extent, camera: camera, canvas: bounds)
        take(motion.from)
        let id = motion.id
        UIView.animate(withDuration: Self.duration, delay: 0, options: .curveEaseInOut) {
            self.take(motion.to)
        } completion: { [weak self] _ in
            if let self, self.playing?.id == id { self.stop() }
        }
    }

    /// Ends the motion as soon as the page moves or changes, so it never hides anything new.
    func check(page: PageDocument, camera: PageTransform) {
        guard let playing, camera != self.camera || page != playing.page else { return }
        stop()
    }

    func stop() {
        guard playing != nil else { return }
        playing = nil
        isHidden = true
        holder.layer.removeAllAnimations()
        picture.show(nil, camera: .identity, canvas: bounds)
        still.show(nil, area: .null, camera: .identity, canvas: bounds)
    }

    private func take(_ pose: PageMotion.Pose) {
        holder.alpha = pose.opacity
        guard !UIAccessibility.isReduceMotionEnabled else {
            holder.transform = .identity
            return
        }
        let place = camera.affine
        holder.transform = place.inverted().concatenating(pose.transform).concatenating(place)
    }
}

/// Part of a page, paper and ink included.
private final class PageAreaView: UIView {
    private var page: PageDocument?
    private var camera = PageTransform.identity

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    /// `area` is in page space.
    func show(_ page: PageDocument?, area: CGRect, camera: PageTransform, canvas: CGRect) {
        self.page = page
        self.camera = camera
        let visible = area.isNull ? .null : camera.toView(area).intersection(canvas)
        isHidden = page == nil || visible.isEmpty
        guard !isHidden else { return }
        self.frame = visible.integral
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let page, let context = UIGraphicsGetCurrentContext() else { return }
        context.translateBy(x: -frame.minX, y: -frame.minY)
        context.concatenate(camera.affine)
        let area = camera.toPage(rect.offsetBy(dx: frame.minX, dy: frame.minY))
            .intersection(CGRect(origin: .zero, size: page.size))
        guard !area.isEmpty else { return }
        context.clip(to: area)
        context.setFillColor(page.paper.background.uiColor.cgColor)
        context.fill(area)
        BackdropRenderer().draw(page, hiding: [], in: area, scale: camera.zoom * contentScaleFactor, context: context)
        let strokes = page.strokes.filter { $0.bounds?.insetBy(dx: -2, dy: -2).intersects(area) == true }
        for isUnder in [true, false] {
            for stroke in strokes where stroke.style.tool.rendersUnderInk == isUnder {
                InkSketch.draw(stroke, onDarkPaper: page.paper.isDark, in: context)
            }
        }
    }
}

extension PageTransform {
    /// Page space to view space.
    var affine: CGAffineTransform { CGAffineTransform(a: zoom, b: 0, c: 0, d: zoom, tx: origin.x, ty: origin.y) }
}

extension CALayer {
    /// Starts from what is on screen, so a change of mind halfway does not jump.
    func fade(to target: Float, duration: CFTimeInterval, timing: CAMediaTimingFunctionName = .easeOut) {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = presentation()?.opacity ?? opacity
        animation.toValue = target
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: timing)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        opacity = target
        CATransaction.commit()
        add(animation, forKey: "fade")
    }
}

/// Fades without moving anything, for views that follow the page. A view on its way out takes no touches.
struct QuietFade: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .allowsHitTesting(phase != .didDisappear)
    }
}

extension AnyTransition {
    /// Carries its own animation, so nothing else in the update is animated.
    @MainActor static var quietFade: AnyTransition { AnyTransition(QuietFade()).animation(Motion.quick) }
}
