import CoreGraphics

/// Converts between canonical page space (points, top-left origin, zoom-independent)
/// and view space. Strokes are only ever stored in page space.
public struct PageTransform: Equatable, Sendable {
    /// View points per page point. 1 means 100%.
    public let zoom: CGFloat
    /// Where the page's top-left corner sits in the view.
    public let origin: CGPoint

    public init(zoom: CGFloat, origin: CGPoint) {
        precondition(zoom > 0 && zoom.isFinite, "zoom must be positive and finite")
        self.zoom = zoom
        self.origin = origin
    }

    public static let identity = PageTransform(zoom: 1, origin: .zero)

    public func toView(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x * zoom + origin.x, y: p.y * zoom + origin.y)
    }

    public func toPage(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - origin.x) / zoom, y: (p.y - origin.y) / zoom)
    }

    public func toView(_ r: CGRect) -> CGRect {
        CGRect(origin: toView(r.origin),
               size: CGSize(width: r.width * zoom, height: r.height * zoom))
    }

    public func toPage(_ r: CGRect) -> CGRect {
        CGRect(origin: toPage(r.origin),
               size: CGSize(width: r.width / zoom, height: r.height / zoom))
    }
}
