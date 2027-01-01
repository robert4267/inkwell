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

        context.saveGState()
        let turn = Self.templateTurn(of: page, scale: scale)
        context.concatenate(turn.toPage)
        let pen = TemplatePen(paper: page.paper, rect: area.applying(turn.toPage.inverted()), scale: scale, context: context)
        TemplateDrawing(size: turn.size, pen: pen).draw(page.paper.template)
        context.restoreGState()

        let items = ItemDrawing(context: context, scale: scale, isDark: page.paper.isDark)
        for item in page.items where !hiding.contains(item.id) && extent(of: item).intersects(area) {
            items.draw(item, in: area)
        }
    }

    /// The size the template is drawn at, and where a turned page puts it.
    static func templateTurn(of page: PageDocument, scale: CGFloat) -> (size: CGSize, toPage: CGAffineTransform) {
        let width = page.size.width, height = page.size.height
        // Whole pixels keep the lines sharp.
        let right = (width * scale).rounded() / scale, bottom = (height * scale).rounded() / scale
        switch page.paper.quarterTurns {
        case 1: return (CGSize(width: height, height: width), CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: right, ty: 0))
        case 2: return (page.size, CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: right, ty: bottom))
        case 3: return (CGSize(width: height, height: width), CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: bottom))
        default: return (page.size, .identity)
        }
    }

    public func hasContent(_ page: PageDocument, hiding: Set<ItemID>) -> Bool {
        switch page.paper.template.kind {
        case .blank: break
        case .imported: if page.paper.template.asset != nil { return true }
        default: return true
        }
        return page.items.contains { !hiding.contains($0.id) }
    }

    public func extent(of item: PageItem) -> CGRect { ItemDrawing.extent(of: item) }

    /// The margins are the distances from the page edges to where writing starts and ends.
    public func lineGrid(for page: PageDocument) -> LineGrid? {
        // Lines of a turned page do not run across it the right way up.
        page.paper.quarterTurns == 0 ? templateLineGrid(page.paper.template.kind, size: page.size) : nil
    }

    /// Upright size of an image in pixels, or of a PDF page in points. Nil if unreadable.
    public static func naturalSize(of asset: PageAsset, page: Int = 1) -> CGSize? {
        AssetDrawing.naturalSize(of: asset, page: page)
    }

    /// Whether most of a PDF page or picture is dark. Slow enough to stay off the main thread.
    public static func isDark(_ asset: PageAsset, page: Int = 1) -> Bool { GoodNotesAssets.isDark(asset, page: page) }

    /// The small marker a collapsed sticky note is drawn as, in the same unrotated space as `frame`.
    public static func markerFrame(ofNoteIn frame: CGRect) -> CGRect { ItemDrawing.markerFrame(in: frame) }

    /// Centreline of a shape in unrotated page space, without arrowheads.
    public static func outline(of shape: ShapeItem, in frame: CGRect) -> CGPath {
        ShapeGeometry(shape, in: frame).outline
    }
}
