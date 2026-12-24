import CoreContracts
import CoreGraphics
import Foundation

/// Turns one hand-drawn stroke into a tidy shape, or nil when it looks like writing.
/// Small rounded letters such as "o" are told apart from shapes by size alone.
public struct ShapeRecognizer: ShapeRecognizing {
    typealias Vector = SIMD2<Double>

    // Sizes in page points. Capitals between 22 point lines are about 15 points tall.
    private static let smallestShape = 20.0
    private static let smallestArrow = 24.0
    private static let smallestArc = 30.0
    /// Shapes with five or more corners need more room to be told from letters like "D".
    private static let smallestManyCorners = 30.0

    // Relative to the length of the line or the diagonal of the shape.
    /// Furthest a line may stray from straight, to either side.
    private static let lineBend = 0.025
    /// Longest path relative to the distance between its ends.
    private static let lineDetour = 1.12
    private static let arcError = 0.02
    private static let ellipseError = 0.035
    private static let narrowestEllipse = 0.15
    /// Rounder than this and an ellipse was meant to be a circle.
    private static let circleRatio = 0.88

    private static let axisSnap = 6 * Double.pi / 180
    private static let ellipseAxisSnap = 8 * Double.pi / 180
    private static let sampleCount = 128

    public init() {}

    // MARK: ShapeRecognizing

    public func recognize(_ points: [StrokePoint]) -> RecognizedShape? {
        let raw = points.filter { $0.x.isFinite && $0.y.isFinite }.map { PlaneMath.vector($0) }
        let size = PlaneMath.diagonal(raw)
        guard raw.count > 2, size >= Self.smallestShape else { return nil }

        let spacing = min(2, size / 100)
        var path: [Vector] = []
        for p in PlaneMath.withoutRests(raw) {
            if let last = path.last, PlaneMath.distance(last, p) < spacing { continue }
            path.append(p)
        }
        guard path.count >= 8 else { return nil }
        path = PlaneMath.resample(path, count: Self.sampleCount)

        if let line = Self.line(path) { return line }
        if let loop = PlaneMath.closedLoop(path) { return Self.closedShape(loop, size: size) }
        return Self.arrow(path, size: size) ?? Self.arc(path, size: size)
    }

    public func points(for shape: RecognizedShape, like original: [StrokePoint]) -> [StrokePoint] {
        guard let first = original.first, let last = original.last, !shape.outline.isEmpty else { return [] }
        let forces = original.map(\.force).sorted()
        let altitudes = original.map(\.altitude).sorted()
        let force = forces[forces.count / 2], altitude = altitudes[altitudes.count / 2]
        let azimuth = Self.averageAngle(original.map(\.azimuth))
        let roll = Self.averageAngle(original.map(\.rollAngle))

        let path = shape.outline.map { PlaneMath.vector($0) }
        let length = PlaneMath.pathLength(path)
        let elapsed = last.timestamp - first.timestamp
        let duration = elapsed > 0 ? elapsed : Double(path.count) / 240
        var result: [StrokePoint] = []
        result.reserveCapacity(path.count)
        var travelled = 0.0, previous = path[0], time = first.timestamp
        for p in path {
            travelled += PlaneMath.distance(previous, p)
            previous = p
            let even = first.timestamp + (length > 0 ? duration * travelled / length : 0)
            time = result.isEmpty ? first.timestamp : max(even, time.nextUp)
            result.append(StrokePoint(x: Float(p.x), y: Float(p.y), force: force, altitude: altitude,
                                      azimuth: azimuth, rollAngle: roll, timestamp: time))
        }
        return result
    }

    /// The style to store a recognised shape with. Smoothing is for shaky hands and would
    /// round off the exact corners.
    public static func style(for style: InkStyle) -> InkStyle {
        InkStyle(tool: style.tool, color: style.color, width: style.width, pattern: style.pattern,
                 tipSharpness: style.tipSharpness, pressureSensitivity: style.pressureSensitivity,
                 tipFlatness: style.tipFlatness, stabilization: 0,
                 reactsToRoll: style.reactsToRoll, adjustsWidthBySpeed: style.adjustsWidthBySpeed)
    }

    private static func averageAngle(_ angles: [Float]) -> Float {
        var x: Float = 0, y: Float = 0
        for angle in angles {
            x += cosf(angle)
            y += sinf(angle)
        }
        return atan2f(y, x)
    }

    // MARK: Open shapes

    private static func line(_ path: [Vector]) -> RecognizedShape? {
        let start = path[0], end = path[path.count - 1]
        let length = PlaneMath.distance(start, end)
        guard length >= smallestShape, PlaneMath.pathLength(path) <= length * lineDetour else { return nil }
        let fit = FittedLine(path)
        guard path.allSatisfy({ fit.distance(to: $0) <= lineBend * length }) else { return nil }
        let a = fit.projection(of: start)
        let b = a + snapped(fit.direction) * length
        return RecognizedShape(kind: .line, outline: outline([a, b]),
                               corners: [a, b].map { PlaneMath.cgPoint($0) }, isClosed: false)
    }

    /// One stroke that draws the shaft, reaches the tip and then adds the head: either both
    /// barbs from the tip, or a triangle.
    private static func arrow(_ path: [Vector], size: Double) -> RecognizedShape? {
        guard size >= smallestArrow else { return nil }
        let turns = openCorners(path, size: size)
        guard turns.count == 4 || turns.count == 5 else { return nil }
        let corners = turns.map { path[$0] }
        let start = corners[0], tip = corners[1], first = corners[2]
        let shaft = PlaneMath.distance(start, tip)
        var second = corners[3], back = tip
        if corners.count == 5 {
            back = corners[4]
            if PlaneMath.distance(corners[3], tip) < PlaneMath.distance(corners[4], tip) {
                (second, back) = (corners[4], corners[3])
            }
        }
        guard PlaneMath.distance(back, tip) <= 0.15 * shaft else { return nil }
        for p in path[turns[0]...turns[1]]
        where PlaneMath.distance(from: p, toSegment: start, tip) > 0.05 * shaft { return nil }

        let lengths = [PlaneMath.distance(first, tip), PlaneMath.distance(second, back)]
        let shorter = min(lengths[0], lengths[1]), longer = max(lengths[0], lengths[1])
        guard shorter >= 0.05 * shaft, longer <= 0.6 * shaft, longer <= 2.5 * shorter else { return nil }
        let toStart = start - tip
        let a = PlaneMath.turn(from: toStart, to: first - tip)
        let b = PlaneMath.turn(from: toStart, to: second - back)
        let narrowest = 12 * Double.pi / 180, widest = 80 * Double.pi / 180
        guard a * b < 0, min(abs(a), abs(b)) >= narrowest, max(abs(a), abs(b)) <= widest else { return nil }

        let direction = snapped(PlaneMath.unit(tip - start))
        let end = start + direction * shaft
        let opening = min(max((abs(a) + abs(b)) / 2, 20 * Double.pi / 180), 45 * Double.pi / 180)
        let barb = (shorter + longer) / 2
        let backwards = PlaneMath.angle(-direction)
        let side: Double = a > 0 ? 1 : -1
        let left = end + PlaneMath.direction(backwards + side * opening) * barb
        let right = end + PlaneMath.direction(backwards - side * opening) * barb
        let tidy = [start, end, left, end, right]
        return RecognizedShape(kind: .arrow, outline: outline(tidy),
                               corners: tidy.map { PlaneMath.cgPoint($0) }, isClosed: false)
    }

    private static func arc(_ path: [Vector], size: Double) -> RecognizedShape? {
        guard size >= smallestArc, let circle = FittedCircle(path) else { return nil }
        let length = PlaneMath.pathLength(path)
        var squares = 0.0, sweep = 0.0
        for p in path {
            let error = PlaneMath.distance(p, circle.center) - circle.radius
            squares += error * error
        }
        for (a, b) in zip(path, path.dropFirst()) {
            sweep += PlaneMath.turn(from: a - circle.center, to: b - circle.center)
        }
        guard (squares / Double(path.count)).squareRoot() <= arcError * length,
              abs(sweep) >= 0.35, abs(sweep) <= 5.9 else { return nil }

        // A corner puts most of the bending in one place.
        let span = path.count / 8
        var bends: [Double] = []
        for i in stride(from: 0, to: path.count - 2 * span, by: span) {
            bends.append(PlaneMath.turn(from: path[i + span] - path[i],
                                        to: path[i + 2 * span] - path[i + span]))
        }
        let total = bends.reduce(0, +)
        let sharpest = bends.map { total < 0 ? -$0 : $0 }.max() ?? 0
        guard sharpest <= 0.45 * abs(total) else { return nil }

        let from = PlaneMath.angle(path[0] - circle.center)
        let steps = curveSteps(length: abs(sweep) * circle.radius)
        let points = (0...steps).map { i -> CGPoint in
            let angle = from + sweep * Double(i) / Double(steps)
            return PlaneMath.cgPoint(circle.center + PlaneMath.direction(angle) * circle.radius)
        }
        return RecognizedShape(kind: .arc, outline: points, isClosed: false)
    }

    /// Indices of the ends and the sharp turns between them.
    private static func openCorners(_ path: [Vector], size: Double) -> [Int] {
        var kept = PathSimplifier.corners(of: path, tolerance: 0.02 * size)
        while kept.count > 2 {
            var weakest = 28 * Double.pi / 180, index: Int?
            for i in 1..<(kept.count - 1) {
                let into = path[kept[i]] - path[kept[i - 1]], out = path[kept[i + 1]] - path[kept[i]]
                let turn = abs(PlaneMath.turn(from: into, to: out))
                if turn < weakest { (weakest, index) = (turn, i) }
            }
            guard let gentle = index else { break }
            kept.remove(at: gentle)
        }
        // A rounded corner shows up as two close together.
        var i = 1
        while i + 2 < kept.count {
            if PlaneMath.distance(path[kept[i]], path[kept[i + 1]]) < 0.09 * size {
                kept.replaceSubrange(i...(i + 1), with: [(kept[i] + kept[i + 1]) / 2])
            } else {
                i += 1
            }
        }
        return kept
    }

    // MARK: Closed shapes

    private static func closedShape(_ loop: [Vector], size: Double) -> RecognizedShape? {
        let turning = PlaneMath.turning(ofLoop: loop)
        guard abs(abs(turning) - 2 * Double.pi) <= 0.6 else { return nil }
        let fitted = FittedEllipse(Array(loop.dropLast()))
        let ellipseMiss = fitted.map { $0.error / size } ?? Double.infinity

        if let polygon = PolygonFit(loop, size: size) {
            let count = polygon.sides.count
            let miss = polygon.error / size
            // With enough corners a polygon follows any curve, so it has to be clearly better.
            let needed = ellipseMiss * (count <= 4 ? 0.8 : 0.6)
            if miss <= PolygonFit.largestError, miss < needed,
               count <= 4 || size >= smallestManyCorners {
                return closedPolygon(PolygonTidier.tidy(polygon, size: size), near: loop[0])
            }
        }
        guard let ellipse = fitted, ellipseMiss <= ellipseError,
              ellipse.minor > narrowestEllipse * ellipse.major else { return nil }
        return closedEllipse(ellipse, startingAt: loop[0], clockwise: turning > 0)
    }

    private static func closedPolygon(_ corners: [Vector], near start: Vector) -> RecognizedShape {
        var first = 0
        for i in corners.indices
        where PlaneMath.distance(corners[i], start) < PlaneMath.distance(corners[first], start) { first = i }
        let ordered = Array(corners[first...]) + Array(corners[..<first])
        return RecognizedShape(kind: .polygon, outline: outline(ordered + [ordered[0]]),
                               corners: ordered.map { PlaneMath.cgPoint($0) }, isClosed: true)
    }

    private static func closedEllipse(_ fit: FittedEllipse, startingAt start: Vector,
                                      clockwise: Bool) -> RecognizedShape {
        var major = fit.major, minor = fit.minor, angle = fit.angle
        if minor > circleRatio * major {
            major = (major + minor) / 2
            minor = major
            angle = 0
        } else {
            let off = angle.remainder(dividingBy: Double.pi / 2)
            if abs(off) < ellipseAxisSnap { angle -= off }
        }
        let long = PlaneMath.direction(angle), short = PlaneMath.perpendicular(long)
        let offset = start - fit.center
        let from = atan2(PlaneMath.dot(offset, short) / minor, PlaneMath.dot(offset, long) / major)
        let turn = clockwise ? 2 * Double.pi : -2 * Double.pi
        let steps = curveSteps(length: Double.pi * (major + minor))
        var points = (0..<steps).map { i -> CGPoint in
            let t = from + turn * Double(i) / Double(steps)
            let along: Vector = long * (major * cos(t))
            let across: Vector = short * (minor * sin(t))
            return PlaneMath.cgPoint(fit.center + along + across)
        }
        points.append(points[0])
        return RecognizedShape(kind: .ellipse, outline: points, isClosed: true)
    }

    // MARK: Outlines

    private static func curveSteps(length: Double) -> Int { Int(min(max(length / 1.5, 48), 900)) }

    /// Straight edges through exact corners. Extra points right beside each corner keep the
    /// stroke's curve from cutting or overshooting it.
    private static func outline(_ corners: [Vector]) -> [CGPoint] {
        let guardDistance = 0.25, spacing = 4.0
        var result = [PlaneMath.cgPoint(corners[0])]
        for (a, b) in zip(corners, corners.dropFirst()) {
            let length = PlaneMath.distance(a, b)
            guard length > 0 else { continue }
            if length > 4 * guardDistance {
                let inner = length - 2 * guardDistance
                let steps = max(Int((inner / spacing).rounded(.up)), 1)
                for i in 0...steps {
                    let along = guardDistance + inner * Double(i) / Double(steps)
                    result.append(PlaneMath.cgPoint(PlaneMath.point(a, b, along / length)))
                }
            }
            result.append(PlaneMath.cgPoint(b))
        }
        return result
    }

    /// Exactly horizontal or vertical when close to it, otherwise unchanged.
    static func snapped(_ direction: Vector) -> Vector {
        let angle = PlaneMath.angle(direction)
        guard abs(angle.remainder(dividingBy: Double.pi / 2)) <= axisSnap else { return direction }
        return abs(direction.x) > abs(direction.y)
            ? Vector(direction.x < 0 ? -1 : 1, 0) : Vector(0, direction.y < 0 ? -1 : 1)
    }

    static var snapAngle: Double { axisSnap }
}
