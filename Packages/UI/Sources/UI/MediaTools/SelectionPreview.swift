import CoreContracts
import CoreGraphics
import DocumentStore
import InkEngine

extension SelectionFrame {
    /// Nil when nothing of the selection is left on the page.
    init?(_ selection: PageSelection, in page: PageDocument) {
        guard !selection.isEmpty, !selection.bounds.isNull else { return nil }
        guard selection.items.count == 1, let item = page.items.first(where: { $0.id == selection.items[0] })
        else {
            self.init(rect: selection.bounds)
            return
        }
        let hasInk = !selection.strokes.isEmpty
        if hasInk, !Self.isNote(item) {
            self.init(rect: selection.bounds)
            return
        }
        if let ends = ItemEditor.ends(of: item) {
            self.init(rect: item.frame, handles: [.start, .end], ends: [ends.start, ends.end])
            return
        }
        var rect = item.frame
        var handles = Set(SelectionHandle.corners + [.rotate])
        switch item.content {
        case .text:
            // Its height follows the text.
            handles.formUnion([.left, .right])
        case .image(let image):
            if let crop = CropMath.bounds(of: image.crop) { rect = CropMath.place(crop, in: item.frame) }
            handles.formUnion(SelectionHandle.sides)
        case .shape:
            handles.formUnion(SelectionHandle.sides)
        case .stickyNote(let note):
            if note.isCollapsed {
                rect = BackdropRenderer.markerFrame(ofNoteIn: item.frame)
                handles = []
            } else if !hasInk {
                handles.formUnion(SelectionHandle.sides)
            }
        }
        // The item turns around the centre of its whole frame, the outline around its own.
        let center = CGPoint(x: rect.midX, y: rect.midY).applying(item.rotationTransform)
        self.init(rect: CGRect(x: center.x - rect.width / 2, y: center.y - rect.height / 2,
                               width: rect.width, height: rect.height),
                  rotation: item.rotation, handles: handles)
    }

    private static func isNote(_ item: PageItem) -> Bool {
        if case .stickyNote = item.content { return true }
        return false
    }
}

/// What a selection looks like while it is dragged. Works on a small page that holds only the
/// elements involved, so a full page does not slow it down.
struct SelectionPreview {
    let page: PageDocument
    let selection: PageSelection
    /// Lines that are not selected but hold on to something that is.
    let followers: Set<ItemID>

    init(_ selection: PageSelection, in page: PageDocument) {
        let items = Set(selection.items), strokes = Set(selection.strokes)
        let followers = Self.followers(of: items, in: page)
        self.selection = selection
        self.followers = followers
        self.page = PageDocument(
            size: page.size, paper: page.paper,
            items: page.items.filter { items.contains($0.id) || followers.contains($0.id) },
            strokes: strokes.isEmpty ? [] : page.strokes.filter { strokes.contains($0.id) })
    }

    static func followers(of items: Set<ItemID>, in page: PageDocument) -> Set<ItemID> {
        guard !items.isEmpty else { return [] }
        var result: Set<ItemID> = []
        for item in page.items where !items.contains(item.id) {
            guard case .shape(let shape) = item.content, shape.isConnector else { continue }
            let targets = [shape.startItem, shape.endItem].compactMap { $0 }
            if targets.contains(where: { items.contains($0) }) { result.insert(item.id) }
        }
        return result
    }

    /// The same edit that ends the drag, made on the small page.
    func moved(by transform: CGAffineTransform) -> PageDocument {
        let result = page.applying(LassoTool().transform(selection, by: transform, in: page))
        guard !transform.isOnlyMove else { return result }
        return result.applying(result.replacing(Self.refitted(selection.items, in: result)))
    }

    /// Text boxes that got too low for their text after stretching or scaling.
    static func refitted(_ ids: [ItemID], in page: PageDocument) -> [PageItem] {
        let ids = Set(ids)
        return page.items.compactMap { item in
            guard ids.contains(item.id), case .text = item.content else { return nil }
            let fitted = item.fittingText(minimumHeight: item.frame.height)
            return fitted == item ? nil : fitted
        }
    }
}

extension CGAffineTransform {
    var isOnlyMove: Bool { a == 1 && b == 0 && c == 0 && d == 1 }
}
