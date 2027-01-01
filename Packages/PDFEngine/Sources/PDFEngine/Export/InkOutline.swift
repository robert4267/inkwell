import CoreContracts
import CoreGraphics
import Foundation

/// The outline of a stroke, made of the same tapered capsules the screen shows.
///
/// All parts run the same way round, so filled together with the winding rule they become one shape:
/// nothing is left out and nothing is painted twice where a stroke crosses itself.
struct InkOutline {
    /// Page points an outline may be off. A 1200 dpi printer has dots of 0.06.
    private static let tolerance = 0.02

    private typealias Vector = SIMD2<Double>

    /// The pen's tip at one place: an ellipse.
    private struct Tip {
        var center: Vector
        var long: Double
        var short: Double
        var angle: Double
        var distance: Double

        init(_ node: InkNode) {
            center = Vector(Double(node.x), Double(node.y))
            long = max(Double(node.halfWidth), 0.01)
            short = max(Double(node.halfThickness), 0.01)
            angle = Double(node.angle)
            distance = Double(node.distance)
        }

        var isUsable: Bool {
            center.x.isFinite && center.y.isFinite && long.isFinite && short.isFinite && angle.isFinite
                && distance.isFinite
        }

        /// Between this tip and the next one. A tip looks the same after half a turn.
        func mixed(with next: Tip, at distance: Double) -> Tip {
            let span = next.distance - self.distance
            let t = span > 1e-9 ? min(max((distance - self.distance) / span, 0), 1) : 0
            var result = self
            result.center += (next.center - center) * t
            result.long += (next.long - long) * t
            result.short += (next.short - short) * t
            result.angle += (next.angle - angle).remainder(dividingBy: .pi) * t
            result.distance = distance
            return result
        }

        /// From the centre to the point of the edge that lies furthest in a direction.
        func reach(_ direction: Vector) -> Vector {
            let c = cos(angle), s = sin(angle)
            let x = c * direction.x + s * direction.y, y = c * direction.y - s * direction.x
            let length = max((long * long * x * x + short * short * y * y).squareRoot(), 1e-12)
            let a = long * long * x / length, b = short * short * y / length
            return Vector(c * a - s * b, s * a + c * b)
        }

        var outline: [Vector] {
            let count = max(8, Int((Double.pi * (max(long, short) / (2 * InkOutline.tolerance)).squareRoot()).rounded(.up)))
            let c = cos(angle), s = sin(angle)
            return (0..<count).map { i in
                let turn = Double(i) / Double(count) * 2 * .pi
                let a = long * cos(turn), b = short * sin(turn)
                return center + Vector(c * a - s * b, s * a + c * b)
            }
        }
    }

    let path: CGPath

    init(_ nodes: [InkNode], style: InkStyle) {
        let path = CGMutablePath()
        let tips = nodes.map { Tip($0) }.filter(\.isUsable)
        for piece in Self.pieces(of: tips, style: style) { Self.add(piece, to: path) }
        self.path = path
    }

    // MARK: Dashes

    /// The stretches that are drawn. Period and length are those of the screen.
    private static func pieces(of tips: [Tip], style: InkStyle) -> [[Tip]] {
        let width = Double(max(style.width, 0.1))
        let period, length: Double
        switch style.pattern {
        case .solid: return [tips]
        case .dashed: (period, length) = (width * 4, width * 2)
        case .dotted: (period, length) = (width * 2, 0)
        }
        guard let first = tips.first, let last = tips.last, tips.count > 1 else { return [tips] }
        var pieces: [[Tip]] = []
        var i = 0
        func tip(at distance: Double) -> Tip {
            while i < tips.count - 2, tips[i + 1].distance <= distance { i += 1 }
            return tips[i].mixed(with: tips[i + 1], at: distance)
        }
        var start = max(0, (first.distance / period).rounded(.up)) * period
        while start <= last.distance {
            let end = min(start + length, last.distance)
            var piece = [tip(at: start)]
            var next = i + 1
            while next < tips.count, tips[next].distance < end {
                piece.append(tips[next])
                next += 1
            }
            if end > start { piece.append(tip(at: end)) }
            pieces.append(piece)
            start += period
        }
        return pieces
    }

    // MARK: Outline

    private static func add(_ all: [Tip], to path: CGMutablePath) {
        let tips = withoutRepeats(all)
        guard let first = tips.first else { return }
        guard tips.count > 1 else { return add(first.outline, to: path) }

        // Across each segment, to its left.
        let sides = zip(tips, tips.dropFirst()).map { a, b in
            let along = unit(b.center - a.center)
            return Vector(-along.y, along.x)
        }
        // Where the line bends gently, both segments share their corners. Elsewhere the tip itself is the join.
        let shared: [Vector?] = tips.indices.map { i in
            guard i > 0, i < sides.count else { return nil }
            let cosine = dot(sides[i - 1], sides[i])
            let gap = max(tips[i].long, tips[i].short) * (1 - max(0, (1 + cosine) / 2).squareRoot())
            return cosine > 0.5 && gap < tolerance ? unit(sides[i - 1] + sides[i]) : nil
        }
        for i in tips.indices where shared[i] == nil { add(tips[i].outline, to: path) }

        var left: [Vector] = [], right: [Vector] = []
        func finish() {
            if right.count > 1 { add(right + left.reversed(), to: path) }
            left = []
            right = []
        }
        for i in sides.indices {
            let a = tips[i], b = tips[i + 1]
            let atA = a.reach(shared[i] ?? sides[i]), atB = b.reach(shared[i + 1] ?? sides[i])
            let corners = (a.center - atA, b.center - atB, b.center + atB, a.center + atA)
            let change = max(abs(a.long - b.long), abs(a.short - b.short))
            let span = length(b.center - a.center)
            // A piece that is folded over would run the wrong way round and make a hole.
            if change < span / 2, cross(corners.1 - corners.0, corners.2 - corners.0) >= 0,
               cross(corners.2 - corners.0, corners.3 - corners.0) >= 0 {
                if right.isEmpty {
                    right.append(corners.0)
                    left.append(corners.3)
                }
                right.append(corners.1)
                left.append(corners.2)
                if shared[i + 1] == nil { finish() }
            } else {
                finish()
                add(hull(a.outline + b.outline), to: path)
            }
        }
        finish()
    }

    /// While the pencil rests, only the thickest tip counts.
    private static func withoutRepeats(_ tips: [Tip]) -> [Tip] {
        var result: [Tip] = []
        for tip in tips {
            if let last = result.last, length(tip.center - last.center) < 0.001 {
                if tip.long > last.long { result[result.count - 1] = tip }
            } else {
                result.append(tip)
            }
        }
        return result
    }

    /// The smallest shape without dents around all points, the same way round as the tips.
    private static func hull(_ points: [Vector]) -> [Vector] {
        let sorted = points.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        func chain(_ points: [Vector]) -> [Vector] {
            var result: [Vector] = []
            for point in points {
                while result.count > 1,
                      cross(result[result.count - 1] - result[result.count - 2], point - result[result.count - 2]) <= 0 {
                    result.removeLast()
                }
                result.append(point)
            }
            result.removeLast()
            return result
        }
        guard sorted.count > 2 else { return sorted }
        return chain(sorted) + chain(sorted.reversed())
    }

    private static func add(_ points: [Vector], to path: CGMutablePath) {
        guard points.count > 2 else { return }
        path.addLines(between: points.map { CGPoint(x: $0.x, y: $0.y) })
        path.closeSubpath()
    }

    private static func dot(_ a: Vector, _ b: Vector) -> Double { a.x * b.x + a.y * b.y }
    private static func cross(_ a: Vector, _ b: Vector) -> Double { a.x * b.y - a.y * b.x }
    private static func length(_ a: Vector) -> Double { dot(a, a).squareRoot() }
    private static func unit(_ a: Vector) -> Vector { a / max(length(a), 1e-12) }
}
