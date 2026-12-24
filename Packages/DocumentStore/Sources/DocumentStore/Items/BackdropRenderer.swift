import CoreContracts
import CoreGraphics

/// Draws paper templates and page items. Safe to call from several threads at once.
///
/// Template lines are placed on whole pixels of `scale`, so tiles must start on whole pixels too.
/// For PDF export pass a scale of 8 or more, which keeps lines within 1/16 point of their exact place.
public struct BackdropRenderer: BackdropDrawing {
    public init() {}

    public func draw(_ page: PageDocument, hiding: Set<ItemID>, in rect: CGRect, scale: CGFloat,
                     context: CGContext) {
        let area = rect.intersection(CGRect(origin: .zero, size: page.size))
        guard !area.isEmpty, scale > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: CGRect(origin: .zero, size: page.size))

        let pen = TemplatePen(paper: page.paper, rect: area, scale: scale, context: context)
        TemplateDrawing(size: page.size, pen: pen).draw(page.paper.template)

        let items = ItemDrawing(context: context, scale: scale, isDark: page.paper.isDark)
        for item in page.items where !hiding.contains(item.id) && extent(of: item).intersects(area) {
            items.draw(item, in: area)
        }
    }

    public func hasContent(_ page: PageDocument, hiding: Set<ItemID>) -> Bool {
        switch page.paper.template.kind {
        case .blank: break
        case .imported: if page.paper.template.asset != nil { return true }
        case .dotted, .squared, .ruledNarrow, .ruledWide, .cornell, .music, .dailyPlanner,
             .weeklyPlanner, .monthlyPlanner: return true
        }
        return page.items.contains { !hiding.contains($0.id) }
    }

    public func extent(of item: PageItem) -> CGRect { ItemDrawing.extent(of: item) }

    /// The margins are the distances from the page edges to where writing starts and ends.
    public func lineGrid(for page: PageDocument) -> LineGrid? {
        templateLineGrid(page.paper.template.kind, size: page.size)
    }

    /// Upright size of an image in pixels, or of a PDF's first page in points. Nil if unreadable.
    public static func naturalSize(of asset: PageAsset) -> CGSize? { AssetDrawing.naturalSize(of: asset) }

    /// The small marker a collapsed sticky note is drawn as, in the same unrotated space as `frame`.
    public static func markerFrame(ofNoteIn frame: CGRect) -> CGRect { ItemDrawing.markerFrame(in: frame) }

    /// Centreline of a shape in unrotated page space, without arrowheads.
    public static func outline(of shape: ShapeItem, in frame: CGRect) -> CGPath {
        ShapeGeometry(shape, in: frame).outline
    }
}
