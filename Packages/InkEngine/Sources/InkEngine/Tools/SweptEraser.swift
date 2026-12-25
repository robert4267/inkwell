import CoreContracts
import CoreGraphics
import Foundation

/// The area one eraser movement covers: a capsule for each step of its path.
struct SweptEraser {
    let radius: Double
    /// Covers the whole swept area.
    let bounds: CGRect
    private let capsules: [EraserCapsule]

    /// Nil when there is nothing to erase with.
    init?(path: [CGPoint], radius: CGFloat) {
        let points = path.filter { $0.x.isFinite && $0.y.isFinite }
        guard let first = points.first, radius > 0, radius.isFinite else { return nil }
        var capsules: [EraserCapsule] = []
        var box = CGRect(origin: first, size: .zero)
        var previous = first
        for point in points.dropFirst() where point != previous {
            capsules.append(EraserCapsule(from: previous, to: point, radius: Double(radius)))
            box = box.union(CGRect(origin: point, size: .zero))
            previous = point
        }
        if capsules.isEmpty {
            capsules = [EraserCapsule(from: first, to: first, radius: Double(radius))]
        }
        self.radius = Double(radius)
        self.bounds = box.insetBy(dx: -radius, dy: -radius)
        self.capsules = capsules
    }

    /// Whether the eraser overlaps any visible ink.
    func touches(_ nodes: [InkNode]) -> Bool {
        guard let first = nodes.first else { return false }
        if nodes.count == 1 { return touches(first, first) }
        return zip(nodes, nodes.dropFirst()).contains { touches($0, $1) }
    }

    /// Whether the eraser overlaps a line of this width.
    func touches(_ line: [CGPoint], width: CGFloat) -> Bool {
        let points = line.map { PlaneMath.vector($0) }, margin = Double(width) / 2
        return zip(points, points.dropFirst()).contains { a, b in
            near(a, b, margin: margin) && capsules.contains {
                $0.isNear(a, b, margin: margin) && $0.distance(to: a, b) <= radius + margin
            }
        }
    }

    /// Stretches of the centreline inside the eraser, sorted and merged. Positions count
    /// nodes: 2.5 is halfway between nodes 2 and 3.
    func coveredRanges(of nodes: [InkNode]) -> [ClosedRange<Double>] {
        var found: [ClosedRange<Double>] = []
        for i in 0..<max(0, nodes.count - 1) {
            let a = PlaneMath.position(nodes[i]), b = PlaneMath.position(nodes[i + 1])
            guard near(a, b, margin: 0) else { continue }
            let base = Double(i)
            for capsule in capsules where capsule.isNear(a, b, margin: 0) {
                if let part = capsule.coveredRange(from: a, to: b) {
                    found.append((base + part.lowerBound)...(base + part.upperBound))
                }
            }
        }
        found.sort { $0.lowerBound < $1.lowerBound }
        var merged: [ClosedRange<Double>] = []
        for range in found {
            if let last = merged.last, range.lowerBound <= last.upperBound + 1e-6 {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    private func touches(_ first: InkNode, _ second: InkNode) -> Bool {
        let a = PlaneMath.position(first), b = PlaneMath.position(second)
        let margin = Double(max(max(first.halfWidth, first.halfThickness),
                                max(second.halfWidth, second.halfThickness)))
        guard near(a, b, margin: margin) else { return false }
        return capsules.contains {
            $0.isNear(a, b, margin: margin) && $0.touches(first, second)
        }
    }

    private func near(_ a: SIMD2<Double>, _ b: SIMD2<Double>, margin: Double) -> Bool {
        let box = bounds.insetBy(dx: -CGFloat(margin), dy: -CGFloat(margin))
        let left = Double(box.minX), right = Double(box.maxX)
        let top = Double(box.minY), bottom = Double(box.maxY)
        guard min(a.x, b.x) <= right, max(a.x, b.x) >= left else { return false }
        return min(a.y, b.y) <= bottom && max(a.y, b.y) >= top
    }
}

private struct EraserCapsule {
    let start: SIMD2<Double>
    let end: SIMD2<Double>
    let radius: Double

    init(from start: CGPoint, to end: CGPoint, radius: Double) {
        self.start = SIMD2(Double(start.x), Double(start.y))
        self.end = SIMD2(Double(end.x), Double(end.y))
        self.radius = radius
    }

    func isNear(_ a: SIMD2<Double>, _ b: SIMD2<Double>, margin: Double) -> Bool {
        let reach = radius + margin
        let left = min(start.x, end.x) - reach, right = max(start.x, end.x) + reach
        let top = min(start.y, end.y) - reach, bottom = max(start.y, end.y) + reach
        guard min(a.x, b.x) <= right, max(a.x, b.x) >= left else { return false }
        return min(a.y, b.y) <= bottom && max(a.y, b.y) >= top
    }

    /// From the middle of the eraser's path to segment a-b.
    func distance(to a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        if PlaneMath.segmentsCross(a, b, start, end) { return 0 }
        // Segments that do not cross are closest at one of their four ends.
        return min(min(PlaneMath.distance(from: a, toSegment: start, end), PlaneMath.distance(from: b, toSegment: start, end)),
                   min(PlaneMath.distance(from: start, toSegment: a, b), PlaneMath.distance(from: end, toSegment: a, b)))
    }

    /// The part of segment a-b inside the capsule, as fractions of the segment.
    /// A capsule is convex, so its overlap with a line is one range: the hull of the
    /// overlaps with its two end discs and the rectangle between them.
    func coveredRange(from a: SIMD2<Double>, to b: SIMD2<Double>) -> ClosedRange<Double>? {
        let direction = b - a
        let squared = PlaneMath.dot(direction, direction)
        guard squared > 1e-18 else {
            let t = PlaneMath.closestFraction(to: a, from: start, to: end)
            return PlaneMath.length(PlaneMath.point(start, end, t) - a) <= radius ? 0...1 : nil
        }

        var low = Double.infinity, high = -Double.infinity
        for center in [start, end] {
            let offset = a - center
            let half = PlaneMath.dot(offset, direction)
            let excess = PlaneMath.dot(offset, offset) - radius * radius
            let discriminant = half * half - squared * excess
            guard discriminant >= 0 else { continue }
            let root = discriminant.squareRoot()
            low = min(low, (-half - root) / squared)
            high = max(high, (-half + root) / squared)
        }

        let axis = end - start
        let axisLength = PlaneMath.length(axis)
        if axisLength > 1e-9 {
            let unit = axis / axisLength
            let offset = a - start
            let along = Self.slab(value: PlaneMath.dot(offset, unit),
                                  slope: PlaneMath.dot(direction, unit),
                                  from: 0, to: axisLength)
            let across = Self.slab(value: PlaneMath.cross(unit, offset),
                                   slope: PlaneMath.cross(unit, direction),
                                   from: -radius, to: radius)
            let enter = max(along.enter, across.enter), leave = min(along.leave, across.leave)
            if enter <= leave {
                low = min(low, enter)
                high = max(high, leave)
            }
        }

        low = max(low, 0)
        high = min(high, 1)
        return low <= high ? low...high : nil
    }

    func touches(_ first: InkNode, _ second: InkNode) -> Bool {
        let a = PlaneMath.position(first), b = PlaneMath.position(second)
        if PlaneMath.segmentsCross(a, b, start, end) { return true }

        func overlaps(at t: Double, _ eraser: SIMD2<Double>) -> Bool {
            let gap = eraser - PlaneMath.point(a, b, t)
            return PlaneMath.length(gap) <= radius + Self.inkReach(first, second, at: t, toward: gap)
        }
        // Segments that do not cross are closest at one of their four ends.
        for (t, point) in [(0.0, a), (1.0, b)] {
            let s = PlaneMath.closestFraction(to: point, from: start, to: end)
            if overlaps(at: t, PlaneMath.point(start, end, s)) { return true }
        }
        return [start, end].contains {
            overlaps(at: PlaneMath.closestFraction(to: $0, from: a, to: b), $0)
        }
    }

    /// Where a value changing linearly along a line lies between two limits.
    private static func slab(value: Double, slope: Double, from lower: Double,
                             to upper: Double) -> (enter: Double, leave: Double) {
        if abs(slope) < 1e-12 {
            let isInside = value >= lower && value <= upper
            let reach = isInside ? Double.infinity : -Double.infinity
            return (enter: -reach, leave: reach)
        }
        let t0 = (lower - value) / slope, t1 = (upper - value) / slope
        return (enter: min(t0, t1), leave: max(t0, t1))
    }

    /// How far the elliptical tip extends from the centreline in a direction.
    private static func inkReach(_ first: InkNode, _ second: InkNode, at t: Double,
                                 toward direction: SIMD2<Double>) -> Double {
        let long = PlaneMath.mix(Double(first.halfWidth), Double(second.halfWidth), t)
        let short = PlaneMath.mix(Double(first.halfThickness), Double(second.halfThickness), t)
        let distance = PlaneMath.length(direction)
        guard long != short, distance > 0 else { return long }
        let angle = Double(t < 0.5 ? first.angle : second.angle)
        let axis = SIMD2<Double>(cos(angle), sin(angle))
        let unit = direction / distance
        let x = long * PlaneMath.dot(unit, axis), y = short * PlaneMath.cross(axis, unit)
        return (x * x + y * y).squareRoot()
    }
}

enum PlaneMath {
    static func position(_ node: InkNode) -> SIMD2<Double> {
        SIMD2(Double(node.x), Double(node.y))
    }

    static func dot(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double { a.x * b.x + a.y * b.y }
    static func cross(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double { a.x * b.y - a.y * b.x }
    static func length(_ v: SIMD2<Double>) -> Double { dot(v, v).squareRoot() }
    static func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

    static func point(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ t: Double) -> SIMD2<Double> {
        SIMD2(mix(a.x, b.x, t), mix(a.y, b.y, t))
    }

    /// Fraction along a-b of the point nearest to `point`.
    static func closestFraction(to point: SIMD2<Double>, from a: SIMD2<Double>,
                                to b: SIMD2<Double>) -> Double {
        let d = b - a
        let squared = dot(d, d)
        return squared > 0 ? min(1, max(0, dot(point - a, d) / squared)) : 0
    }

    static func segmentsCross(_ a: SIMD2<Double>, _ b: SIMD2<Double>,
                              _ c: SIMD2<Double>, _ d: SIMD2<Double>) -> Bool {
        let u = b - a, v = d - c, w = c - a
        let area = cross(u, v)
        guard area != 0 else { return false }
        let t = cross(w, v) / area, s = cross(w, u) / area
        return t >= 0 && t <= 1 && s >= 0 && s <= 1
    }
}
