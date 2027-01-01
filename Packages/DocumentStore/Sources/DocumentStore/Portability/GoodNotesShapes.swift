import CoreContracts
import CoreGraphics
import Foundation

/// Turns the shapes and lines of a GoodNotes file into ink and page items.
///
/// Neat outlines made from a pen stroke stay ink, as they are in GoodNotes. What was made with the newer
/// shape tool becomes a shape that can still be changed, as far as Inkwell has one like it.
enum GoodNotesShapes {
    private static let scale = CGFloat(GoodNotesInk.scale)

    // MARK: Places

    /// Where a box lies. GoodNotes turns and enlarges it around its top left corner.
    struct Placement {
        let frame: CGRect
        let rotation: CGFloat
        /// Text and lines in the box grow with it.
        let factor: CGFloat

        /// Nil when the file does not say how large it is and there is no `size`, in GoodNotes units, to use instead.
        init?(_ box: ProtoMessage, size fallback: CGSize? = nil) {
            guard let place = box.message(20) else { return nil }
            let fixed = box.message(21)?.message(2).flatMap(GoodNotesIndex.size)
            guard let size = fixed ?? fallback else { return nil }
            factor = CGFloat(place.float(3) ?? 1)
            guard factor > 0, factor < 1000 else { return nil }
            rotation = CGFloat(place.float(2) ?? 0)
            let origin = GoodNotesShapes.point(place.message(1)) ?? .zero
            let width = size.width * scale * factor, height = size.height * scale * factor
            let toMiddle = CGPoint(x: width / 2, y: height / 2).applying(CGAffineTransform(rotationAngle: rotation))
            let left: CGFloat = origin.x + toMiddle.x - width / 2
            let top: CGFloat = origin.y + toMiddle.y - height / 2
            frame = CGRect(x: left, y: top, width: width, height: height)
        }
    }

    /// In page points. Missing numbers are 0, because the format leaves out zeros.
    static func point(_ message: ProtoMessage?) -> CGPoint? {
        guard let message else { return nil }
        // Some places are wrapped once more.
        if let inner = message.message(1) ?? message.message(2) { return point(inner) }
        return CGPoint(x: CGFloat(message.float(1) ?? 0) * scale, y: CGFloat(message.float(2) ?? 0) * scale)
    }

    /// Nil when it is not there or cannot be seen. Unlike with pens, a missing opacity means see-through.
    static func fill(_ message: ProtoMessage?) -> InkColor? {
        guard let message else { return nil }
        if let inner = message.message(1) { return fill(inner) }
        guard let alpha = message.float(4), alpha > 0 else { return nil }
        return GoodNotesInk.color(message)
    }

    // MARK: Outlines made from a stroke

    private enum Outline {
        case corners([CGPoint])
        /// Dense enough to draw as it is.
        case curve([CGPoint])
        case rectangle(CGRect)
        case ellipse(CGRect, angle: CGFloat)

        /// `shift` is how far it was moved since.
        init?(_ geometry: ProtoMessage, shift: SIMD2<Float>) {
            let dx = CGFloat(shift.x) * scale, dy = CGFloat(shift.y) * scale
            func place(_ message: ProtoMessage?) -> CGPoint? {
                point(message).map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
            }
            func box(_ message: ProtoMessage, half: Bool) -> CGRect? {
                guard let center = place(message.message(1)), let size = message.message(2) else { return nil }
                let grow = scale * (half ? 2 : 1)
                let width = CGFloat(size.float(1) ?? 0) * grow, height = CGFloat(size.float(2) ?? 0) * grow
                guard width >= 0, height >= 0, width + height > 0 else { return nil }
                return CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
            }
            if let ellipse = geometry.message(4) {
                guard let frame = box(ellipse, half: true) else { return nil }
                self = .ellipse(frame, angle: CGFloat(ellipse.float(3) ?? 0))
            } else if let rectangle = geometry.message(3) {
                guard let frame = box(rectangle, half: false) else { return nil }
                self = .rectangle(frame)
            } else if let arc = geometry.message(2) {
                guard let start = place(arc.message(1)), let control = place(arc.message(2)),
                      let end = place(arc.message(3)) else { return nil }
                self = .curve(GoodNotesShapes.curve(from: start, control, to: end))
            } else {
                let corners = geometry.messages(1).compactMap { place($0) }
                guard corners.count > 1 else { return nil }
                self = .corners(corners)
            }
        }

        var line: [CGPoint] {
            switch self {
            case .corners(let corners): return GoodNotesShapes.edges(corners)
            case .curve(let points): return points
            case .rectangle(let box):
                return GoodNotesShapes.edges([
                    CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                    CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.minX, y: box.minY),
                ])
            case .ellipse(let box, let angle):
                let turn = CGAffineTransform(translationX: box.midX, y: box.midY).rotated(by: angle)
                let steps = Int(min(max((box.width + box.height) * 0.8, 48), 600))
                let step: CGFloat = 2 * CGFloat.pi / CGFloat(steps)
                return (0...steps).map { (i: Int) -> CGPoint in
                    let t: CGFloat = CGFloat(i) * step
                    let x: CGFloat = cos(t) * box.width / 2
                    let y: CGFloat = sin(t) * box.height / 2
                    return CGPoint(x: x, y: y).applying(turn)
                }
            }
        }
    }

    /// `ink` is a stroke whose outline is described in field 9 instead of drawn.
    static func stroke(_ ink: ProtoMessage) throws -> Stroke {
        guard let geometry = ink.message(9), let width = geometry.float(15), width > 0, width < 2000,
              let outline = Outline(geometry, shift: GoodNotesInk.shift(of: ink)) else { throw GoodNotesInk.Unreadable() }
        let (tool, color) = try GoodNotesInk.look(of: ink)
        return stroke(outline.line, tool: tool, color: color, width: CGFloat(width) * scale)
    }

    /// The see-through colour inside an outline is a thing of its own. Nil for forms Inkwell cannot fill.
    static func filling(_ fill: ProtoMessage) -> PageItem? {
        guard let geometry = fill.message(4), let color = Self.fill(fill.message(7)),
              let outline = Outline(geometry, shift: GoodNotesInk.shift(of: fill)) else { return nil }
        switch outline {
        case .rectangle(let frame):
            return PageItem(frame: frame, content: .shape(ShapeItem(kind: .rectangle, width: 0, fill: color)))
        case .ellipse(let frame, let angle):
            return PageItem(frame: frame, rotation: angle, content: .shape(ShapeItem(kind: .ellipse, width: 0, fill: color)))
        case .corners, .curve: return nil
        }
    }

    // MARK: The shape tool

    /// How the edge of a box or a line is drawn.
    struct Edge {
        let color: InkColor
        let width: CGFloat
        let pattern: StrokePattern

        /// Nil when nothing would be seen.
        init?(_ message: ProtoMessage?, factor: CGFloat = 1) {
            guard let message, let width = message.float(1), width > 0, width < 2000,
                  let color = GoodNotesShapes.fill(message.message(3)) else { return nil }
            self.color = color
            self.width = CGFloat(width) * scale * factor
            pattern = message.message(2)?.message(2) == nil ? .solid : .dashed
        }
    }

    enum Box {
        case text(background: InkColor?, edge: Edge?, cornerRadius: CGFloat)
        case shape(ShapeItem.Kind, fill: InkColor?, edge: Edge?)
        /// Corners from 0 to 1 in both directions.
        case polygon([CGPoint], fill: InkColor?, edge: Edge?)
    }

    static func box(_ box: ProtoMessage, hasText: Bool, factor: CGFloat) -> Box {
        let fill = Self.fill(box.message(30)), edge = Edge(box.message(31), factor: factor)
        let geometry = box.message(22)
        if let polygon = geometry?.message(3) {
            let corners = polygon.messages(1).map { CGPoint(x: CGFloat($0.float(1) ?? 0), y: CGFloat($0.float(2) ?? 0)) }
            for (kind, model) in Self.known where matches(corners, model) { return .shape(kind, fill: fill, edge: edge) }
            return .polygon(corners, fill: fill, edge: edge)
        }
        if geometry?.bytes(2) != nil { return .shape(.ellipse, fill: fill, edge: edge) }
        guard hasText else { return .shape(.rectangle, fill: fill, edge: edge) }
        let radius = CGFloat(geometry?.message(1)?.float(1) ?? 0) * scale * factor
        return .text(background: fill, edge: edge, cornerRadius: max(radius, 0))
    }

    private static let known: [(ShapeItem.Kind, [CGPoint])] = [
        (.triangle, [CGPoint(x: 0.5, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]),
        (.diamond, [CGPoint(x: 0.5, y: 0), CGPoint(x: 1, y: 0.5), CGPoint(x: 0.5, y: 1), CGPoint(x: 0, y: 0.5)]),
    ]

    private static func matches(_ corners: [CGPoint], _ model: [CGPoint]) -> Bool {
        corners.count == model.count && model.allSatisfy { place in
            corners.contains { abs($0.x - place.x) < 0.02 && abs($0.y - place.y) < 0.02 }
        }
    }

    /// A closed form that Inkwell has no shape for, as ink.
    static func stroke(around corners: [CGPoint], in placement: Placement, edge: Edge) -> Stroke? {
        guard corners.count > 1, let first = corners.first else { return nil }
        let frame = placement.frame
        let turn = PageItem(frame: frame, rotation: placement.rotation, content: .shape(ShapeItem(kind: .rectangle)))
            .rotationTransform
        let places = (corners + [first]).map { (corner: CGPoint) -> CGPoint in
            let x: CGFloat = frame.minX + corner.x * frame.width
            let y: CGFloat = frame.minY + corner.y * frame.height
            return CGPoint(x: x, y: y).applying(turn)
        }
        return stroke(edges(places), tool: .ballPen, color: edge.color, width: edge.width, pattern: edge.pattern)
    }

    /// A line or an arrow. Straight ones can still be changed, the others become ink.
    static func line(_ line: ProtoMessage) -> (items: [PageItem], strokes: [Stroke])? {
        let elbow = line.message(21), path = line.message(20) ?? elbow
        guard let path, let start = point(path.message(1)), let end = point(path.message(3)), start != end,
              let edge = Edge(line.message(32)) else { return nil }
        func hasHead(_ field: Int) -> Bool { (line.number(field) ?? line.message(field)?.number(1) ?? 0) != 0 }
        let headAtStart = hasHead(30), headAtEnd = hasHead(31)

        var route = [start, end]
        var isCurved = false
        if line.message(20) != nil {
            // The handle in the middle lies on the line.
            if let middle = point(path.message(2)), distance(middle, from: start, to: end) > 0.5 {
                let x: CGFloat = 2 * middle.x - (start.x + end.x) / 2
                let y: CGFloat = 2 * middle.y - (start.y + end.y) / 2
                route = curve(from: start, CGPoint(x: x, y: y), to: end)
                isCurved = true
            }
        } else if let knee = point(path.message(5)) {
            route = [start, knee, end]
        }

        if route.count == 2, !(headAtStart && headAtEnd) {
            let (from, to) = headAtStart ? (end, start) : (start, end)
            let frame = CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(from.x - to.x), height: abs(from.y - to.y))
            func part(_ p: CGPoint) -> CGPoint {
                let x: CGFloat = frame.width > 0 ? (p.x - frame.minX) / frame.width : 0
                let y: CGFloat = frame.height > 0 ? (p.y - frame.minY) / frame.height : 0
                return CGPoint(x: x, y: y)
            }
            let shape = ShapeItem(kind: headAtStart || headAtEnd ? .arrow : .line, color: edge.color, width: edge.width,
                                  pattern: edge.pattern, start: part(from), end: part(to))
            return ([PageItem(frame: frame, content: .shape(shape))], [])
        }
        func ink(_ points: [CGPoint], _ pattern: StrokePattern) -> Stroke {
            stroke(points, tool: .ballPen, color: edge.color, width: edge.width, pattern: pattern)
        }
        var strokes = [ink(isCurved ? route : edges(route), edge.pattern)]
        if headAtStart { strokes.append(ink(head(at: start, from: route[1], width: edge.width), .solid)) }
        if headAtEnd { strokes.append(ink(head(at: end, from: route[route.count - 2], width: edge.width), .solid)) }
        return ([], strokes)
    }

    // MARK: Drawing

    private static func stroke(_ points: [CGPoint], tool: InkTool, color: InkColor, width: CGFloat,
                               pattern: StrokePattern = .solid) -> Stroke {
        // Without smoothing, which would round off the corners.
        Stroke(style: InkStyle(tool: tool, color: color, width: max(Float(width), 0.05), pattern: pattern, tipSharpness: 0,
                               pressureSensitivity: 0, tipFlatness: 0, stabilization: 0),
               points: points.enumerated().map { i, place in
                   StrokePoint(x: Float(place.x), y: Float(place.y), force: 0.25, altitude: .pi / 2, azimuth: 0,
                               rollAngle: 0, timestamp: Double(i) * 0.1)
               })
    }

    /// Straight lines from corner to corner. Points right beside each corner keep the curve through all of them
    /// from cutting it.
    private static func edges(_ corners: [CGPoint]) -> [CGPoint] {
        let beside: CGFloat = 0.25
        var result = Array(corners.prefix(1))
        for (a, b) in zip(corners, corners.dropFirst()) {
            let across: CGFloat = b.x - a.x, down: CGFloat = b.y - a.y
            let length: CGFloat = hypot(across, down)
            if length > 4 * beside {
                let margin: CGFloat = beside / length
                let stops: [CGFloat] = [margin, 0.5, 1 - margin]
                for along in stops {
                    result.append(CGPoint(x: a.x + across * along, y: a.y + down * along))
                }
            }
            result.append(b)
        }
        return result
    }

    private static func curve(from start: CGPoint, _ control: CGPoint, to end: CGPoint) -> [CGPoint] {
        let before: CGFloat = hypot(control.x - start.x, control.y - start.y)
        let after: CGFloat = hypot(end.x - control.x, end.y - control.y)
        let steps = Int(min(max((before + after) / 4, 12), 300))
        return (0...steps).map { (i: Int) -> CGPoint in
            let t: CGFloat = CGFloat(i) / CGFloat(steps)
            let u: CGFloat = 1 - t
            let first: CGFloat = u * u, middle: CGFloat = 2 * u * t, last: CGFloat = t * t
            let x: CGFloat = first * start.x + middle * control.x + last * end.x
            let y: CGFloat = first * start.y + middle * control.y + last * end.y
            return CGPoint(x: x, y: y)
        }
    }

    /// Both sides of an open arrowhead in one go.
    private static func head(at tip: CGPoint, from before: CGPoint, width: CGFloat) -> [CGPoint] {
        let angle: CGFloat = atan2(before.y - tip.y, before.x - tip.x)
        let size: CGFloat = max(9, width * 4)
        func side(_ angle: CGFloat) -> CGPoint {
            CGPoint(x: tip.x + cos(angle) * size, y: tip.y + sin(angle) * size)
        }
        return edges([side(angle - 0.45), tip, side(angle + 0.45)])
    }

    private static func distance(_ p: CGPoint, from a: CGPoint, to b: CGPoint) -> CGFloat {
        let across: CGFloat = b.x - a.x, down: CGFloat = b.y - a.y
        let area: CGFloat = across * (p.y - a.y) - down * (p.x - a.x)
        return abs(area) / hypot(across, down)
    }
}
