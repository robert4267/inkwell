import CoreContracts
import CoreGraphics
import Foundation

public enum PageHit: Equatable, Sendable {
    case stroke(StrokeID)
    case item(ItemID)
}

/// Finds what lies under a tap.
public struct PageHitTester: Sendable {
    private let page: PageDocument
    private let index: FlatStrokeIndex

    /// `index` must be in step with `page`.
    public init(page: PageDocument, index: FlatStrokeIndex) {
        precondition(index.count == page.strokes.count, "index does not match this page")
        self.page = page
        self.index = index
    }

    public init(page: PageDocument) {
        self.init(page: page, index: FlatStrokeIndex(strokes: page.strokes))
    }

    /// Ink lies above items, and highlighter below other ink.
    public func topmost(at point: CGPoint, tolerance: CGFloat) -> PageHit? {
        let overInk = Set(InkTool.allCases.filter { !$0.rendersUnderInk })
        let id = stroke(at: point, tolerance: tolerance, tools: overInk)
            ?? stroke(at: point, tolerance: tolerance, tools: [.highlighter])
        if let id { return .stroke(id) }
        return item(at: point, tolerance: tolerance).map { PageHit.item($0) }
    }

    /// `tolerance` is the distance to the edge of the ink.
    public func stroke(at point: CGPoint, tolerance: CGFloat,
                       tools: Set<InkTool> = Set(InkTool.allCases)) -> StrokeID? {
        let box = CGRect(origin: point, size: .zero).insetBy(dx: -tolerance, dy: -tolerance)
        let place = PlaneMath.vector(point)
        for i in index.candidateIndices(in: box).reversed() {
            let stroke = page.strokes[i]
            guard tools.contains(stroke.style.tool), let first = stroke.points.first else { continue }
            let reach = Double(tolerance) + Double(stroke.style.width) / 2
            var previous = PlaneMath.vector(first)
            if PlaneMath.distance(previous, place) <= reach { return stroke.id }
            for p in stroke.points.dropFirst() {
                let next = PlaneMath.vector(p)
                if PlaneMath.distance(from: place, toSegment: previous, next) <= reach { return stroke.id }
                previous = next
            }
        }
        return nil
    }

    /// An empty shape is hit by its line first. Its inside counts only when nothing else is there.
    public func item(at point: CGPoint, tolerance: CGFloat) -> ItemID? {
        var empty: ItemID?
        for item in page.items.reversed() {
            switch Self.hit(item, at: point, tolerance: tolerance) {
            case .solid: return item.id
            case .insideEmptyShape: empty = empty ?? item.id
            case .none: continue
            }
        }
        return empty
    }

    /// Link of the topmost item at the point, whether it is a text box, a shape or a note.
    public func link(at point: CGPoint, tolerance: CGFloat) -> ItemLink? {
        guard let id = self.item(at: point, tolerance: tolerance),
              let item = page.items.first(where: { $0.id == id }) else { return nil }
        switch item.content {
        case .text(let box): return box.link
        case .shape(let shape): return shape.text?.link
        case .stickyNote(let note): return note.text.link
        case .image: return nil
        }
    }

    private enum Contact { case solid, insideEmptyShape, none }

    private static func hit(_ item: PageItem, at point: CGPoint, tolerance: CGFloat) -> Contact {
        let outline = ItemGeometry.outline(of: item).map { PlaneMath.vector($0) }
        let place = PlaneMath.vector(point)
        var reach = Double(tolerance), isEmpty = false
        if case .shape(let shape) = item.content {
            reach += Double(shape.width) / 2
            isEmpty = shape.fill == nil && (shape.text?.text ?? "").isEmpty
        }
        for (i, corner) in outline.enumerated() {
            let next = outline[(i + 1) % outline.count]
            if PlaneMath.distance(from: place, toSegment: corner, next) <= reach { return .solid }
        }
        guard !ItemGeometry.isConnector(item),
              let region = WindingRegion(outline.map { PlaneMath.cgPoint($0) }),
              region.contains(point) else { return .none }
        return isEmpty ? .insideEmptyShape : .solid
    }
}
