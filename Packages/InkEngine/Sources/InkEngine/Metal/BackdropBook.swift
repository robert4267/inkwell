import CoreContracts
import CoreGraphics
import simd

/// The template and items below the ink. Like strokes, every version of an item and of the paper
/// has its own serial, so a list of serials says precisely what a picture shows.
struct BackdropBook {
    private struct Slot {
        let item: PageItem
        let serial: Int
        let box: SIMD4<Float>
    }

    /// The page as the backdrop drawing sees it: without strokes.
    private(set) var page: PageDocument?
    private(set) var hidden: Set<ItemID> = []
    private(set) var paperSerial = 0
    /// The paper has something printed on it, so every part of the page needs a picture.
    private(set) var hasTemplate = false

    private var slots: [Slot] = []
    private var nextSerial = 1

    /// Serials of the visible items that may affect the box, back to front.
    func items(touching box: SIMD4<Float>) -> [Int] {
        var result: [Int] = []
        for slot in slots where boxesTouch(slot.box, box) && !hidden.contains(slot.item.id) {
            result.append(slot.serial)
        }
        return result
    }

    /// Brings the book up to date. Returns the changed areas, or nil when anything may have changed.
    mutating func update(to new: PageDocument, drawing: (any BackdropDrawing)?) -> [SIMD4<Float>]? {
        let old = page
        let samePaper = old?.id == new.id && old?.paper == new.paper && old?.size == new.size
        if samePaper, old?.items == new.items { return [] }
        page = PageDocument(id: new.id, size: new.size, paper: new.paper, items: new.items)

        if !samePaper {
            paperSerial = makeSerial()
            hasTemplate = drawing?.hasContent(
                PageDocument(id: new.id, size: new.size, paper: new.paper), hiding: []) ?? false
        }
        let boxes = drawing.map { updateItems(new.items, drawing: $0) } ?? []
        return samePaper ? boxes : nil
    }

    private mutating func updateItems(_ items: [PageItem], drawing: any BackdropDrawing) -> [SIMD4<Float>] {
        let old = slots
        let known = Dictionary(old.map { ($0.item.id, $0) }, uniquingKeysWith: { first, _ in first })
        var boxes: [SIMD4<Float>] = []
        slots = []
        for item in items {
            if let slot = known[item.id], slot.item == item {
                slots.append(slot)
                continue
            }
            let extent = drawing.extent(of: item)
            let slot = Slot(item: item, serial: makeSerial(),
                            box: SIMD4(Float(extent.minX), Float(extent.minY),
                                       Float(extent.maxX), Float(extent.maxY)))
            slots.append(slot)
            boxes.append(slot.box)
        }
        let kept = Set(slots.map(\.serial))
        let before = Set(old.map(\.serial))
        boxes += old.filter { !kept.contains($0.serial) }.map(\.box)
        // Bringing something to the front changes no item, only their order.
        let oldOrder = old.map(\.serial).filter { kept.contains($0) }
        let newOrder = slots.map(\.serial).filter { before.contains($0) }
        if oldOrder != newOrder { boxes += slots.map(\.box) }
        return boxes
    }

    /// Returns the areas of items that appeared or disappeared.
    mutating func setHidden(_ items: Set<ItemID>) -> [SIMD4<Float>] {
        let changed = items.symmetricDifference(hidden)
        hidden = items
        return slots.filter { changed.contains($0.item.id) }.map(\.box)
    }

    private mutating func makeSerial() -> Int {
        defer { nextSerial += 1 }
        return nextSerial
    }
}
