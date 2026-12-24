import CoreContracts
import CoreGraphics

/// Paths of a shape in unrotated page space.
struct ShapeGeometry {
    /// The whole centreline.
    let outline: CGPath
    /// What is stroked. Shorter than `outline` when an arrowhead covers the end.
    let shaft: CGPath
    /// Filled triangle. Nil without an arrowhead.
    let head: CGPath?

    init(_ shape: ShapeItem, in frame: CGRect) {
        guard shape.isConnector else {
            outline = Self.closedOutline(shape.kind, in: frame)
            shaft = outline
            head = nil
            return
        }
        func place(_ p: CGPoint) -> CGPoint {
            CGPoint(x: frame.minX + p.x * frame.width, y: frame.minY + p.y * frame.height)
        }
        let start = place(shape.start), end = place(shape.end)
        let dx = end.x - start.x, dy = end.y - start.y
        let bow: CGFloat = shape.kind == .curvedArrow ? 0.35 : 0
        let control = CGPoint(x: (start.x + end.x) / 2 + dy * bow, y: (start.y + end.y) / 2 - dx * bow)
        outline = Self.curve(from: start, control, to: end)

        let length = hypot(dx, dy)
        guard shape.kind != .line, length > 0.01 else {
            shaft = outline
            head = nil
            return
        }
        let size = min(max(9, shape.width * 4), length * 0.6)
        // Cut the curve where the head begins. Its speed at the end is twice the last control leg.
        let t = max(0, 1 - size * 0.85 / (2 * hypot(end.x - control.x, end.y - control.y)))
        func mix(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
        let leg = mix(start, control)
        let cut = mix(leg, mix(control, end))
        shaft = Self.curve(from: start, leg, to: cut)

        let reach = hypot(end.x - cut.x, end.y - cut.y)
        let ux = (end.x - cut.x) / reach, uy = (end.y - cut.y) / reach
        let base = CGPoint(x: end.x - ux * size, y: end.y - uy * size)
        let triangle = CGMutablePath()
        triangle.move(to: end)
        triangle.addLine(to: CGPoint(x: base.x - uy * size * 0.42, y: base.y + ux * size * 0.42))
        triangle.addLine(to: CGPoint(x: base.x + uy * size * 0.42, y: base.y - ux * size * 0.42))
        triangle.closeSubpath()
        head = triangle
    }

    private static func curve(from start: CGPoint, _ control: CGPoint, to end: CGPoint) -> CGPath {
        let path = CGMutablePath()
        path.move(to: start)
        path.addQuadCurve(to: end, control: control)
        return path
    }

    private static func closedOutline(_ kind: ShapeItem.Kind, in frame: CGRect) -> CGPath {
        let path = CGMutablePath()
        switch kind {
        case .ellipse:
            path.addEllipse(in: frame)
        case .triangle:
            path.addLines(between: [CGPoint(x: frame.midX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.maxY),
                                    CGPoint(x: frame.minX, y: frame.maxY)])
            path.closeSubpath()
        case .diamond:
            path.addLines(between: [CGPoint(x: frame.midX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.midY),
                                    CGPoint(x: frame.midX, y: frame.maxY), CGPoint(x: frame.minX, y: frame.midY)])
            path.closeSubpath()
        case .rectangle, .line, .arrow, .curvedArrow:
            path.addRect(frame)
        }
        return path
    }

    /// Largest useful box for text inside the shape. Nil for lines and arrows, which hold no text.
    static func textArea(_ kind: ShapeItem.Kind, in frame: CGRect) -> CGRect? {
        switch kind {
        case .rectangle: frame
        case .ellipse: frame.insetBy(dx: frame.width * 0.1464, dy: frame.height * 0.1464)
        case .diamond: frame.insetBy(dx: frame.width / 4, dy: frame.height / 4)
        case .triangle: CGRect(x: frame.minX + frame.width / 4, y: frame.midY,
                               width: frame.width / 2, height: frame.height / 2)
        case .line, .arrow, .curvedArrow: nil
        }
    }
}
