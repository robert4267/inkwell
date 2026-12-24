import CoreContracts
import DocumentStore
import InkEngine
import UIKit

/// Items with the ink that belongs on top of them.
struct ItemPicture: Equatable {
    var items: [PageItem]
    var strokes: [Stroke] = []
    var paper = Paper()

    /// Page area the picture covers. Null when it is empty.
    var extent: CGRect {
        let renderer = BackdropRenderer()
        let box = items.reduce(CGRect.null) { $0.union(renderer.extent(of: $1)) }
        return strokes.reduce(box) { $0.union($1.bounds?.insetBy(dx: -2, dy: -2) ?? .null) }
    }

    /// `context` is in page space. `scale` is pixels per page point.
    func draw(in context: CGContext, rect: CGRect, scale: CGFloat) {
        let extent = self.extent
        let area = rect.intersection(extent)
        guard !area.isEmpty else { return }
        // The renderer stops at the page edge, so give it a page exactly as large as the picture.
        let sheet = PageDocument(
            size: extent.size,
            paper: Paper(color: paper.color, template: PaperTemplate(kind: .blank, background: paper.template.background)),
            items: items.map { $0.with(frame: $0.frame.offsetBy(dx: -extent.minX, dy: -extent.minY)) })
        context.saveGState()
        context.translateBy(x: extent.minX, y: extent.minY)
        BackdropRenderer().draw(sheet, hiding: [], in: area.offsetBy(dx: -extent.minX, dy: -extent.minY),
                                scale: scale, context: context)
        context.restoreGState()
        for isUnder in [true, false] {
            for stroke in strokes where stroke.style.tool.rendersUnderInk == isUnder {
                InkSketch.draw(stroke, onDarkPaper: paper.isDark, in: context)
            }
        }
    }
}

/// Ink drawn with Core Graphics. Close to the Metal ink, for ink that has to lie on top of an
/// item shown by an overlay, and for small sticker pictures. Never used for writing.
enum InkSketch {
    static func draw(_ stroke: Stroke, onDarkPaper dark: Bool, in context: CGContext) {
        let nodes = StrokeShaper().nodes(for: stroke.points, style: stroke.style)
        guard let first = nodes.first else { return }
        let isMarker = stroke.style.tool.rendersUnderInk
        let color = isMarker ? stroke.style.color : stroke.style.color.adapted(toDarkPaper: dark)
        var alpha = CGFloat(color.alpha)
        if isMarker, dark { alpha = min(max(alpha * 0.7, 0.3), 0.42) }
        let solid = CGColor(srgbRed: CGFloat(color.red), green: CGFloat(color.green), blue: CGFloat(color.blue), alpha: 1)

        context.saveGState()
        defer { context.restoreGState() }
        context.setAlpha(alpha)
        if isMarker, !dark { context.setBlendMode(.multiply) }
        // One layer, so overlapping segments do not add up.
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        defer { context.endTransparencyLayer() }
        context.setBlendMode(.normal)
        context.setFillColor(solid)
        context.setStrokeColor(solid)
        context.setLineCap(.round)
        guard nodes.count > 1 else {
            let r = CGFloat(first.halfWidth)
            context.fillEllipse(in: CGRect(x: CGFloat(first.x) - r, y: CGFloat(first.y) - r, width: r * 2, height: r * 2))
            return
        }
        let period = max(stroke.style.width * 4, 0.1)
        for (a, b) in zip(nodes, nodes.dropFirst()) {
            if stroke.style.pattern != .solid, a.distance.truncatingRemainder(dividingBy: period) > period / 2 { continue }
            context.setLineWidth(width(from: a, to: b))
            context.move(to: a.location)
            context.addLine(to: b.location)
            context.strokePath()
        }
    }

    /// Width of the oval tip across the direction of travel.
    private static func width(from a: InkNode, to b: InkNode) -> CGFloat {
        let direction = atan2(b.y - a.y, b.x - a.x) + .pi / 2 - a.angle
        let long = a.halfWidth * cos(direction), short = a.halfThickness * sin(direction)
        return CGFloat(2 * (long * long + short * short).squareRoot())
    }
}

/// Shows a picture where it belongs on screen, sharp at any zoom. Never much larger than the canvas.
final class ItemPictureView: UIView {
    private var picture: ItemPicture?
    private var extent = CGRect.null
    private var zoom: CGFloat = 1
    /// Page space to the superview, as in the bitmap.
    private var drawn = CGAffineTransform.identity
    private var isDrawnTurned = false
    private var isWhole = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    /// `moved` changes the finished picture, in page space. While only that changes, nothing is redrawn.
    /// `canvas` is the visible area in the superview.
    func show(_ new: ItemPicture?, camera: PageTransform, moved: CGAffineTransform = .identity, canvas: CGRect) {
        guard let new, !new.items.isEmpty || !new.strokes.isEmpty else {
            picture = nil
            isHidden = true
            return
        }
        let isSame = picture == new && zoom == camera.zoom && !isHidden
        if picture != new { extent = new.extent }
        picture = new
        zoom = camera.zoom
        let wanted = moved.concatenating(camera.affine)
        if isSame, isWhole {
            let change = drawn.inverted().concatenating(wanted)
            if moved.isOnlyMove, !isDrawnTurned {
                // Whole pixels keep the picture sharp.
                let pixel = 1 / max(traitCollection.displayScale, 1)
                transform = CGAffineTransform(translationX: (change.tx / pixel).rounded() * pixel,
                                              y: (change.ty / pixel).rounded() * pixel)
                return
            }
            // Much larger than it was drawn, it would look blurred.
            if max(hypot(change.a, change.b), hypot(change.c, change.d)) <= 1.5 {
                // `transform` works around the centre.
                transform = CGAffineTransform(translationX: center.x, y: center.y).concatenating(change)
                    .concatenating(CGAffineTransform(translationX: -center.x, y: -center.y))
                return
            }
        }
        let place = extent.applying(wanted)
        // Drawn whole where possible, so that dragging it over the edge needs no redrawing.
        let fits = place.width * place.height <= canvas.width * canvas.height * 1.5
        let visible = (fits ? place : place.intersection(canvas)).integral
        transform = .identity
        guard !visible.isEmpty, !visible.isNull else {
            isWhole = false
            isHidden = true
            return
        }
        isHidden = false
        isWhole = fits
        drawn = wanted
        isDrawnTurned = !moved.isOnlyMove
        frame = visible
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let picture, let context = UIGraphicsGetCurrentContext() else { return }
        // The frame cannot be used here: the view may have been moved since `show`.
        let corner = CGPoint(x: center.x - bounds.width / 2, y: center.y - bounds.height / 2)
        let map = drawn.concatenating(CGAffineTransform(translationX: -corner.x, y: -corner.y))
        context.concatenate(map)
        picture.draw(in: context, rect: rect.applying(map.inverted()), scale: zoom * contentScaleFactor)
    }
}
