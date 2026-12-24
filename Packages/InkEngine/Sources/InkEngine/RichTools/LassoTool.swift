import CoreContracts
import CoreGraphics
import Foundation

public struct LassoTool: LassoSelecting {
    /// A stroke or item counts when at least this much of it lies inside.
    static let neededInside = 0.5
    /// Enough for an item whose centre lies inside. Without a minimum, circling a word written
    /// over a large picture would pick up the picture too.
    static let neededAroundCenter = 0.25

    public init() {}

    // MARK: Selecting

    /// In rectangle mode the first and last points of `path` are opposite corners.
    public func select(in page: PageDocument, path: [CGPoint], settings: LassoSettings) -> PageSelection {
        select(in: page, index: FlatStrokeIndex(strokes: page.strokes), path: path, settings: settings)
    }

    /// `index` must be in step with `page`.
    public func select(in page: PageDocument, index: FlatStrokeIndex, path: [CGPoint],
                       settings: LassoSettings) -> PageSelection {
        precondition(index.count == page.strokes.count, "index does not match this page")
        guard let region = Self.region(path, settings.shape) else {
            return PageSelection(strokes: [], items: [], bounds: .null)
        }
        var strokes: [Stroke] = []
        for i in index.candidateIndices(in: region.bounds) {
            let stroke = page.strokes[i]
            if settings.filter.contains(Self.filter(for: stroke.style.tool)),
               region.insideFraction(of: stroke.points) >= Self.neededInside {
                strokes.append(stroke)
            }
        }
        let items = page.items.filter { item in
            guard settings.filter.contains(Self.filter(for: item.content)),
                  ItemGeometry.drawnBounds(of: item).intersects(region.bounds) else { return false }
            let inside = ItemGeometry.insideFraction(of: item, in: region)
            let center = ItemGeometry.place(CGPoint(x: 0.5, y: 0.5), in: item)
            return inside >= Self.neededInside
                || (inside >= Self.neededAroundCenter && region.contains(center))
        }
        return Self.selection(strokes: strokes, items: items)
    }

    /// The same elements with bounds that fit the page as it is now, for example after a transform.
    /// Elements that are gone are left out.
    public func refreshed(_ selection: PageSelection, in page: PageDocument) -> PageSelection {
        let strokes = Set(selection.strokes), items = Set(selection.items)
        return Self.selection(strokes: strokes.isEmpty ? [] : page.strokes.filter { strokes.contains($0.id) },
                              items: page.items.filter { items.contains($0.id) })
    }

    // MARK: Editing

    public func transform(_ selection: PageSelection, by transform: CGAffineTransform,
                          in page: PageDocument) -> PageEdit {
        guard !transform.isIdentity, let change = ElementTransform(transform) else { return PageEdit() }
        let places = Places(selection, in: page)
        var rewrite = PageRewrite(page)
        for i in places.strokes { rewrite.strokes[i] = change.apply(to: page.strokes[i]) }

        var moved: [ItemID: PageItem] = [:]
        for i in places.items where !ItemGeometry.isConnector(page.items[i]) {
            let item = change.apply(to: page.items[i])
            rewrite.items[i] = item
            moved[item.id] = item
        }
        let connectors = ItemEditor.connectors(on: page, following: moved, selected: Set(selection.items),
                                               transform: change)
        for (i, item) in connectors { rewrite.items[i] = item }
        return rewrite.edit
    }

    /// Changes ink, shape lines and text. Highlighter and tape keep how see-through they are.
    public func recolor(_ selection: PageSelection, to color: InkColor, in page: PageDocument) -> PageEdit {
        let places = Places(selection, in: page, includingInkOnNotes: false)
        var rewrite = PageRewrite(page)
        for i in places.strokes {
            let stroke = page.strokes[i], tool = stroke.style.tool
            let keepsAlpha = tool == .highlighter || tool == .tape
            let new = keepsAlpha ? color.settingAlpha(stroke.style.color.alpha) : color
            rewrite.strokes[i] = Stroke(id: stroke.id, style: stroke.style.changing(color: new), points: stroke.points)
        }
        for i in places.items {
            let item = page.items[i]
            switch item.content {
            case .image:
                continue
            case .text(let box):
                rewrite.items[i] = item.with(content: .text(box.recolored(color)))
            case .shape(let shape):
                let text = shape.text?.recolored(color)
                rewrite.items[i] = item.with(content: .shape(shape.changing(color: color, text: text)))
            case .stickyNote(let note):
                let new = StickyNote(color: note.color, text: note.text.recolored(color),
                                     isCollapsed: note.isCollapsed, ink: note.ink)
                rewrite.items[i] = item.with(content: .stickyNote(new))
            }
        }
        return rewrite.edit
    }

    public func delete(_ selection: PageSelection, in page: PageDocument) -> PageEdit {
        ItemEditor.delete(items: Set(selection.items), strokes: Set(selection.strokes), in: page)
    }

    public func duplicate(_ selection: PageSelection, offset: CGVector,
                          in page: PageDocument) -> (edit: PageEdit, selection: PageSelection) {
        let move = CGAffineTransform(translationX: offset.dx, y: offset.dy)
        let places = Places(selection, in: page)
        guard let change = ElementTransform(move) else {
            return (PageEdit(), PageSelection(strokes: [], items: [], bounds: .null))
        }
        var rewrite = PageRewrite(page)
        rewrite.newStrokes = places.strokes.sorted().map { i in
            let copy = change.apply(to: page.strokes[i])
            return Stroke(style: copy.style, points: copy.points)
        }
        let originals = places.items.sorted().map { page.items[$0] }
        var copies: [ItemID: ItemID] = [:]
        for item in originals { copies[item.id] = ItemID() }
        rewrite.newItems = originals.map { item in
            var content = item.content
            if case .shape(let shape) = content, shape.isConnector {
                content = .shape(shape.attached(start: shape.startItem.flatMap { copies[$0] },
                                                end: shape.endItem.flatMap { copies[$0] }))
            }
            return PageItem(id: copies[item.id] ?? ItemID(),
                            frame: item.frame.offsetBy(dx: offset.dx, dy: offset.dy),
                            rotation: item.rotation, content: content)
        }
        return (rewrite.edit, Self.selection(strokes: rewrite.newStrokes, items: rewrite.newItems))
    }

    public func reorder(_ selection: PageSelection, toFront: Bool, in page: PageDocument) -> PageEdit {
        let places = Places(selection, in: page, includingInkOnNotes: false)
        return PageRewrite.reorder(page, strokes: places.strokes, items: places.items, toFront: toFront)
    }

    // MARK: Helpers

    /// Page indices of a selection.
    private struct Places {
        var strokes: Set<Int> = []
        var items: Set<Int> = []

        init(_ selection: PageSelection, in page: PageDocument, includingInkOnNotes: Bool = true) {
            let strokeIDs = Set(selection.strokes), itemIDs = Set(selection.items)
            if !strokeIDs.isEmpty {
                for (i, stroke) in page.strokes.enumerated() where strokeIDs.contains(stroke.id) {
                    strokes.insert(i)
                }
            }
            guard !itemIDs.isEmpty else { return }
            for (i, item) in page.items.enumerated() where itemIDs.contains(item.id) { items.insert(i) }
            if includingInkOnNotes { strokes.formUnion(ItemEditor.ink(onNotes: itemIDs, of: page)) }
        }
    }

    private static func region(_ path: [CGPoint], _ shape: LassoSettings.Shape) -> WindingRegion? {
        switch shape {
        case .freehand:
            return WindingRegion(path)
        case .rectangle:
            guard let a = path.first, let b = path.last else { return nil }
            return WindingRegion([a, CGPoint(x: b.x, y: a.y), b, CGPoint(x: a.x, y: b.y)])
        }
    }

    private static func selection(strokes: [Stroke], items: [PageItem]) -> PageSelection {
        var bounds = CGRect.null
        for stroke in strokes { bounds = bounds.union(stroke.bounds ?? .null) }
        for item in items { bounds = bounds.union(ItemGeometry.drawnBounds(of: item)) }
        return PageSelection(strokes: strokes.map(\.id), items: items.map(\.id), bounds: bounds)
    }

    private static func filter(for tool: InkTool) -> LassoSettings.Filter {
        switch tool {
        case .fountainPen, .ballPen, .brushPen, .pencil: .handwriting
        case .highlighter: .highlighter
        case .tape: .tape
        }
    }

    private static func filter(for content: PageItem.Content) -> LassoSettings.Filter {
        switch content {
        case .text: .text
        case .image: .images
        case .shape: .shapes
        case .stickyNote: .stickyNotes
        }
    }
}

extension InkColor {
    func settingAlpha(_ alpha: Float) -> InkColor { InkColor(red: red, green: green, blue: blue, alpha: alpha) }
}
