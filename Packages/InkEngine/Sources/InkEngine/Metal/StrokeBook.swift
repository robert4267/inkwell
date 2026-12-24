import CoreContracts
import simd

/// A stroke turned into GPU nodes.
struct ShapedStroke: Sendable {
    let stroke: Stroke
    /// At least two nodes, or none. A dot repeats its only node.
    let nodes: [InkNodeGPU]
    /// Page-space bounds of everything drawn: min x, min y, max x, max y.
    let box: SIMD4<Float>
    /// Largest half width.
    let reach: Float
    /// Came in together with a removal, so older tiles may still show what it replaced.
    let isReplacement: Bool

    var layer: InkLayer { stroke.style.tool.rendersUnderInk ? .under : .ink }

    init(_ stroke: Stroke, shaper: any StrokeShaping, isReplacement: Bool = false) {
        self.stroke = stroke
        self.isReplacement = isReplacement
        var nodes = shaper.nodes(for: stroke.points, style: stroke.style)
            .map { InkNodeGPU($0) }.filter(\.isFinite)
        if nodes.count == 1 { nodes.append(nodes[0]) }
        var low = SIMD2<Float>(repeating: .infinity)
        var high = SIMD2<Float>(repeating: -.infinity)
        var reach: Float = 0
        for node in nodes {
            let centre = SIMD2<Float>(node.shape.x, node.shape.y)
            let radius = SIMD2<Float>(repeating: max(node.shape.z, node.shape.w))
            low = simd_min(low, centre - radius)
            high = simd_max(high, centre + radius)
            reach = max(reach, radius.x)
        }
        self.nodes = nodes
        self.reach = reach
        box = SIMD4(low.x, low.y, high.x, high.y)
    }
}

/// The page's strokes, shaped once each. A serial names one exact version of a stroke,
/// so a tile's list of serials says precisely what it shows.
struct StrokeBook {
    private struct Slot {
        let id: StrokeID
        let serial: Int
        let box: SIMD4<Float>
        let layer: InkLayer
    }

    private var slots: [Slot] = []
    private var serials: [StrokeID: Int] = [:]
    private var strokes: [Int: ShapedStroke] = [:]
    private var nextSerial = 0
    /// Strokes lifted off the page, back to front. Finished tiles do not show them.
    private(set) var floating: [Int] = []
    private var floatingSet: Set<Int> = []

    subscript(serial: Int) -> ShapedStroke? { strokes[serial] }

    func contains(_ id: StrokeID) -> Bool { serials[id] != nil }

    /// Lifts these strokes and puts all others back. Returns the changed areas, or nil when
    /// nothing changed. A stroke edited while floating becomes a new version, which is not lifted.
    mutating func setFloating(_ ids: Set<StrokeID>) -> [SIMD4<Float>]? {
        let new = Set(ids.compactMap { serials[$0] })
        guard new != floatingSet else { return nil }
        let boxes = new.symmetricDifference(floatingSet).compactMap { strokes[$0]?.box }
        floatingSet = new
        floating = slots.map(\.serial).filter { new.contains($0) }
        return boxes
    }

    /// Lifted strokes stored in the tile's area.
    func floating(touching key: TileKey) -> [Int] {
        let box = key.box
        return floating.filter { serial in
            guard let shaped = strokes[serial] else { return false }
            return shaped.layer == key.layer && boxesTouch(shaped.box, box)
        }
    }

    private mutating func dropReplacedFloats() {
        guard floating.contains(where: { strokes[$0] == nil }) else { return }
        floating = floating.filter { strokes[$0] != nil }
        floatingSet = Set(floating)
    }

    /// Serials whose strokes may touch the tile, back to front, without the lifted ones.
    func serials(touching key: TileKey) -> [Int] {
        let box = key.box
        var result: [Int] = []
        for slot in slots where slot.layer == key.layer && boxesTouch(slot.box, box)
            && !floatingSet.contains(slot.serial) {
            result.append(slot.serial)
        }
        return result
    }

    /// Brings the book up to date. Returns the changed areas, or nil when anything may have changed.
    mutating func update(to page: PageDocument, change: PageChange,
                         shaper: any StrokeShaping) -> [SIMD4<Float>]? {
        defer { dropReplacedFloats() }
        if case .edited(let edit) = change, let boxes = apply(edit, shaper: shaper), matches(page) {
            return boxes
        }
        rebuild(from: page, shaper: shaper)
        return nil
    }

    private func matches(_ page: PageDocument) -> Bool {
        slots.count == page.strokes.count && zip(slots, page.strokes).allSatisfy { $0.id == $1.id }
    }

    private mutating func apply(_ edit: PageEdit, shaper: any StrokeShaping) -> [SIMD4<Float>]? {
        var boxes: [SIMD4<Float>] = []
        for removal in edit.removals.sorted(by: { $0.index > $1.index }) {
            guard slots.indices.contains(removal.index),
                  slots[removal.index].id == removal.stroke.id else { return nil }
            let slot = slots.remove(at: removal.index)
            strokes[slot.serial] = nil
            serials[slot.id] = nil
            boxes.append(slot.box)
        }
        let replaces = !edit.removals.isEmpty
        for insertion in edit.insertions.sorted(by: { $0.index < $1.index }) {
            guard insertion.index >= 0, insertion.index <= slots.count,
                  serials[insertion.stroke.id] == nil else { return nil }
            let slot = add(ShapedStroke(insertion.stroke, shaper: shaper, isReplacement: replaces))
            slots.insert(slot, at: insertion.index)
            boxes.append(slot.box)
        }
        return boxes
    }

    private mutating func rebuild(from page: PageDocument, shaper: any StrokeShaping) {
        let oldSerials = serials
        let oldStrokes = strokes
        slots = []
        serials = [:]
        strokes = [:]
        slots.reserveCapacity(page.strokes.count)
        for stroke in page.strokes {
            if let serial = oldSerials[stroke.id], let old = oldStrokes[serial], old.stroke == stroke {
                serials[stroke.id] = serial
                strokes[serial] = old
                slots.append(Slot(id: stroke.id, serial: serial, box: old.box, layer: old.layer))
            } else {
                slots.append(add(ShapedStroke(stroke, shaper: shaper,
                                              isReplacement: oldSerials[stroke.id] != nil)))
            }
        }
    }

    private mutating func add(_ shaped: ShapedStroke) -> Slot {
        let serial = nextSerial
        nextSerial += 1
        serials[shaped.stroke.id] = serial
        strokes[serial] = shaped
        return Slot(id: shaped.stroke.id, serial: serial, box: shaped.box, layer: shaped.layer)
    }
}
