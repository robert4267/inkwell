import CoreContracts
import Foundation

enum PathSimplifier {
    /// Ramer-Douglas-Peucker. Indices of the points to keep, ends included.
    static func corners(of path: [SIMD2<Double>], tolerance: Double) -> [Int] {
        guard path.count > 2 else { return Array(path.indices) }
        var kept: Set<Int> = [0, path.count - 1]
        var pending = [(0, path.count - 1)]
        while let (from, to) = pending.popLast() {
            var furthest = tolerance, index: Int?
            for i in (from + 1)..<max(to, from + 1) {
                let gap = PlaneMath.distance(from: path[i], toSegment: path[from], path[to])
                if gap > furthest { (furthest, index) = (gap, i) }
            }
            guard let split = index else { continue }
            kept.insert(split)
            pending.append((from, split))
            pending.append((split, to))
        }
        return kept.sorted()
    }
}

/// Least-squares line, pointing the way the samples run.
struct FittedLine {
    let center: SIMD2<Double>
    let direction: SIMD2<Double>

    init(center: SIMD2<Double>, direction: SIMD2<Double>) {
        self.center = center
        self.direction = direction
    }

    /// `points` must not be empty.
    init(_ points: [SIMD2<Double>]) {
        let center = PlaneMath.mean(points)
        var xx = 0.0, xy = 0.0, yy = 0.0
        for p in points {
            let d = p - center
            xx += d.x * d.x
            xy += d.x * d.y
            yy += d.y * d.y
        }
        let axis = PlaneMath.direction(0.5 * atan2(2 * xy, xx - yy))
        let along = PlaneMath.dot(axis, points[points.count - 1] - points[0])
        self.center = center
        self.direction = along < 0 ? -axis : axis
    }

    func distance(to p: SIMD2<Double>) -> Double { abs(PlaneMath.cross(direction, p - center)) }

    func projection(of p: SIMD2<Double>) -> SIMD2<Double> {
        center + direction * PlaneMath.dot(p - center, direction)
    }

    /// Nil when the lines are within about 10 degrees of parallel.
    func meeting(_ other: FittedLine) -> SIMD2<Double>? {
        let area = PlaneMath.cross(direction, other.direction)
        guard abs(area) >= 0.17 else { return nil }
        return center + direction * (PlaneMath.cross(other.center - center, other.direction) / area)
    }
}

struct FittedCircle {
    let center: SIMD2<Double>
    let radius: Double

    /// Algebraic least squares. Nil for points on a line.
    init?(_ points: [SIMD2<Double>]) {
        guard !points.isEmpty else { return nil }
        let mean = PlaneMath.mean(points)
        var uu = 0.0, uv = 0.0, vv = 0.0, uz = 0.0, vz = 0.0
        for p in points {
            let d = p - mean
            let z = PlaneMath.dot(d, d)
            uu += d.x * d.x
            uv += d.x * d.y
            vv += d.y * d.y
            uz += d.x * z
            vz += d.y * z
        }
        let determinant = uu * vv - uv * uv
        guard determinant > 1e-9 else { return nil }
        let u = (uz * vv - vz * uv) / determinant / 2
        let v = (vz * uu - uz * uv) / determinant / 2
        center = mean + SIMD2<Double>(u, v)
        radius = (u * u + v * v + (uu + vv) / Double(points.count)).squareRoot()
    }
}

/// Direct algebraic ellipse fit (Fitzgibbon, in Halir and Flusser's stable form).
struct FittedEllipse {
    let center: SIMD2<Double>
    let major: Double
    let minor: Double
    /// Direction of the major axis, radians.
    let angle: Double
    /// Root mean square distance of the points from the ellipse, to first order.
    let error: Double

    init?(_ points: [SIMD2<Double>]) {
        guard points.count > 5 else { return nil }
        let mean = PlaneMath.mean(points)
        var spread = 0.0
        for p in points { spread += PlaneMath.distance(p, mean) }
        spread /= Double(points.count)
        guard spread > 0 else { return nil }

        var s1 = Matrix3(), s2 = Matrix3(), s3 = Matrix3()
        for p in points {
            let q = (p - mean) / spread
            let quadratic = [q.x * q.x, q.x * q.y, q.y * q.y], linear = [q.x, q.y, 1]
            for i in 0..<3 {
                for j in 0..<3 {
                    s1[i, j] += quadratic[i] * quadratic[j]
                    s2[i, j] += quadratic[i] * linear[j]
                    s3[i, j] += linear[i] * linear[j]
                }
            }
        }
        guard let inverse = s3.inverse else { return nil }
        var reduction = Matrix3()
        for i in 0..<3 {
            for j in 0..<3 {
                for k in 0..<3 { reduction[i, j] -= inverse[i, k] * s2[j, k] }
            }
        }
        var scatter = s1
        for i in 0..<3 {
            for j in 0..<3 {
                for k in 0..<3 { scatter[i, j] += s2[i, k] * reduction[k, j] }
            }
        }
        var system = Matrix3()
        for j in 0..<3 {
            system[0, j] = scatter[2, j] / 2
            system[1, j] = -scatter[1, j]
            system[2, j] = scatter[0, j] / 2
        }

        let candidates = system.eigenvalues.compactMap { value -> Axes? in
            guard let conic = system.eigenvector(for: value) else { return nil }
            return Self.axes(conic, reduction.times(conic))
        }
        guard let axes = candidates.first else { return nil }
        center = mean + axes.center * spread
        major = axes.major * spread
        minor = axes.minor * spread
        angle = axes.angle
        error = Self.miss(points, center: mean + axes.center * spread, major: axes.major * spread,
                          minor: axes.minor * spread, angle: axes.angle)
    }

    private struct Axes {
        let center: SIMD2<Double>
        let major: Double
        let minor: Double
        let angle: Double
    }

    /// Centre and axes of the conic A x² + B xy + C y² + D x + E y + F = 0. Nil unless it is an ellipse.
    private static func axes(_ quadratic: [Double], _ linear: [Double]) -> Axes? {
        let a = quadratic[0], b = quadratic[1], c = quadratic[2]
        let d = linear[0], e = linear[1], f = linear[2]
        let q = 4 * a * c - b * b
        guard q > 0 else { return nil }
        let x = (b * e - 2 * c * d) / q, y = (b * d - 2 * a * e) / q
        let level = f + (d * x + e * y) / 2
        let angle = 0.5 * atan2(b, a - c)
        let cosine = cos(angle), sine = sin(angle)
        let along: Double = a * cosine * cosine + b * cosine * sine + c * sine * sine
        let across: Double = a * sine * sine - b * cosine * sine + c * cosine * cosine
        let first = -level / along, second = -level / across
        guard first > 0, second > 0, first.isFinite, second.isFinite else { return nil }
        let center = SIMD2<Double>(x, y)
        return first >= second
            ? Axes(center: center, major: first.squareRoot(), minor: second.squareRoot(), angle: angle)
            : Axes(center: center, major: second.squareRoot(), minor: first.squareRoot(),
                   angle: angle + Double.pi / 2)
    }

    private static func miss(_ points: [SIMD2<Double>], center: SIMD2<Double>, major: Double,
                             minor: Double, angle: Double) -> Double {
        let axis = PlaneMath.direction(angle)
        var squares = 0.0
        for p in points {
            let u = PlaneMath.dot(p - center, axis) / major
            let v = PlaneMath.cross(axis, p - center) / minor
            let slope = 2 * PlaneMath.length(SIMD2(u / major, v / minor))
            let gap = slope > 0 ? (u * u + v * v - 1) / slope : minor
            squares += gap * gap
        }
        return (squares / Double(points.count)).squareRoot()
    }
}

private struct Matrix3 {
    private var values = [Double](repeating: 0, count: 9)

    subscript(row: Int, column: Int) -> Double {
        get { values[row * 3 + column] }
        set { values[row * 3 + column] = newValue }
    }

    func times(_ v: [Double]) -> [Double] {
        (0..<3).map { self[$0, 0] * v[0] + self[$0, 1] * v[1] + self[$0, 2] * v[2] }
    }

    /// Determinant of what is left without one row and one column.
    private func minor(_ row: Int, _ column: Int) -> Double {
        let r = [0, 1, 2].filter { $0 != row }, c = [0, 1, 2].filter { $0 != column }
        return self[r[0], c[0]] * self[r[1], c[1]] - self[r[0], c[1]] * self[r[1], c[0]]
    }

    private var determinant: Double {
        self[0, 0] * minor(0, 0) - self[0, 1] * minor(0, 1) + self[0, 2] * minor(0, 2)
    }

    var inverse: Matrix3? {
        let size = determinant
        guard abs(size) > 1e-12 else { return nil }
        var result = Matrix3()
        for i in 0..<3 {
            for j in 0..<3 {
                let sign: Double = (i + j) % 2 == 0 ? 1 : -1
                result[i, j] = sign * minor(j, i) / size
            }
        }
        return result
    }

    /// Real roots of the characteristic polynomial.
    var eigenvalues: [Double] {
        let trace = self[0, 0] + self[1, 1] + self[2, 2]
        let middle = minor(0, 0) + minor(1, 1) + minor(2, 2)
        let p = middle - trace * trace / 3
        let q = -2 * trace * trace * trace / 27 + trace * middle / 3 - determinant
        let discriminant = q * q / 4 + p * p * p / 27
        if discriminant > 0 {
            let root = discriminant.squareRoot()
            return [cbrt(-q / 2 + root) + cbrt(-q / 2 - root) + trace / 3]
        }
        let radius = 2 * max(0, -p / 3).squareRoot()
        guard radius > 0 else { return [trace / 3] }
        let phase = acos(min(1, max(-1, 3 * q / (p * radius))))
        return (0..<3).map { radius * cos((phase - 2 * Double.pi * Double($0)) / 3) + trace / 3 }
    }

    /// The direction the shifted rows are all perpendicular to.
    func eigenvector(for value: Double) -> [Double]? {
        let rows = (0..<3).map { i in (0..<3).map { j in self[i, j] - (i == j ? value : 0) } }
        var best: [Double]?, largest = 0.0
        for (i, j) in [(0, 1), (0, 2), (1, 2)] {
            let a = rows[i], b = rows[j]
            let x = a[1] * b[2] - a[2] * b[1]
            let y = a[2] * b[0] - a[0] * b[2]
            let z = a[0] * b[1] - a[1] * b[0]
            let size = (x * x + y * y + z * z).squareRoot()
            if size > largest {
                largest = size
                best = [x / size, y / size, z / size]
            }
        }
        return best
    }
}

/// Straight sides fitted to a closed loop.
struct PolygonFit {
    typealias Vector = SIMD2<Double>

    // All relative to the diagonal of the shape.
    static let largestError = 0.022
    private static let simplification = 0.03
    /// A side this close to the corner its neighbours make is only that corner, rounded off.
    private static let bevel = 0.04
    private static let shortSide = 0.07
    private static let cornerMiss = 0.12

    /// Gentler turns are not corners.
    private static let smallestTurn = 22 * Double.pi / 180
    /// Average outward bulge of the sides, relative to their length. Curves bulge, polygons do not.
    private static let largestBulge = 0.025

    let sides: [FittedLine]
    let corners: [Vector]
    /// Root mean square distance of the loop from the polygon.
    let error: Double

    init?(_ loop: [Vector], size: Double) {
        let ring = Self.startingAtACorner(loop)
        let count = ring.count - 1
        let kept = Self.corners(of: ring, size: size)
        guard kept.count >= 3, kept.count <= 12 else { return nil }

        var sides: [(line: FittedLine, points: [Vector])] = []
        for (i, from) in kept.enumerated() {
            let to = i + 1 < kept.count ? kept[i + 1] : kept[0] + count
            let margin = Int(Double(to - from) * 0.15)
            let points = ((from + margin)...(to - margin)).map { ring[$0 % count] }
            guard points.count > 1 else { return nil }
            sides.append((FittedLine(points), points))
        }
        while sides.count > 3, let i = Self.flattest(sides, limit: Self.bevel * size) { sides.remove(at: i) }
        guard sides.count <= 8 else { return nil }
        if sides.count > 4, abs(Self.bulge(sides.map { $0.points })) > Self.largestBulge { return nil }

        let lines = sides.map { $0.line }
        guard let corners = Self.corners(of: lines) else { return nil }
        for corner in corners
        where !ring.contains(where: { PlaneMath.distance($0, corner) <= Self.cornerMiss * size }) { return nil }

        var squares = 0.0
        for p in ring.dropLast() {
            var nearest = Double.infinity
            for (i, corner) in corners.enumerated() {
                let next = corners[(i + 1) % corners.count]
                nearest = min(nearest, PlaneMath.distance(from: p, toSegment: corner, next))
            }
            squares += nearest * nearest
        }
        self.sides = lines
        self.corners = corners
        self.error = (squares / Double(count)).squareRoot()
    }

    /// Corner `i` joins side `i - 1` to side `i`. Nil when neighbours are parallel.
    static func corners(of sides: [FittedLine]) -> [Vector]? {
        var result: [Vector] = []
        for i in sides.indices {
            guard let corner = sides[(i + sides.count - 1) % sides.count].meeting(sides[i]) else { return nil }
            result.append(corner)
        }
        return result
    }

    /// The point furthest from the middle is a corner of any polygon.
    private static func startingAtACorner(_ loop: [Vector]) -> [Vector] {
        let open = Array(loop.dropLast())
        let middle = PlaneMath.mean(open)
        var start = 0
        for i in open.indices
        where PlaneMath.distance(open[i], middle) > PlaneMath.distance(open[start], middle) { start = i }
        return Array(open[start...]) + Array(open[...start])
    }

    private static func corners(of ring: [Vector], size: Double) -> [Int] {
        var kept = PathSimplifier.corners(of: ring, tolerance: simplification * size)
        kept.removeLast()
        let short = shortSide * size
        while kept.count >= 3 {
            var weakest = smallestTurn, index: Int?
            for i in kept.indices {
                let here = ring[kept[i]]
                let into = here - ring[kept[(i + kept.count - 1) % kept.count]]
                let out = ring[kept[(i + 1) % kept.count]] - here
                var turn = abs(PlaneMath.turn(from: into, to: out))
                if min(PlaneMath.length(into), PlaneMath.length(out)) < short {
                    turn = min(turn, smallestTurn * 0.5 * PlaneMath.length(into) / short)
                }
                if turn < weakest { (weakest, index) = (turn, i) }
            }
            guard let gentle = index else { break }
            kept.remove(at: gentle)
        }
        return kept
    }

    private static func flattest(_ sides: [(line: FittedLine, points: [Vector])], limit: Double) -> Int? {
        var best = limit, index: Int?
        for i in sides.indices {
            let before = sides[(i + sides.count - 1) % sides.count].line
            let after = sides[(i + 1) % sides.count].line
            guard let corner = before.meeting(after),
                  PlaneMath.dot(corner - before.center, before.direction) >= 0,
                  PlaneMath.dot(corner - after.center, after.direction) <= 0 else { continue }
            var furthest = 0.0
            for p in sides[i].points {
                let gap = min(PlaneMath.distance(from: p, toSegment: before.center, corner),
                              PlaneMath.distance(from: p, toSegment: corner, after.center))
                furthest = max(furthest, gap)
            }
            if furthest < best { (best, index) = (furthest, i) }
        }
        return index
    }

    private static func bulge(_ sides: [[Vector]]) -> Double {
        var total = 0.0
        for points in sides {
            let chord = points[points.count - 1] - points[0]
            let squared = PlaneMath.dot(chord, chord)
            guard squared > 0 else { continue }
            var area = 0.0
            for p in points { area += PlaneMath.cross(chord, p - points[0]) }
            // The middle of a shallow curve is 1.5 times as high as its average.
            total += 1.5 * area / Double(points.count) / squared
        }
        return total / Double(sides.count)
    }
}

/// Makes nearly regular polygons regular.
enum PolygonTidier {
    typealias Vector = SIMD2<Double>

    private static let degree = Double.pi / 180

    /// Corners in the order they were drawn.
    static func tidy(_ polygon: PolygonFit, size: Double) -> [Vector] {
        let corners = polygon.corners, count = corners.count
        var lengths: [Double] = [], turns: [Double] = []
        for i in 0..<count {
            let into = corners[i] - corners[(i + count - 1) % count]
            let out = corners[(i + 1) % count] - corners[i]
            lengths.append(PlaneMath.length(out))
            turns.append(PlaneMath.turn(from: into, to: out))
        }
        let average = lengths.reduce(0, +) / Double(count)
        func hasEvenSides(_ tolerance: Double) -> Bool {
            lengths.allSatisfy { abs($0 - average) <= tolerance * average }
        }
        func turnsBy(_ angle: Double, _ tolerance: Double) -> Bool {
            turns.allSatisfy { abs(abs($0) - angle) < tolerance * degree }
        }

        if count == 4 {
            if turnsBy(Double.pi / 2, 14) { return rectangle(corners) }
            if hasEvenSides(0.1) { return rhombus(corners) }
        } else if hasEvenSides(count == 3 ? 0.1 : 0.22),
                  turnsBy(2 * Double.pi / Double(count), count == 3 ? 9 : 14) {
            return regular(corners, clockwise: turns[0] > 0)
        }
        return straightened(polygon.sides, corners: corners, size: size)
    }

    private static func rectangle(_ c: [Vector]) -> [Vector] {
        // Four times the angle is the same for all four sides.
        var sines = 0.0, cosines = 0.0
        for i in 0..<4 {
            let side = c[(i + 1) % 4] - c[i]
            let angle = 4 * PlaneMath.angle(side), length = PlaneMath.length(side)
            sines += length * sin(angle)
            cosines += length * cos(angle)
        }
        var angle = atan2(sines, cosines) / 4
        if abs(angle) < ShapeRecognizer.snapAngle {
            angle = 0
        } else if abs(angle) > 41 * degree {
            angle = angle < 0 ? -Double.pi / 4 : Double.pi / 4
        }

        let first = c[1] - c[0], second = c[2] - c[1]
        var u = PlaneMath.direction(angle)
        if abs(PlaneMath.dot(u, first)) < abs(PlaneMath.cross(u, first)) { u = PlaneMath.perpendicular(u) }
        if PlaneMath.dot(u, first) < 0 { u = -u }
        var v = PlaneMath.perpendicular(u)
        if PlaneMath.dot(v, second) < 0 { v = -v }
        var width = (PlaneMath.dot(first, u) - PlaneMath.dot(c[3] - c[2], u)) / 4
        var height = (PlaneMath.dot(second, v) - PlaneMath.dot(c[0] - c[3], v)) / 4
        if abs(width - height) <= 0.1 * max(width, height) {
            width = (width + height) / 2
            height = width
        }
        let middle = PlaneMath.mean(c), across = u * width, down = v * height
        return [middle - across - down, middle + across - down,
                middle + across + down, middle - across + down]
    }

    private static func rhombus(_ c: [Vector]) -> [Vector] {
        let first = c[2] - c[0], second = c[3] - c[1]
        let side: Double = PlaneMath.dot(PlaneMath.perpendicular(first), second) < 0 ? -1 : 1
        let turnedBack = PlaneMath.perpendicular(PlaneMath.unit(second)) * (-side)
        let u = ShapeRecognizer.snapped(PlaneMath.unit(PlaneMath.unit(first) + turnedBack))
        let v = PlaneMath.perpendicular(u) * side
        let middle = PlaneMath.mean(c)
        let along = u * (PlaneMath.length(first) / 2), across = v * (PlaneMath.length(second) / 2)
        return [middle - along, middle - across, middle + along, middle + across]
    }

    private static func regular(_ c: [Vector], clockwise: Bool) -> [Vector] {
        let count = c.count, middle = PlaneMath.mean(c)
        let step = (clockwise ? 2 : -2) * Double.pi / Double(count)
        var radius = 0.0, sines = 0.0, cosines = 0.0
        for (i, corner) in c.enumerated() {
            let offset = corner - middle
            radius += PlaneMath.length(offset) / Double(count)
            let angle = PlaneMath.angle(offset) - step * Double(i)
            sines += sin(angle)
            cosines += cos(angle)
        }
        var start = atan2(sines, cosines)
        // Turn it so that one side is level or upright, if one nearly is.
        let positions = count % 4 == 0 ? count : count % 2 == 0 ? 2 * count : 4 * count
        let off = (start + step / 2).remainder(dividingBy: 2 * Double.pi / Double(positions))
        if abs(off) < ShapeRecognizer.snapAngle { start -= off }
        return (0..<count).map { middle + PlaneMath.direction(start + step * Double($0)) * radius }
    }

    /// Levels sides, squares corners and evens out parallel sides, one side at a time.
    private static func straightened(_ sides: [FittedLine], corners: [Vector], size: Double) -> [Vector] {
        let count = sides.count, tolerance = sin(ShapeRecognizer.snapAngle)
        var directions = sides.map { ShapeRecognizer.snapped($0.direction) }
        var isFixed = zip(directions, sides).map { $0 != $1.direction }

        for i in 0..<count {
            for j in [(i + count - 1) % count, (i + 1) % count] {
                guard !isFixed[i], abs(PlaneMath.dot(directions[i], directions[j])) <= tolerance else { continue }
                let square = PlaneMath.perpendicular(directions[j])
                directions[i] = PlaneMath.dot(square, directions[i]) < 0 ? -square : square
                isFixed[i] = true
                isFixed[j] = true
            }
        }
        if count == 4 {
            for i in 0..<2 {
                let a = directions[i], b = -directions[i + 2]
                guard PlaneMath.dot(a, b) > 0, abs(PlaneMath.cross(a, b)) <= tolerance else { continue }
                let shared = isFixed[i] ? a : isFixed[i + 2] ? b : PlaneMath.unit(a + b)
                directions[i] = shared
                directions[i + 2] = -shared
            }
        }

        let lines = zip(sides, directions).map { FittedLine(center: $0.center, direction: $1) }
        guard let tidy = PolygonFit.corners(of: lines),
              zip(tidy, corners).allSatisfy({ PlaneMath.distance($0, $1) <= 0.15 * size })
        else { return corners }
        return count == 3 ? isosceles(tidy, isFixed: isFixed) : tidy
    }

    /// Side `i` runs from corner `i` to the next.
    private static func isosceles(_ c: [Vector], isFixed: [Bool]) -> [Vector] {
        for apex in 0..<3 {
            let next = (apex + 1) % 3, last = (apex + 2) % 3
            let toNext = c[next] - c[apex], toLast = c[last] - c[apex]
            let a = PlaneMath.length(toNext), b = PlaneMath.length(toLast), leg = (a + b) / 2
            guard abs(a - b) <= 0.08 * leg else { continue }
            var result = c
            let isRight = abs(PlaneMath.dot(PlaneMath.unit(toNext), PlaneMath.unit(toLast))) < 1e-6
            if isRight || (!isFixed[next] && (isFixed[apex] || isFixed[last])) {
                result[next] = c[apex] + PlaneMath.unit(toNext) * leg
                result[last] = c[apex] + PlaneMath.unit(toLast) * leg
            } else {
                let middle = PlaneMath.point(c[next], c[last], 0.5)
                let up = PlaneMath.perpendicular(PlaneMath.unit(c[last] - c[next]))
                result[apex] = middle + up * PlaneMath.dot(c[apex] - middle, up)
            }
            return result
        }
        return c
    }
}
