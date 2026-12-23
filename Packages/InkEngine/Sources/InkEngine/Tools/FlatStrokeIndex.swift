import CoreContracts
import CoreGraphics

/// Bounding boxes of a page's strokes in page order, one flat array per edge.
/// Derived and throwaway: rebuild it from the page whenever in doubt.
public struct FlatStrokeIndex: StrokeSpatialIndex {
    private var ids: [StrokeID] = []
    private var minX: [Float] = []
    private var minY: [Float] = []
    private var maxX: [Float] = []
    private var maxY: [Float] = []

    public init(strokes: [Stroke]) {
        ids.reserveCapacity(strokes.count)
        minX.reserveCapacity(strokes.count)
        minY.reserveCapacity(strokes.count)
        maxX.reserveCapacity(strokes.count)
        maxY.reserveCapacity(strokes.count)
        for stroke in strokes { insert(stroke, at: ids.count) }
    }

    public var count: Int { ids.count }

    public func candidates(in rect: CGRect) -> [StrokeID] {
        candidateIndices(in: rect).map { ids[$0] }
    }

    /// Page indices of strokes whose bounds touch the rectangle, back to front.
    public func candidateIndices(in rect: CGRect) -> [Int] {
        // Rounding to Float must never shrink the query.
        let left = Float(rect.minX).nextDown, right = Float(rect.maxX).nextUp
        let top = Float(rect.minY).nextDown, bottom = Float(rect.maxY).nextUp
        var hits: [Int] = []
        for i in 0..<ids.count
        where minX[i] <= right && maxX[i] >= left && minY[i] <= bottom && maxY[i] >= top {
            hits.append(i)
        }
        return hits
    }

    /// Mirrors `PageDocument.applying`, so indices keep matching the page.
    public mutating func apply(_ edit: PageEdit) {
        for removal in edit.removals.sorted(by: { $0.index > $1.index }) {
            precondition(ids[removal.index] == removal.stroke.id, "edit does not match this index")
            ids.remove(at: removal.index)
            minX.remove(at: removal.index)
            minY.remove(at: removal.index)
            maxX.remove(at: removal.index)
            maxY.remove(at: removal.index)
        }
        for insertion in edit.insertions.sorted(by: { $0.index < $1.index }) {
            insert(insertion.stroke, at: insertion.index)
        }
    }

    private mutating func insert(_ stroke: Stroke, at index: Int) {
        // `Stroke.bounds` covers half the nominal width. Shaped ink can be twice as wide,
        // so grow by the other half. An empty stroke gets inverted bounds and never matches.
        let grow = CGFloat(stroke.style.width / 2)
        let box = stroke.bounds?.insetBy(dx: -grow, dy: -grow)
        ids.insert(stroke.id, at: index)
        minX.insert(box.map { Float($0.minX) } ?? .infinity, at: index)
        minY.insert(box.map { Float($0.minY) } ?? .infinity, at: index)
        maxX.insert(box.map { Float($0.maxX) } ?? -.infinity, at: index)
        maxY.insert(box.map { Float($0.maxY) } ?? -.infinity, at: index)
    }
}
