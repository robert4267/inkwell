import CoreContracts
import CoreGraphics
import Foundation

public struct StrokeEraser: StrokeErasing {
    /// Page points. Shorter leftovers cannot be seen, and shorter overlaps are rounding
    /// noise from an earlier cut at the same place.
    private static let smallestExtent = 0.02

    private let shaper: any StrokeShaping

    public init(shaper: any StrokeShaping) {
        self.shaper = shaper
    }

    public func erase(_ page: PageDocument, along path: [CGPoint],
                      settings: EraserSettings) -> PageEdit {
        erase(page, index: FlatStrokeIndex(strokes: page.strokes), along: path, settings: settings)
    }

    /// `index` must be in step with `page`.
    public func erase(_ page: PageDocument, index: FlatStrokeIndex, along path: [CGPoint],
                      settings: EraserSettings) -> PageEdit {
        precondition(index.count == page.strokes.count, "index does not match this page")
        guard let eraser = SweptEraser(path: path, radius: settings.radius) else { return PageEdit() }

        var removals: [PageEdit.Placed] = []
        var insertions: [PageEdit.Placed] = []
        // How far strokes above this point have moved in the edited page.
        var shift = 0
        for i in index.candidateIndices(in: eraser.bounds) {
            let stroke = page.strokes[i]
            guard Self.canErase(stroke.style.tool, settings),
                  let pieces = leftovers(of: stroke, eraser: eraser, mode: settings.mode)
            else { continue }
            removals.append(PageEdit.Placed(index: i, stroke: stroke))
            for (offset, piece) in pieces.enumerated() {
                insertions.append(PageEdit.Placed(index: i + shift + offset, stroke: piece))
            }
            shift += pieces.count - 1
        }
        let shapes = Self.shapes(on: page, touchedBy: eraser, settings)
        guard !shapes.isEmpty else { return PageEdit(removals: removals, insertions: insertions) }
        // Arrows that held on to a shape let go of it.
        let rest = ItemEditor.delete(items: shapes, strokes: [], in: page)
        return PageEdit(removals: removals, insertions: insertions,
                        itemRemovals: rest.itemRemovals, itemInsertions: rest.itemInsertions)
    }

    /// Shapes cannot be cut, so only the eraser for whole strokes takes them.
    private static func shapes(on page: PageDocument, touchedBy eraser: SweptEraser,
                               _ settings: EraserSettings) -> Set<ItemID> {
        guard settings.mode == .stroke, settings.target == .everything else { return [] }
        return Set(page.items.filter { item in
            guard case .shape(let shape) = item.content else { return false }
            return eraser.touches(ItemGeometry.centreline(of: item), width: shape.width)
        }.map(\.id))
    }

    private static func canErase(_ tool: InkTool, _ settings: EraserSettings) -> Bool {
        switch settings.target {
        case .highlighter: return tool == .highlighter
        case .tape: return tool == .tape
        case .everything: break
        }
        return tool != .tape || settings.mode == .stroke
    }

    /// Nil when the stroke is untouched, empty when nothing of it is left.
    private func leftovers(of stroke: Stroke, eraser: SweptEraser,
                           mode: EraserSettings.Mode) -> [Stroke]? {
        let nodes = shaper.nodes(for: stroke.points, style: stroke.style)
        guard !nodes.isEmpty else { return nil }
        let curve = ShapedCurve(nodes: nodes, points: stroke.points)
        if mode == .stroke || stroke.points.count == 1 || curve.length <= Self.smallestExtent {
            return eraser.touches(nodes) ? [] : nil
        }

        let erased = eraser.coveredRanges(of: nodes).filter {
            curve.length(from: $0.lowerBound, to: $0.upperBound) > Self.smallestExtent
        }
        guard !erased.isEmpty else { return nil }

        var pieces: [Stroke] = []
        func keep(from start: Double, to end: Double) {
            let length = curve.length(from: start, to: end)
            guard length > Self.smallestExtent, mode != .standard || length >= eraser.radius
            else { return }
            pieces.append(Stroke(style: stroke.style, points: curve.points(from: start, to: end)))
        }
        var start = 0.0
        for range in erased {
            keep(from: start, to: range.lowerBound)
            start = range.upperBound
        }
        keep(from: start, to: curve.end)
        return pieces
    }
}

/// A shaped centreline and the samples it came from. Positions count nodes, so 2.5 is
/// halfway between nodes 2 and 3.
private struct ShapedCurve {
    private let nodes: [InkNode]
    private let samples: [StrokePoint]
    /// Length from the start to each node.
    private let lengths: [Double]

    /// `nodes` and `points` must not be empty.
    init(nodes: [InkNode], points: [StrokePoint]) {
        var lengths = [0.0]
        lengths.reserveCapacity(nodes.count)
        var total = 0.0
        for (a, b) in zip(nodes, nodes.dropFirst()) {
            total += PlaneMath.length(PlaneMath.position(b) - PlaneMath.position(a))
            lengths.append(total)
        }
        self.nodes = nodes
        self.samples = points
        self.lengths = lengths
    }

    var end: Double { Double(nodes.count - 1) }
    var length: Double { lengths[lengths.count - 1] }

    func length(from start: Double, to end: Double) -> Double {
        lengthBefore(end) - lengthBefore(start)
    }

    /// Original samples between two positions, plus one new sample at each cut.
    func points(from start: Double, to end: Double) -> [StrokePoint] {
        // A sample this close to a cut would only duplicate it.
        let tolerance = 1e-3
        let cutsStart = start > 0, cutsEnd = end < self.end
        let first = cutsStart ? Int((source(at: start) + tolerance).rounded(.down)) + 1 : 0
        let last = cutsEnd ? Int((source(at: end) - tolerance).rounded(.up)) - 1 : samples.count - 1

        var result: [StrokePoint] = []
        if cutsStart { result.append(sample(at: start)) }
        let lower = max(first, 0), upper = min(last, samples.count - 1)
        if lower <= upper { result.append(contentsOf: samples[lower...upper]) }
        if cutsEnd { result.append(sample(at: end)) }
        return result
    }

    private func lengthBefore(_ position: Double) -> Double {
        let (i, j, t) = neighbours(of: position, count: lengths.count)
        return PlaneMath.mix(lengths[i], lengths[j], t)
    }

    private func source(at position: Double) -> Double {
        let (i, j, t) = neighbours(of: position, count: nodes.count)
        return PlaneMath.mix(Double(nodes[i].source), Double(nodes[j].source), t)
    }

    private func sample(at position: Double) -> StrokePoint {
        let (i, j, t) = neighbours(of: position, count: nodes.count)
        let place = PlaneMath.point(PlaneMath.position(nodes[i]), PlaneMath.position(nodes[j]), t)

        let (k, l, fraction) = neighbours(of: source(at: position), count: samples.count)
        let a = samples[k], b = samples[l]
        let f = Float(fraction)
        return StrokePoint(x: Float(place.x), y: Float(place.y),
                           force: a.force + (b.force - a.force) * f,
                           altitude: Self.turn(a.altitude, b.altitude, f),
                           azimuth: Self.turn(a.azimuth, b.azimuth, f),
                           rollAngle: Self.turn(a.rollAngle, b.rollAngle, f),
                           timestamp: PlaneMath.mix(a.timestamp, b.timestamp, fraction))
    }

    private func neighbours(of position: Double, count: Int) -> (Int, Int, Double) {
        let clamped = min(max(position, 0), Double(count - 1))
        let i = Int(clamped)
        return (i, min(i + 1, count - 1), clamped - Double(i))
    }

    /// Interpolates angles along the shortest arc.
    private static func turn(_ a: Float, _ b: Float, _ t: Float) -> Float {
        a + (b - a).remainder(dividingBy: 2 * Float.pi) * t
    }
}
