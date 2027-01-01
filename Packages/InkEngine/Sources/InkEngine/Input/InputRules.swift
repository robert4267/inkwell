import CoreContracts
import CoreGraphics
import Foundation

extension StrokePoint {
    /// The same sample somewhere else.
    func relocated(to p: CGPoint) -> StrokePoint {
        StrokePoint(x: Float(p.x), y: Float(p.y), force: force, altitude: altitude,
                    azimuth: azimuth, rollAngle: rollAngle, timestamp: timestamp)
    }
}

/// Tells a short, still touch from a drag. Works in view points.
struct TapDetector: Sendable {
    static let slop: CGFloat = 6
    static let maximumDuration: TimeInterval = 0.35

    let start: CGPoint
    let startTime: TimeInterval
    private(set) var hasMoved = false

    init(at start: CGPoint = .zero, time: TimeInterval = 0) {
        self.start = start
        startTime = time
    }

    mutating func move(to p: CGPoint) {
        if hypot(p.x - start.x, p.y - start.y) > Self.slop { hasMoved = true }
    }

    func isTap(at time: TimeInterval) -> Bool {
        !hasMoved && time - startTime <= Self.maximumDuration
    }

    /// As long as a finger has to rest for the menu.
    func isHold(at time: TimeInterval) -> Bool { !hasMoved && time - startTime >= 0.5 }
}

/// Tells a resting hand from a finger.
enum PalmRules {
    /// View points. A flat thumb stays well below it.
    static let largestFinger: CGFloat = 60

    static func isPalm(radius: CGFloat) -> Bool { radius > largestFinger }
}

/// Notices a pencil resting at the end of a stroke. Works in view points.
struct HoldDetector: Sendable {
    static let duration: TimeInterval = 0.45
    /// A resting hand still trembles this much.
    static let radius: CGFloat = 3
    /// Strokes shorter than this never turn into shapes.
    static let minimumLength: CGFloat = 30

    private var anchor: CGPoint?
    private var restingSince: TimeInterval = 0
    private var length: CGFloat = 0
    private var ignoresRest = false

    mutating func add(_ p: CGPoint, at time: TimeInterval) {
        guard let from = anchor else {
            anchor = p
            restingSince = time
            return
        }
        let step = hypot(p.x - from.x, p.y - from.y)
        guard step > Self.radius else { return }
        length += step
        anchor = p
        restingSince = time
        ignoresRest = false
    }

    /// Seconds until this counts as a hold, if the pencil stays where it is. 0 when it does now.
    func remaining(at time: TimeInterval) -> TimeInterval {
        guard length >= Self.minimumLength, !ignoresRest else { return Self.duration }
        return max(0, restingSince + Self.duration - time)
    }

    /// Waits for movement before the next hold.
    mutating func ignoreCurrentRest() { ignoresRest = true }
}

/// A recognised shape while the pencil is still down. Dragging on changes its size.
struct HeldShape: Sendable {
    private let isLine: Bool
    private let points: [StrokePoint]
    private let grip: CGPoint
    private let slop: CGFloat
    private let center: CGPoint

    /// `grip` is where the pencil was when the shape appeared. Movement within `slop` of it
    /// changes nothing, so lifting the pencil does not either.
    init(kind: RecognizedShape.Kind, points: [StrokePoint], grip: CGPoint, slop: CGFloat) {
        isLine = kind == .line
        self.points = points
        self.grip = grip
        self.slop = slop
        let xs = points.map { CGFloat($0.x) }
        let ys = points.map { CGFloat($0.y) }
        center = CGPoint(x: ((xs.min() ?? 0) + (xs.max() ?? 0)) / 2,
                         y: ((ys.min() ?? 0) + (ys.max() ?? 0)) / 2)
    }

    func points(draggedTo p: CGPoint) -> [StrokePoint] {
        guard hypot(p.x - grip.x, p.y - grip.y) > slop else { return points }
        return isLine ? movingEnd(to: p) : scaled(towards: p)
    }

    private func movingEnd(to p: CGPoint) -> [StrokePoint] {
        guard let start = points.first?.location, let end = points.last?.location else { return points }
        let old = CGVector(dx: end.x - start.x, dy: end.y - start.y)
        let lengthSquared = old.dx * old.dx + old.dy * old.dy
        guard lengthSquared > 0 else { return points }
        let target = StraightLine.end(from: start, to: CGPoint(x: end.x + p.x - grip.x,
                                                              y: end.y + p.y - grip.y))
        let new = CGVector(dx: target.x - start.x, dy: target.y - start.y)
        return points.map { point in
            let along = ((point.location.x - start.x) * old.dx
                + (point.location.y - start.y) * old.dy) / lengthSquared
            return point.relocated(to: CGPoint(x: start.x + new.dx * along, y: start.y + new.dy * along))
        }
    }

    private func scaled(towards p: CGPoint) -> [StrokePoint] {
        let before = hypot(grip.x - center.x, grip.y - center.y)
        guard before > slop else { return points }
        let factor = max(hypot(p.x - center.x, p.y - center.y) / before, 0.1)
        return points.map { point in
            point.relocated(to: CGPoint(x: center.x + (point.location.x - center.x) * factor,
                                        y: center.y + (point.location.y - center.y) * factor))
        }
    }
}

/// Straight lines that like to be horizontal, vertical or diagonal.
enum StraightLine {
    private static let snapAngle = 4 * CGFloat.pi / 180
    /// Page points between samples.
    private static let spacing: CGFloat = 4
    private static let maximumSteps: CGFloat = 256
    /// Ordinary writing pressure, all the way along.
    private static let force: Float = 0.25

    /// `p`, moved onto the nearest multiple of 45 degrees when it is close to one.
    static func end(from start: CGPoint, to p: CGPoint) -> CGPoint {
        let dx = p.x - start.x
        let dy = p.y - start.y
        let angle = atan2(dy, dx)
        let snapped = (angle / (.pi / 4)).rounded() * (.pi / 4)
        guard abs(angle - snapped) <= snapAngle else { return p }
        let length = hypot(dx, dy) * cos(angle - snapped)
        return CGPoint(x: start.x + length * cos(snapped), y: start.y + length * sin(snapped))
    }

    static func points(from start: StrokePoint, to end: CGPoint, at time: TimeInterval) -> [StrokePoint] {
        let from = start.location
        let length = hypot(end.x - from.x, end.y - from.y)
        let steps = length > 0.01 ? Int(min(max((length / spacing).rounded(.up), 1), maximumSteps)) : 0
        return (0...steps).map { i in
            let t = steps == 0 ? 0 : CGFloat(i) / CGFloat(steps)
            return StrokePoint(x: Float(from.x + (end.x - from.x) * t),
                               y: Float(from.y + (end.y - from.y) * t),
                               force: force, altitude: start.altitude, azimuth: start.azimuth,
                               rollAngle: start.rollAngle,
                               timestamp: start.timestamp + (time - start.timestamp) * Double(t))
        }
    }
}

/// The ruler edge a stroke runs along, in page space.
struct RulerGuide: Equatable, Sendable {
    private let origin: CGPoint
    private let direction: CGVector

    /// Nil when `start` is further than `reach` from both edges.
    init?(_ ruler: RulerEdge, near start: CGPoint, reach: CGFloat) {
        let direction = CGVector(dx: cos(ruler.angle), dy: sin(ruler.angle))
        let normal = CGVector(dx: -direction.dy, dy: direction.dx)
        let distance = (start.x - ruler.center.x) * normal.dx + (start.y - ruler.center.y) * normal.dy
        let edge = distance < 0 ? -ruler.thickness / 2 : ruler.thickness / 2
        guard abs(distance - edge) <= reach else { return nil }
        origin = CGPoint(x: ruler.center.x + normal.dx * edge, y: ruler.center.y + normal.dy * edge)
        self.direction = direction
    }

    func project(_ p: CGPoint) -> CGPoint {
        let along = (p.x - origin.x) * direction.dx + (p.y - origin.y) * direction.dy
        return CGPoint(x: origin.x + direction.dx * along, y: origin.y + direction.dy * along)
    }

    func project(_ point: StrokePoint) -> StrokePoint { point.relocated(to: project(point.location)) }
}
