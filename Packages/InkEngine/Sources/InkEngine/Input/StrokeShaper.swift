import CoreContracts
import Foundation
import simd

/// Threads a centripetal Catmull-Rom curve through the brush's smoothed sections and
/// samples it just densely enough for straight capsules to look curved.
public struct StrokeShaper: StrokeShaping, Sendable {
    /// Largest gap between curve and capsule, page points. 0.06 view points at 400%.
    private static let tolerance: Float = 0.015
    /// Shorter steps are treated as standing still.
    private static let minimumStep: Float = 0.001
    private static let maximumSubdivisions = 128

    public init() {}

    public func nodes(for points: [StrokePoint], style: InkStyle) -> [InkNode] {
        let brush = BrushModel(style)
        let sections = brush.sections(for: points)
        guard let first = sections.first else { return [] }
        guard sections.count > 1 else {
            // A tap ends before pressure builds up, so a dot is never thinner than the pen.
            return [brush.node(at: first.position, halfWidth: max(first.halfWidth, brush.nominal),
                               angle: first.angle, opacity: first.opacity, distance: 0, source: 0)]
        }

        var nodes: [InkNode] = []
        nodes.reserveCapacity(sections.count * 2)
        let start = brush.startTaper
        let end = brush.endTaper
        nodes.append(brush.node(at: first.position, halfWidth: first.halfWidth * start.tip,
                                angle: first.angle, opacity: first.opacity, distance: 0, source: 0))

        var before: SIMD2<Float>?
        var position = first.position
        var distance: Float = 0
        for i in 0..<(sections.count - 1) {
            let a = sections[i]
            let b = sections[i + 1]
            let length = simd_distance(a.position, b.position)
            guard length > Self.minimumStep else { continue }
            let after: SIMD2<Float>? = i + 2 < sections.count ? sections[i + 2].position : nil
            let curve = Curve(from: a.position, to: b.position, before: before, after: after,
                              minimumStep: Self.minimumStep)
            before = a.position

            let widthChange = abs(b.halfWidth - a.halfWidth)
            var wanted = (0.75 * curve.bend / Self.tolerance).squareRoot()
            wanted = max(wanted, widthChange / 0.15)
            wanted = max(wanted, abs(b.angle - a.angle) / 0.1)
            if distance < start.length { wanted = max(wanted, 6 * length / start.length) }
            if end.length > 0, i + 3 >= sections.count {
                wanted = max(wanted, 6 * length / end.length)
            }
            let limit = Self.maximumSubdivisions
            let count = wanted < Float(limit) ? max(Int(wanted.rounded(.up)), 1) : limit

            for step in 1...count {
                let t = Float(step) / Float(count)
                let next = step == count ? b.position : curve.point(t)
                distance += simd_distance(position, next)
                position = next
                var halfWidth = a.halfWidth + (b.halfWidth - a.halfWidth) * t
                if distance < start.length { halfWidth *= start.factor(distance / start.length) }
                nodes.append(brush.node(at: next, halfWidth: halfWidth,
                                        angle: a.angle + (b.angle - a.angle) * t,
                                        opacity: a.opacity + (b.opacity - a.opacity) * t,
                                        distance: distance, source: Float(i) + t))
            }
        }
        if end.length > 0 { taperEnd(of: &nodes, brush: brush, pointCount: sections.count) }
        return nodes
    }

    /// Only the last three points may still change, so the taper has to fit inside them.
    private func taperEnd(of nodes: inout [InkNode], brush: BrushModel, pointCount: Int) {
        let unsettled = Float(pointCount - 3)
        var tail = nodes.count
        while tail > 0, nodes[tail - 1].source >= unsettled { tail -= 1 }
        guard tail < nodes.count else { return }
        let total = nodes[nodes.count - 1].distance
        let reach = min(brush.endTaper.length, total - nodes[tail].distance)
        guard reach > 0 else { return }
        for i in tail..<nodes.count {
            let node = nodes[i]
            let remaining = total - node.distance
            guard remaining < reach else { continue }
            nodes[i] = brush.node(at: SIMD2<Float>(node.x, node.y),
                                  halfWidth: node.halfWidth * brush.endTaper.factor(remaining / reach),
                                  angle: node.angle, opacity: node.opacity,
                                  distance: node.distance, source: node.source)
        }
    }
}

/// One Catmull-Rom span (alpha 0.5) as a cubic Bézier.
private struct Curve {
    let p0: SIMD2<Float>
    let p1: SIMD2<Float>
    let p2: SIMD2<Float>
    let p3: SIMD2<Float>

    init(from a: SIMD2<Float>, to b: SIMD2<Float>, before: SIMD2<Float>?, after: SIMD2<Float>?,
         minimumStep: Float) {
        let chord = b - a
        let span = simd_length(chord).squareRoot()
        var leaving: SIMD2<Float>?
        var arriving: SIMD2<Float>?
        if let before {
            let gap = simd_distance(before, a)
            if gap > minimumStep {
                let knot = gap.squareRoot()
                let near: SIMD2<Float> = (a - before) / knot
                let far: SIMD2<Float> = (b - before) / (knot + span)
                leaving = chord + (near - far) * span
            }
        }
        if let after {
            let gap = simd_distance(b, after)
            if gap > minimumStep {
                let knot = gap.squareRoot()
                let near: SIMD2<Float> = (after - b) / knot
                let far: SIMD2<Float> = (after - a) / (span + knot)
                arriving = chord + (near - far) * span
            }
        }
        // With no neighbour on one side, let the curvature fade to zero there.
        let m0 = leaving ?? Self.fading(chord, arriving ?? chord)
        let m1 = arriving ?? Self.fading(chord, leaving ?? chord)
        p0 = a
        p1 = a + m0 / 3
        p2 = b - m1 / 3
        p3 = b
    }

    private static func fading(_ chord: SIMD2<Float>, _ other: SIMD2<Float>) -> SIMD2<Float> {
        chord + (chord - other) * 0.5
    }

    /// Largest second difference of the control points, which bounds the chord error.
    var bend: Float {
        let first: SIMD2<Float> = (p0 - p1) + (p2 - p1)
        let second: SIMD2<Float> = (p1 - p2) + (p3 - p2)
        return max(simd_length(first), simd_length(second))
    }

    func point(_ t: Float) -> SIMD2<Float> {
        let ab: SIMD2<Float> = p0 + (p1 - p0) * t
        let bc: SIMD2<Float> = p1 + (p2 - p1) * t
        let cd: SIMD2<Float> = p2 + (p3 - p2) * t
        let abc: SIMD2<Float> = ab + (bc - ab) * t
        let bcd: SIMD2<Float> = bc + (cd - bc) * t
        return abc + (bcd - abc) * t
    }
}
