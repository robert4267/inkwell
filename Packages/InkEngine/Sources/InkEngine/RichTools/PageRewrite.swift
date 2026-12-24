import CoreContracts

/// Collects changes by their place on the page and turns them into one reversible edit
/// that keeps everything else in order.
struct PageRewrite {
    private let page: PageDocument
    var strokes: [Int: Stroke] = [:]
    var removedStrokes: Set<Int> = []
    var newStrokes: [Stroke] = []
    var items: [Int: PageItem] = [:]
    var removedItems: Set<Int> = []
    var newItems: [PageItem] = []

    init(_ page: PageDocument) {
        self.page = page
    }

    var edit: PageEdit {
        let ink = Self.delta(page.strokes, changed: strokes, removed: removedStrokes, added: newStrokes)
        let rest = Self.delta(page.items, changed: items, removed: removedItems, added: newItems)
        return PageEdit(removals: ink.removals.map { PageEdit.Placed(index: $0.index, stroke: $0.value) },
                        insertions: ink.insertions.map { PageEdit.Placed(index: $0.index, stroke: $0.value) },
                        itemRemovals: rest.removals.map { PageEdit.PlacedItem(index: $0.index, item: $0.value) },
                        itemInsertions: rest.insertions.map { PageEdit.PlacedItem(index: $0.index, item: $0.value) })
    }

    /// Moves the elements at `chosen` to one end without changing their order.
    static func reorder(_ page: PageDocument, strokes: Set<Int>, items: Set<Int>, toFront: Bool) -> PageEdit {
        let ink = moves(page.strokes, chosen: strokes, toFront: toFront)
        let rest = moves(page.items, chosen: items, toFront: toFront)
        return PageEdit(removals: ink.removals.map { PageEdit.Placed(index: $0.index, stroke: $0.value) },
                        insertions: ink.insertions.map { PageEdit.Placed(index: $0.index, stroke: $0.value) },
                        itemRemovals: rest.removals.map { PageEdit.PlacedItem(index: $0.index, item: $0.value) },
                        itemInsertions: rest.insertions.map { PageEdit.PlacedItem(index: $0.index, item: $0.value) })
    }

    private struct Entry<Element> {
        let index: Int
        let value: Element
    }

    private struct Delta<Element> {
        var removals: [Entry<Element>] = []
        var insertions: [Entry<Element>] = []
    }

    private static func delta<Element: Equatable>(_ old: [Element], changed: [Int: Element],
                                                  removed: Set<Int>, added: [Element]) -> Delta<Element> {
        var result = Delta<Element>()
        for i in removed.union(changed.keys).sorted() {
            if removed.contains(i) {
                result.removals.append(Entry(index: i, value: old[i]))
            } else if let new = changed[i], new != old[i] {
                let gone = result.removals.count - result.insertions.count
                result.removals.append(Entry(index: i, value: old[i]))
                result.insertions.append(Entry(index: i - gone, value: new))
            }
        }
        for (offset, value) in added.enumerated() {
            result.insertions.append(Entry(index: old.count - removed.count + offset, value: value))
        }
        return result
    }

    private static func moves<Element>(_ old: [Element], chosen: Set<Int>, toFront: Bool) -> Delta<Element> {
        let indices = chosen.sorted()
        let first = toFront ? old.count - indices.count : 0
        var result = Delta<Element>()
        // Already there.
        guard indices != Array(first..<(first + indices.count)) else { return result }
        for (offset, i) in indices.enumerated() {
            result.removals.append(Entry(index: i, value: old[i]))
            result.insertions.append(Entry(index: first + offset, value: old[i]))
        }
        return result
    }
}
