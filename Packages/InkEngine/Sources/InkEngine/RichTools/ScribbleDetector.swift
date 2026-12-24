import CoreContracts
import CoreGraphics
import Foundation

/// Recognises a quick scribble over existing ink as a wish to erase it.
///
/// Erasing by mistake is worse than missing a scribble, so every limit below must hold at once.
/// Writing fails several of them: a word advances too far between strokes, its letters bend
/// too much, and it rarely covers ink that is already there.
public struct ScribbleDetector: ScribbleDetecting {
    /// Changes of direction along the main axis. An "m" has four, a "w" three, underlining twice one.
    static let fewestReversals = 5
    /// Passes a second. A quick scribble reaches 7 to 12; careful hatching stays near 4.
    static let slowestRate = 6.0
    /// Page points a second. Keeps slow, tiny movements out.
    static let slowestSpeed = 150.0
    /// How much of the movement follows one axis: 1 is perfectly back and forth, letters stay below 0.85.
    static let leastAlignment = 0.85
    /// Sideways progress per pass, relative to the length of a pass. Letters advance by 0.18 and more.
    static let largestAdvance = 0.15
    /// Average pass relative to the longest reach. In words tall and short strokes mix, giving 0.5 to 0.7.
    static let fullestPass = 0.75
    /// Share of the scribble's reach that a movement must undo to count as a reversal.
    static let reversalSize = 0.25
    /// Share of a stroke's length that must lie under the scribble.
    static let neededCoverage = 0.6
    /// How far from the scribble's centreline ink still counts as covered, page points.
    static let coverageReach = 2.5...6.0

    public init() {}

    public func targets(of scribble: Stroke, in page: PageDocument) -> [StrokeID] {
        targets(of: scribble, in: page, index: FlatStrokeIndex(strokes: page.strokes))
    }

    /// `index` must be in step with `page`, which may already contain the scribble.
    public func targets(of scribble: Stroke, in page: PageDocument, index: FlatStrokeIndex) -> [StrokeID] {
        precondition(index.count == page.strokes.count, "index does not match this page")
        // Highlighting back and forth over text is normal use.
        guard scribble.style.tool != .highlighter, scribble.style.tool != .tape,
              let motion = Motion(scribble.points), motion.isScribble else { return [] }

        let gap = motion.width / Double(motion.passes)
        let reach = min(max(gap, Self.coverageReach.lowerBound), Self.coverageReach.upperBound)
        guard let covered = CoverageGrid(motion.path, reach: reach + Double(scribble.style.width) / 2) else { return [] }
        return index.candidateIndices(in: covered.bounds).compactMap { i -> StrokeID? in
            let stroke = page.strokes[i]
            guard stroke.id != scribble.id, stroke.style.tool != .tape else { return nil }
            let coverage = PathSampler.fraction(of: stroke.points) { x, y in covered.contains(x: x, y: y) }
            return coverage >= Self.neededCoverage ? stroke.id : nil
        }
    }

    struct Motion {
        /// Without samples closer than a point to the one before.
        let path: [SIMD2<Double>]
        let passes: Int
        let alignment: Double
        let passesPerSecond: Double
        let speed: Double
        /// Extent across the main axis.
        let width: Double
        /// Extent along the main axis.
        let reach: Double
        let averagePass: Double

        /// Nil for a dot or a stroke without timing.
        init?(_ points: [StrokePoint]) {
            let usable = points.filter { $0.x.isFinite && $0.y.isFinite }
            guard let first = usable.first, let last = usable.last else { return nil }
            let duration = last.timestamp - first.timestamp
            var path: [SIMD2<Double>] = []
            for p in usable {
                let place = PlaneMath.vector(p)
                if let previous = path.last, PlaneMath.distance(previous, place) < 1 { continue }
                path.append(place)
            }
            let length = PlaneMath.pathLength(path)
            guard duration > 0, length > 0 else { return nil }

            // Doubling the angles makes opposite directions add up instead of cancelling.
            var sines = 0.0, cosines = 0.0
            for (a, b) in zip(path, path.dropFirst()) {
                let step = b - a, size = PlaneMath.length(step), angle = 2 * PlaneMath.angle(step)
                sines += size * sin(angle)
                cosines += size * cos(angle)
            }
            let axis = PlaneMath.direction(atan2(sines, cosines) / 2)
            let along = path.map { PlaneMath.dot($0, axis) }
            let across = path.map { PlaneMath.cross(axis, $0) }
            let reach = (along.max() ?? 0) - (along.min() ?? 0)
            guard reach > 0 else { return nil }
            let passes = Self.reversals(along, needed: ScribbleDetector.reversalSize * reach) + 1

            self.path = path
            self.passes = passes
            self.alignment = PlaneMath.length(SIMD2(sines, cosines)) / length
            self.passesPerSecond = Double(passes) / duration
            self.speed = length / duration
            self.width = (across.max() ?? 0) - (across.min() ?? 0)
            self.reach = reach
            self.averagePass = length / Double(passes)
        }

        var isScribble: Bool {
            let advance = width / Double(passes) / averagePass
            return passes > ScribbleDetector.fewestReversals
                && passesPerSecond >= ScribbleDetector.slowestRate
                && speed >= ScribbleDetector.slowestSpeed
                && alignment >= ScribbleDetector.leastAlignment
                && advance <= ScribbleDetector.largestAdvance
                && averagePass >= ScribbleDetector.fullestPass * reach
        }

        private static func reversals(_ values: [Double], needed: Double) -> Int {
            guard let first = values.first else { return 0 }
            var count = 0, heading = 0
            var high = first, low = first
            for value in values {
                high = max(high, value)
                low = min(low, value)
                if heading >= 0, high - value > needed {
                    if heading > 0 { count += 1 }
                    heading = -1
                    low = value
                } else if heading <= 0, value - low > needed {
                    if heading < 0 { count += 1 }
                    heading = 1
                    high = value
                }
            }
            return count
        }
    }
}

/// The area within a distance of a path, as a coarse bitmap.
private struct CoverageGrid {
    let bounds: CGRect
    private let cell: Double
    private let columns: Int
    private let rows: Int
    private var isCovered: [Bool]

    /// Nil for an empty path.
    init?(_ path: [SIMD2<Double>], reach: Double) {
        guard let first = path.first else { return nil }
        var low = first, high = first
        for p in path {
            low = SIMD2(min(low.x, p.x), min(low.y, p.y))
            high = SIMD2(max(high.x, p.x), max(high.y, p.y))
        }
        let margin = SIMD2<Double>(reach, reach)
        low -= margin
        high += margin
        let size = high - low
        cell = max(1, max(size.x, size.y) / 256)
        columns = Int(size.x / cell) + 1
        rows = Int(size.y / cell) + 1
        bounds = CGRect(x: low.x, y: low.y, width: size.x, height: size.y)
        isCovered = [Bool](repeating: false, count: columns * rows)

        // Places a cell apart, so the discs around them leave no holes.
        let steps = min(max(Int(PlaneMath.pathLength(path) / max(cell, reach / 2)), 1), 20_000)
        for p in PlaneMath.resample(path, count: steps + 1) { cover(p - low, reach) }
    }

    func contains(x: Double, y: Double) -> Bool {
        let column = Int((x - Double(bounds.minX)) / cell), row = Int((y - Double(bounds.minY)) / cell)
        guard x >= Double(bounds.minX), y >= Double(bounds.minY), column < columns, row < rows else { return false }
        return isCovered[row * columns + column]
    }

    private mutating func cover(_ center: SIMD2<Double>, _ reach: Double) {
        let top = max(Int((center.y - reach) / cell), 0), bottom = min(Int((center.y + reach) / cell), rows - 1)
        let left = max(Int((center.x - reach) / cell), 0), right = min(Int((center.x + reach) / cell), columns - 1)
        guard top <= bottom, left <= right else { return }
        for row in top...bottom {
            for column in left...right {
                let x = (Double(column) + 0.5) * cell - center.x, y = (Double(row) + 0.5) * cell - center.y
                if x * x + y * y <= reach * reach { isCovered[row * columns + column] = true }
            }
        }
    }
}
