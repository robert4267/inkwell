import CoreContracts
import CoreGraphics

/// Turns a whole page a quarter clockwise, with its paper and everything on it.
public enum PageTurner {
    public static func turned(_ page: PageDocument) -> PageDocument {
        let lasso = LassoTool()
        let all = lasso.refreshed(PageSelection(strokes: page.strokes.map(\.id), items: page.items.map(\.id),
                                                bounds: .zero), in: page)
        let quarter = Self.quarter(height: page.size.height)
        let turned = all.isEmpty ? page : page.applying(lasso.transform(all, by: quarter, in: page))
        return PageDocument(id: page.id, size: CGSize(width: page.size.height, height: page.size.width),
                            paper: Self.turned(page.paper), items: turned.items, strokes: turned.strokes)
    }

    /// An edit of the page before it was turned, as an edit of the turned page. `height` is that of the page before.
    public static func turned(_ edit: PageEdit, height: CGFloat) -> PageEdit {
        guard let change = ElementTransform(quarter(height: height)) else { return edit }
        func turnedStroke(_ placed: PageEdit.Placed) -> PageEdit.Placed {
            PageEdit.Placed(index: placed.index, stroke: change.apply(to: placed.stroke))
        }
        func turnedItem(_ placed: PageEdit.PlacedItem) -> PageEdit.PlacedItem {
            let item = placed.item
            guard case .shape(let shape) = item.content, let ends = ItemGeometry.ends(of: item) else {
                return PageEdit.PlacedItem(index: placed.index, item: change.apply(to: item))
            }
            let line = ItemGeometry.connector(item, shape, from: ends.start.applying(change.affine),
                                              to: ends.end.applying(change.affine),
                                              startItem: shape.startItem, endItem: shape.endItem)
            return PageEdit.PlacedItem(index: placed.index, item: line)
        }
        return PageEdit(removals: edit.removals.map(turnedStroke), insertions: edit.insertions.map(turnedStroke),
                        itemRemovals: edit.itemRemovals.map(turnedItem),
                        itemInsertions: edit.itemInsertions.map(turnedItem),
                        paper: edit.paper.map {
                            PageEdit.PaperChange(before: Self.turned($0.before), after: Self.turned($0.after))
                        })
    }

    private static func quarter(height: CGFloat) -> CGAffineTransform {
        CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)
    }

    private static func turned(_ paper: Paper) -> Paper {
        Paper(color: paper.color, template: paper.template, quarterTurns: paper.quarterTurns + 1)
    }
}
