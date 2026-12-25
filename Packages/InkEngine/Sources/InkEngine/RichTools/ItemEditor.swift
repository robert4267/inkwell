import CoreContracts
import CoreGraphics
import Foundation

/// A place on an item where a connector can hold on.
public struct ConnectorAnchor: Equatable, Sendable {
    public let item: ItemID
    /// Page space.
    public let point: CGPoint

    public init(item: ItemID, point: CGPoint) {
        self.item = item
        self.point = point
    }
}

/// Edits to one item together with everything that depends on it: connectors attached to it
/// and the ink written on a sticky note.
public enum ItemEditor {
    // MARK: Edits

    /// Swaps in a moved, resized, rotated or otherwise changed version of an item on the page.
    /// Attached connector ends follow. Ink on a sticky note keeps its place from the note's
    /// top-left corner; it is scaled only when the note keeps its proportions.
    public static func replace(_ new: PageItem, in page: PageDocument) -> PageEdit {
        guard let index = page.items.firstIndex(where: { $0.id == new.id }) else { return PageEdit() }
        let old = page.items[index]
        var rewrite = PageRewrite(page)
        rewrite.items[index] = new
        if case .stickyNote(let before) = old.content, case .stickyNote(var after) = new.content,
           before.isCollapsed != after.isCollapsed {
            if after.isCollapsed {
                let places = ink(onNotes: [old.id], of: page)
                rewrite.removedStrokes = places
                if let intoNote = ElementTransform(noteSpace(of: old).inverted()) {
                    after.ink = places.sorted().map { intoNote.apply(to: page.strokes[$0]) }
                }
            } else {
                let taken = Set(page.strokes.map(\.id))
                if let ontoPage = ElementTransform(noteSpace(of: new)) {
                    rewrite.newStrokes = before.ink.map { stroke in
                        let placed = ontoPage.apply(to: stroke)
                        // A copied note still holds the IDs of the original's ink.
                        return taken.contains(placed.id)
                            ? Stroke(style: placed.style, points: placed.points) : placed
                    }
                }
                after.ink = []
            }
            rewrite.items[index] = new.with(content: .stickyNote(after))
        }
        guard old.frame != new.frame || old.rotation != new.rotation, !ItemGeometry.isConnector(old)
        else { return rewrite.edit }

        for (i, connector) in connectors(on: page, following: [new.id: new], selected: [], transform: nil) {
            rewrite.items[i] = connector
        }
        if case .stickyNote(let before) = old.content, case .stickyNote(let after) = new.content,
           before.isCollapsed == after.isCollapsed,
           let travel = ElementTransform(noteTravel(from: old, to: new)) {
            for i in ink(onNotes: [new.id], of: page) {
                rewrite.strokes[i] = travel.apply(to: page.strokes[i])
            }
        }
        return rewrite.edit
    }

    /// Connectors that were attached stay where they are and let go. Ink on a sticky note goes with it.
    public static func delete(_ id: ItemID, in page: PageDocument) -> PageEdit {
        delete(items: [id], strokes: [], in: page)
    }

    /// Strokes that belong to a sticky note, back to front: most of their length lies on it
    /// and no other note covers them there.
    public static func strokes(onNote id: ItemID, in page: PageDocument) -> [StrokeID] {
        ink(onNotes: [id], of: page).sorted().map { page.strokes[$0].id }
    }

    // MARK: Connectors

    /// The ends of a line or arrow in page space. Nil for other items.
    public static func ends(of item: PageItem) -> (start: CGPoint, end: CGPoint)? {
        ItemGeometry.ends(of: item)
    }

    /// A line or arrow with new ends. Other items come back unchanged.
    public static func connector(_ item: PageItem, from start: CGPoint, to end: CGPoint,
                                 startItem: ItemID?, endItem: ItemID?) -> PageItem {
        guard case .shape(let shape) = item.content, shape.isConnector else { return item }
        return ItemGeometry.connector(item, shape, from: start, to: end,
                                      startItem: startItem, endItem: endItem)
    }

    /// Where connectors can attach: the middle of each side. Empty for connectors themselves.
    public static func anchors(of item: PageItem) -> [CGPoint] {
        guard !ItemGeometry.isConnector(item) else { return [] }
        var places = [CGPoint(x: 0.5, y: 0), CGPoint(x: 1, y: 0.5), CGPoint(x: 0.5, y: 1), CGPoint(x: 0, y: 0.5)]
        if case .shape(let shape) = item.content, shape.kind == .triangle {
            places[1].x = 0.75
            places[3].x = 0.25
        }
        return places.map { ItemGeometry.place($0, in: item) }
    }

    public static func nearestAnchor(to point: CGPoint, of item: PageItem) -> CGPoint? {
        anchors(of: item).min { distance($0, point) < distance($1, point) }
    }

    /// The closest anchor on the page within `reach`. The upper item wins a tie.
    public static func nearestAnchor(to point: CGPoint, in page: PageDocument, within reach: CGFloat,
                                     excluding: Set<ItemID> = []) -> ConnectorAnchor? {
        var best: ConnectorAnchor?, closest = reach
        for item in page.items where !excluding.contains(item.id) {
            guard let anchor = nearestAnchor(to: point, of: item) else { continue }
            let gap = distance(anchor, point)
            if gap <= closest {
                closest = gap
                best = ConnectorAnchor(item: item.id, point: anchor)
            }
        }
        return best
    }

    // MARK: Shared with the lasso

    static func delete(items: Set<ItemID>, strokes: Set<StrokeID>, in page: PageDocument) -> PageEdit {
        var rewrite = PageRewrite(page)
        rewrite.removedStrokes = ink(onNotes: items, of: page)
        if !strokes.isEmpty {
            // Ink of a note below, which was not chosen, stays with that note.
            let rest = PageDocument(size: page.size, items: page.items.filter { !items.contains($0.id) },
                                    strokes: page.strokes)
            let below = ink(onNotes: Set(rest.items.map(\.id)), of: rest)
            rewrite.removedStrokes.subtract(below)
            for (i, stroke) in page.strokes.enumerated() where strokes.contains(stroke.id) {
                rewrite.removedStrokes.insert(i)
            }
        }
        for (i, item) in page.items.enumerated() {
            if items.contains(item.id) {
                rewrite.removedItems.insert(i)
            } else if case .shape(let shape) = item.content, shape.isConnector {
                let start = shape.startItem.flatMap { items.contains($0) ? nil : $0 }
                let end = shape.endItem.flatMap { items.contains($0) ? nil : $0 }
                guard start != shape.startItem || end != shape.endItem else { continue }
                rewrite.items[i] = item.with(content: .shape(shape.attached(start: start, end: end)))
            }
        }
        return rewrite.edit
    }

    /// New versions of the connectors affected when `moved` items change place, by page index.
    /// `selected` connectors are moved by `transform` themselves; an end leaves its item when
    /// that item stays behind.
    static func connectors(on page: PageDocument, following moved: [ItemID: PageItem],
                           selected: Set<ItemID>, transform: ElementTransform?) -> [Int: PageItem] {
        var originals: [ItemID: PageItem] = [:]
        for item in page.items where moved[item.id] != nil { originals[item.id] = item }

        func newEnd(_ point: CGPoint, _ target: ItemID?, isSelected: Bool) -> (point: CGPoint, target: ItemID?) {
            if let target, let before = originals[target], let after = moved[target] {
                return (ItemGeometry.place(ItemGeometry.unit(point, in: before), in: after), target)
            }
            if isSelected, let transform { return (point.applying(transform.affine), nil) }
            return (point, target)
        }

        var result: [Int: PageItem] = [:]
        for (i, item) in page.items.enumerated() {
            guard case .shape(let shape) = item.content, let ends = ItemGeometry.ends(of: item) else { continue }
            let isSelected = selected.contains(item.id)
            let start = newEnd(ends.start, shape.startItem, isSelected: isSelected)
            let end = newEnd(ends.end, shape.endItem, isSelected: isSelected)
            guard start.point != ends.start || end.point != ends.end else { continue }
            var changed = shape
            if isSelected, let scale = transform?.scale, abs(scale - 1) > 1e-6 {
                changed = shape.changing(width: shape.width * scale, text: shape.text?.scaled(by: scale))
            }
            result[i] = ItemGeometry.connector(item, changed, from: start.point, to: end.point,
                                               startItem: start.target, endItem: end.target)
        }
        return result
    }

    /// Page indices of the strokes lying on any of the notes.
    static func ink(onNotes ids: Set<ItemID>, of page: PageDocument) -> Set<Int> {
        // A collapsed note carries its ink itself.
        func isNote(_ item: PageItem) -> Bool {
            if case .stickyNote(let note) = item.content { return !note.isCollapsed }
            return false
        }
        guard page.items.contains(where: { ids.contains($0.id) && isNote($0) }) else { return [] }
        let index = FlatStrokeIndex(strokes: page.strokes)
        var result: Set<Int> = [], taken: Set<Int> = []
        for note in page.items.reversed() where isNote(note) {
            guard let region = WindingRegion(ItemGeometry.outline(of: note)) else { continue }
            for i in index.candidateIndices(in: region.bounds) where !taken.contains(i) {
                guard region.insideFraction(of: page.strokes[i].points) >= 0.5 else { continue }
                taken.insert(i)
                if ids.contains(note.id) { result.insert(i) }
            }
        }
        return result
    }

    /// From a note's own space to the page.
    private static func noteSpace(of item: PageItem) -> CGAffineTransform {
        CGAffineTransform(translationX: item.frame.minX, y: item.frame.minY).concatenating(item.rotationTransform)
    }

    private static func noteTravel(from old: PageItem, to new: PageItem) -> CGAffineTransform {
        let x = new.frame.width / max(old.frame.width, 0.01)
        let y = new.frame.height / max(old.frame.height, 0.01)
        let scale = abs(x - y) <= 0.01 * max(x, y) ? x : 1
        return old.rotationTransform.inverted()
            .concatenating(CGAffineTransform(translationX: -old.frame.minX, y: -old.frame.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: new.frame.minX, y: new.frame.minY))
            .concatenating(new.rotationTransform)
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }
}

extension ShapeItem {
    func attached(start startItem: ItemID?, end endItem: ItemID?) -> ShapeItem {
        ShapeItem(kind: kind, color: color, width: width, pattern: pattern, fill: fill, text: text,
                  start: start, end: end, startItem: startItem, endItem: endItem)
    }
}
