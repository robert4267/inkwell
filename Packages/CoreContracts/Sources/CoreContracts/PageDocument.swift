import CoreGraphics

/// An immutable page snapshot. Edits produce a new value.
public struct PageDocument: Identifiable, Equatable, Sendable, Codable {
    public let id: PageID
    public let size: CGSize
    public let paper: Paper
    /// Back-to-front order. All of them lie below the ink.
    public let items: [PageItem]
    /// Back-to-front order.
    public let strokes: [Stroke]

    public init(id: PageID = PageID(), size: CGSize, paper: Paper = Paper(),
                items: [PageItem] = [], strokes: [Stroke] = []) {
        self.id = id
        self.size = size
        self.paper = paper
        self.items = items
        self.strokes = strokes
    }

    /// Returns the page after `edit`, which must have been made against this page.
    public func applying(_ edit: PageEdit) -> PageDocument {
        var result = strokes
        for r in edit.removals.sorted(by: { $0.index > $1.index }) {
            precondition(result[r.index].id == r.stroke.id, "edit does not match this page")
            result.remove(at: r.index)
        }
        for i in edit.insertions.sorted(by: { $0.index < $1.index }) {
            result.insert(i.stroke, at: i.index)
        }
        var newItems = items
        for r in edit.itemRemovals.sorted(by: { $0.index > $1.index }) {
            precondition(newItems[r.index].id == r.item.id, "edit does not match this page")
            newItems.remove(at: r.index)
        }
        for i in edit.itemInsertions.sorted(by: { $0.index < $1.index }) {
            newItems.insert(i.item, at: i.index)
        }
        return PageDocument(id: id, size: size, paper: edit.paper?.after ?? paper,
                            items: newItems, strokes: result)
    }

    /// Whether `edit` was made against a page like this one, so that `applying` it is safe.
    public func canApply(_ edit: PageEdit) -> Bool {
        func fits(_ removed: [Int], _ inserted: [Int], count: Int) -> Bool {
            guard Set(removed).count == removed.count else { return false }
            let left = count - removed.count
            return inserted.sorted().enumerated().allSatisfy { $0.element >= 0 && $0.element <= left + $0.offset }
        }
        return edit.removals.allSatisfy { strokes.indices.contains($0.index) && strokes[$0.index].id == $0.stroke.id }
            && edit.itemRemovals.allSatisfy { items.indices.contains($0.index) && items[$0.index].id == $0.item.id }
            && fits(edit.removals.map(\.index), edit.insertions.map(\.index), count: strokes.count)
            && fits(edit.itemRemovals.map(\.index), edit.itemInsertions.map(\.index), count: items.count)
    }

    /// The edit that puts `stroke` on top.
    public func appending(_ stroke: Stroke) -> PageEdit {
        PageEdit(insertions: [.init(index: strokes.count, stroke: stroke)])
    }

    /// The edit that puts `item` above the other items.
    public func appending(_ item: PageItem) -> PageEdit {
        PageEdit(itemInsertions: [.init(index: items.count, item: item)])
    }

    /// The edit that swaps in new versions of items already on the page, matched by ID.
    public func replacing(_ changed: [PageItem]) -> PageEdit {
        var removals: [PageEdit.PlacedItem] = [], insertions: [PageEdit.PlacedItem] = []
        for item in changed {
            guard let i = items.firstIndex(where: { $0.id == item.id }), items[i] != item else { continue }
            removals.append(.init(index: i, item: items[i]))
            insertions.append(.init(index: i, item: item))
        }
        return PageEdit(itemRemovals: removals, itemInsertions: insertions)
    }

    public func changingPaper(to new: Paper) -> PageEdit {
        new == paper ? PageEdit() : PageEdit(paper: .init(before: paper, after: new))
    }
}

/// A reversible delta that keeps back-to-front order.
/// A pixel-eraser split removes one stroke and inserts its pieces in the same place.
public struct PageEdit: Equatable, Sendable {
    public struct Placed: Equatable, Sendable {
        public let index: Int
        public let stroke: Stroke
        public init(index: Int, stroke: Stroke) {
            self.index = index
            self.stroke = stroke
        }
    }

    public struct PlacedItem: Equatable, Sendable {
        public let index: Int
        public let item: PageItem
        public init(index: Int, item: PageItem) {
            self.index = index
            self.item = item
        }
    }

    public struct PaperChange: Equatable, Sendable {
        public let before: Paper
        public let after: Paper
        public init(before: Paper, after: Paper) {
            self.before = before
            self.after = after
        }
    }

    /// Removal indices refer to the page before the edit, insertion indices to the page after.
    public let removals: [Placed]
    public let insertions: [Placed]
    public let itemRemovals: [PlacedItem]
    public let itemInsertions: [PlacedItem]
    public let paper: PaperChange?

    public init(removals: [Placed] = [], insertions: [Placed] = [],
                itemRemovals: [PlacedItem] = [], itemInsertions: [PlacedItem] = [],
                paper: PaperChange? = nil) {
        self.removals = removals
        self.insertions = insertions
        self.itemRemovals = itemRemovals
        self.itemInsertions = itemInsertions
        self.paper = paper
    }

    public var changesStrokes: Bool { !removals.isEmpty || !insertions.isEmpty }
    /// True when anything below the ink changed.
    public var changesBackdrop: Bool { !itemRemovals.isEmpty || !itemInsertions.isEmpty || paper != nil }
    public var isEmpty: Bool { !changesStrokes && !changesBackdrop }

    /// Applying an edit and then its inverse restores the page exactly.
    public var inverse: PageEdit {
        PageEdit(removals: insertions, insertions: removals,
                 itemRemovals: itemInsertions, itemInsertions: itemRemovals,
                 paper: paper.map { PaperChange(before: $0.after, after: $0.before) })
    }
}
