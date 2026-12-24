import CoreContracts
import CoreGraphics
import Foundation

extension PlaneMath {
    static func vector(_ p: CGPoint) -> SIMD2<Double> { SIMD2(Double(p.x), Double(p.y)) }
    static func vector(_ p: StrokePoint) -> SIMD2<Double> { SIMD2(Double(p.x), Double(p.y)) }
    static func cgPoint(_ v: SIMD2<Double>) -> CGPoint { CGPoint(x: v.x, y: v.y) }
    static func direction(_ angle: Double) -> SIMD2<Double> { SIMD2(cos(angle), sin(angle)) }
    static func perpendicular(_ v: SIMD2<Double>) -> SIMD2<Double> { SIMD2(-v.y, v.x) }
    static func angle(_ v: SIMD2<Double>) -> Double { atan2(v.y, v.x) }

    static func distance(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double { length(b - a) }

    static func distance(from p: SIMD2<Double>, toSegment a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        distance(p, point(a, b, closestFraction(to: p, from: a, to: b)))
    }

    /// The x axis when `v` has no length.
    static func unit(_ v: SIMD2<Double>) -> SIMD2<Double> {
        let size = length(v)
        return size > 0 ? v / size : SIMD2(1, 0)
    }

    /// Signed angle that turns `a` towards `b`, -pi...pi.
    static func turn(from a: SIMD2<Double>, to b: SIMD2<Double>) -> Double {
        atan2(cross(a, b), dot(a, b))
    }

    /// `points` must not be empty.
    static func mean(_ points: [SIMD2<Double>]) -> SIMD2<Double> {
        var sum = SIMD2<Double>(0, 0)
        for p in points { sum += p }
        return sum / Double(points.count)
    }

    static func pathLength(_ path: [SIMD2<Double>]) -> Double {
        var total = 0.0
        for (a, b) in zip(path, path.dropFirst()) { total += distance(a, b) }
        return total
    }

    static func diagonal(_ points: [SIMD2<Double>]) -> Double {
        guard let first = points.first else { return 0 }
        var low = first, high = first
        for p in points {
            low = SIMD2(min(low.x, p.x), min(low.y, p.y))
            high = SIMD2(max(high.x, p.x), max(high.y, p.y))
        }
        return distance(low, high)
    }

    /// `count` points evenly spaced along the path. `path` must not be empty, `count` at least 2.
    static func resample(_ path: [SIMD2<Double>], count: Int) -> [SIMD2<Double>] {
        let step = pathLength(path) / Double(count - 1)
        var result = [path[0]]
        result.reserveCapacity(count)
        var travelled = 0.0, next = step
        for (a, b) in zip(path, path.dropFirst()) {
            let size = distance(a, b)
            guard size > 0 else { continue }
            while next <= travelled + size, result.count < count - 1 {
                result.append(point(a, b, (next - travelled) / size))
                next += step
            }
            travelled += size
        }
        while result.count < count { result.append(path[path.count - 1]) }
        return result
    }

    /// Drops the jitter of a pencil resting at either end of a stroke.
    static func withoutRests(_ path: [SIMD2<Double>]) -> [SIMD2<Double>] {
        let restRadius = 1.2
        guard path.count > 2 else { return path }
        var end = path.count - 1, start = 0
        while end > 0, distance(path[end - 1], path[path.count - 1]) < restRadius { end -= 1 }
        while start < end, distance(path[start + 1], path[0]) < restRadius { start += 1 }
        guard start + 1 < end else { return path }
        return [path[0]] + path[(start + 1)..<end] + [path[path.count - 1]]
    }

    /// The path as a loop whose last point repeats its first, without the ends that overshoot
    /// where it closes. Nil when it stays open. `path` must be evenly spaced.
    static func closedLoop(_ path: [SIMD2<Double>]) -> [SIMD2<Double>]? {
        /// Part of the path that may be cut off at either end.
        let tail = 0.1
        /// Largest gap that still closes, relative to the diagonal.
        let largestGap = 0.2
        let count = path.count
        let reach = Int(Double(count) * tail)
        guard reach > 0 else { return nil }
        // Cutting costs a little, so the ends stay when they already meet.
        let cost = 0.15 * pathLength(path) / Double(count - 1)
        var best = Double.infinity, first = 0, last = count - 1
        for i in 0..<reach {
            for j in (count - reach)..<count {
                let gap = distance(path[i], path[j]) + cost * Double(i + count - 1 - j)
                if gap < best { (best, first, last) = (gap, i, j) }
            }
        }
        guard distance(path[first], path[last]) <= largestGap * diagonal(path) else { return nil }
        return resample(Array(path[first...last]) + [path[first]], count: count + 1)
    }

    /// Total signed turning of a loop from `closedLoop`. One simple turn is 2 pi.
    static func turning(ofLoop loop: [SIMD2<Double>]) -> Double {
        let count = loop.count - 1, step = 4
        var total = 0.0
        for i in stride(from: 0, to: count, by: step) {
            let a = loop[i], b = loop[(i + step) % count], c = loop[(i + 2 * step) % count]
            total += turn(from: b - a, to: c - b)
        }
        return total
    }
}

/// The inside of a closed path by the non-zero winding rule. The path closes itself.
struct WindingRegion {
    private struct Edge {
        let x0: Double
        let y0: Double
        let x1: Double
        let y1: Double
    }

    let bounds: CGRect
    /// Edges sorted into horizontal bands, so a lookup only sees the edges beside the point.
    private let bands: [[Edge]]
    private let top: Double
    private let bandsPerPoint: Double

    /// Nil when the path encloses nothing.
    init?(_ path: [CGPoint]) {
        let points = path.filter { $0.x.isFinite && $0.y.isFinite }
        guard points.count > 2, let first = points.first else { return nil }
        var box = CGRect(origin: first, size: .zero)
        for p in points { box = box.union(CGRect(origin: p, size: .zero)) }
        guard box.width > 0, box.height > 0 else { return nil }

        let count = min(max(points.count / 2, 1), 256)
        let top = Double(box.minY), perPoint = Double(count) / Double(box.height)
        func band(_ y: Double) -> Int { min(max(Int((y - top) * perPoint), 0), count - 1) }
        var bands = [[Edge]](repeating: [], count: count)
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % points.count]
            guard a.y != b.y else { continue }
            let edge = Edge(x0: Double(a.x), y0: Double(a.y), x1: Double(b.x), y1: Double(b.y))
            for k in band(min(edge.y0, edge.y1))...band(max(edge.y0, edge.y1)) { bands[k].append(edge) }
        }
        self.bounds = box
        self.bands = bands
        self.top = top
        self.bandsPerPoint = perPoint
    }

    func contains(_ p: CGPoint) -> Bool { contains(x: Double(p.x), y: Double(p.y)) }

    func contains(x: Double, y: Double) -> Bool {
        guard x >= Double(bounds.minX), x <= Double(bounds.maxX),
              y >= Double(bounds.minY), y <= Double(bounds.maxY) else { return false }
        let band = min(max(Int((y - top) * bandsPerPoint), 0), bands.count - 1)
        var winding = 0
        for e in bands[band] {
            let side = (e.x1 - e.x0) * (y - e.y0) - (x - e.x0) * (e.y1 - e.y0)
            if e.y0 <= y {
                if e.y1 > y, side > 0 { winding += 1 }
            } else if e.y1 <= y, side < 0 {
                winding -= 1
            }
        }
        return winding != 0
    }

    /// How much of the line's length lies inside, 0...1. A dot is either in or out.
    func insideFraction(of points: [StrokePoint]) -> Double {
        PathSampler.fraction(of: points) { x, y in contains(x: x, y: y) }
    }
}

enum PathSampler {
    /// Share of evenly spaced places along the line that pass `test`.
    static func fraction(of points: [StrokePoint], where test: (Double, Double) -> Bool) -> Double {
        guard let first = points.first else { return 0 }
        var total = 0.0
        for i in points.indices.dropLast() { total += gap(points[i], points[i + 1]) }
        guard total > 0.01, total.isFinite else {
            return test(Double(first.x), Double(first.y)) ? 1 : 0
        }
        let count = Int(min(max(total / 1.5, 1), 48))
        let step = total / Double(count)
        var hits = 0, tested = 0
        var travelled = 0.0, next = step / 2
        for i in points.indices.dropLast() {
            let a = points[i], b = points[i + 1]
            let size = gap(a, b)
            while tested < count, next <= travelled + size {
                let t = (next - travelled) / size
                let x = Double(a.x) + Double(b.x - a.x) * t
                let y = Double(a.y) + Double(b.y - a.y) * t
                if test(x, y) { hits += 1 }
                tested += 1
                next += step
            }
            travelled += size
        }
        return Double(hits) / Double(count)
    }

    private static func gap(_ a: StrokePoint, _ b: StrokePoint) -> Double {
        let dx = Double(b.x - a.x), dy = Double(b.y - a.y)
        return (dx * dx + dy * dy).squareRoot()
    }
}
