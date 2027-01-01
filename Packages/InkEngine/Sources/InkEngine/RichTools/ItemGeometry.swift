import CoreContracts
import CoreGraphics
import Foundation

/// Where items really are on the page once their rotation and outline count.
enum ItemGeometry {
    /// A connector's ends in page space. Nil for everything else.
    static func ends(of item: PageItem) -> (start: CGPoint, end: CGPoint)? {
        guard case .shape(let shape) = item.content, shape.isConnector else { return nil }
        return (place(shape.start, in: item), place(shape.end, in: item))
    }

    static func isConnector(_ item: PageItem) -> Bool { ends(of: item) != nil }

    /// A connector is stored unrotated, in a frame that just holds its ends.
    static func connector(_ item: PageItem, _ shape: ShapeItem, from start: CGPoint, to end: CGPoint,
                          startItem: ItemID?, endItem: ItemID?) -> PageItem {
        let frame = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                           width: abs(end.x - start.x), height: abs(end.y - start.y))
        let left: CGFloat = start.x <= end.x ? 0 : 1, top: CGFloat = start.y <= end.y ? 0 : 1
        let changed = ShapeItem(kind: shape.kind, color: shape.color, width: shape.width,
                                pattern: shape.pattern, fill: shape.fill, text: shape.text,
                                start: CGPoint(x: left, y: top), end: CGPoint(x: 1 - left, y: 1 - top),
                                startItem: startItem, endItem: endItem)
        return item.with(frame: frame, rotation: 0, content: .shape(changed))
    }

    /// Turns a place given as 0...1 across the unrotated frame into page space.
    static func place(_ unit: CGPoint, in item: PageItem) -> CGPoint {
        CGPoint(x: item.frame.minX + unit.x * item.frame.width,
                y: item.frame.minY + unit.y * item.frame.height).applying(item.rotationTransform)
    }

    /// The opposite of `place`.
    static func unit(_ point: CGPoint, in item: PageItem) -> CGPoint {
        let p = point.applying(item.rotationTransform.inverted()), frame = item.frame
        return CGPoint(x: frame.width > 0 ? (p.x - frame.minX) / frame.width : 0.5,
                       y: frame.height > 0 ? (p.y - frame.minY) / frame.height : 0.5)
    }

    /// Visible outline in page space. Two points for a connector.
    static func outline(of item: PageItem) -> [CGPoint] {
        if let ends = Self.ends(of: item) { return [ends.start, ends.end] }
        let transform = item.rotationTransform
        return localOutline(of: item).map { $0.applying(transform) }
    }

    /// The drawn line of a shape in page space. A closed one ends where it starts.
    static func centreline(of item: PageItem) -> [CGPoint] {
        guard let ends = Self.ends(of: item) else {
            let corners = outline(of: item)
            return corners + corners.prefix(1)
        }
        guard case .shape(let shape) = item.content, shape.kind == .curvedArrow else { return [ends.start, ends.end] }
        // The same bow as `ShapeGeometry` draws.
        let dx = ends.end.x - ends.start.x, dy = ends.end.y - ends.start.y, bow: CGFloat = 0.35
        let control = CGPoint(x: (ends.start.x + ends.end.x) / 2 + dy * bow, y: (ends.start.y + ends.end.y) / 2 - dx * bow)
        return (0...24).map { (i: Int) -> CGPoint in
            let t = CGFloat(i) / 24, s = 1 - t
            let first: CGFloat = s * s, middle: CGFloat = 2 * s * t, last: CGFloat = t * t
            let x: CGFloat = first * ends.start.x + middle * control.x + last * ends.end.x
            let y: CGFloat = first * ends.start.y + middle * control.y + last * ends.end.y
            return CGPoint(x: x, y: y)
        }
    }

    /// Outline before rotation. Not for connectors.
    static func localOutline(of item: PageItem) -> [CGPoint] {
        var corners = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
        switch item.content {
        case .text:
            break
        case .stickyNote(let note):
            // Folded, only a small sheet in the corner is left.
            if note.isCollapsed {
                let x = min(1, 26 / max(item.frame.width, 1)), y = min(1, 26 / max(item.frame.height, 1))
                corners = [.zero, CGPoint(x: x, y: 0), CGPoint(x: x, y: y), CGPoint(x: 0, y: y)]
            }
        case .image(let image):
            if image.crop.count > 2 { corners = image.crop }
        case .shape(let shape):
            switch shape.kind {
            case .rectangle, .line, .arrow, .curvedArrow:
                break
            case .triangle:
                corners = [CGPoint(x: 0.5, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
            case .diamond:
                corners = [CGPoint(x: 0.5, y: 0), CGPoint(x: 1, y: 0.5),
                           CGPoint(x: 0.5, y: 1), CGPoint(x: 0, y: 0.5)]
            case .ellipse:
                corners = (0..<48).map { i in
                    let angle = CGFloat(i) / 48 * 2 * CGFloat.pi
                    return CGPoint(x: 0.5 + 0.5 * cos(angle), y: 0.5 + 0.5 * sin(angle))
                }
            }
        }
        let frame = item.frame
        return corners.map { CGPoint(x: frame.minX + $0.x * frame.width, y: frame.minY + $0.y * frame.height) }
    }

    /// Box around the visible outline, line width included.
    static func drawnBounds(of item: PageItem) -> CGRect {
        let points = outline(of: item)
        guard let first = points.first else { return item.bounds }
        var box = CGRect(origin: first, size: .zero)
        for p in points { box = box.union(CGRect(origin: p, size: .zero)) }
        guard case .shape(let shape) = item.content else { return box }
        return box.insetBy(dx: -shape.width / 2, dy: -shape.width / 2)
    }

    /// Share of the item's area, or of a connector's length, that lies inside.
    static func insideFraction(of item: PageItem, in region: WindingRegion) -> Double {
        var tested = 0, hits = 0
        if let ends = Self.ends(of: item) {
            let steps = 32
            for i in 0..<steps {
                let t = (CGFloat(i) + 0.5) / CGFloat(steps)
                let p = CGPoint(x: ends.start.x + (ends.end.x - ends.start.x) * t,
                                y: ends.start.y + (ends.end.y - ends.start.y) * t)
                if region.contains(p) { hits += 1 }
            }
            return Double(hits) / Double(steps)
        }
        guard let shape = WindingRegion(outline(of: item)) else { return 0 }
        let steps = 16
        for row in 0..<steps {
            for column in 0..<steps {
                let unit = CGPoint(x: (CGFloat(column) + 0.5) / CGFloat(steps),
                                   y: (CGFloat(row) + 0.5) / CGFloat(steps))
                let p = place(unit, in: item)
                guard shape.contains(p) else { continue }
                tested += 1
                if region.contains(p) { hits += 1 }
            }
        }
        return tested > 0 ? Double(hits) / Double(tested) : 0
    }
}
