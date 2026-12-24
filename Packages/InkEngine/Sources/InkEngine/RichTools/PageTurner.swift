import CoreContracts
import CoreGraphics

/// Turns a whole page a quarter clockwise, with its paper and everything on it.
public enum PageTurner {
    public static func turned(_ page: PageDocument) -> PageDocument {
        let lasso = LassoTool()
        let all = lasso.refreshed(PageSelection(strokes: page.strokes.map(\.id), items: page.items.map(\.id),
                                                bounds: .zero), in: page)
        let quarter = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: page.size.height, ty: 0)
        let turned = all.isEmpty ? page : page.applying(lasso.transform(all, by: quarter, in: page))
        return PageDocument(id: page.id, size: CGSize(width: page.size.height, height: page.size.width),
                            paper: Paper(color: page.paper.color, template: page.paper.template,
                                         quarterTurns: page.paper.quarterTurns + 1),
                            items: turned.items, strokes: turned.strokes)
    }
}
