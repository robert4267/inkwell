import CoreContracts
import CoreGraphics
import Foundation

/// Which neighbour of the current page a turn leads to.
public enum PageTurn: Sendable { case next, previous }

public enum PageTurnAxis: Sendable { case horizontal, vertical }

/// Where one page may sit in the view. Offsets are scroll offsets: view points from the page's
/// top-left corner to the view's.
struct ViewportGeometry: Equatable, Sendable {
    static let maximumZoom: CGFloat = 8

    var viewSize = CGSize.zero
    var pageSize = CGSize.zero
    /// Height covered at the bottom by the keyboard or the zoom window.
    var bottomInset: CGFloat = 0

    var isReady: Bool {
        viewSize.width > 0 && viewSize.height > 0 && pageSize.width > 0 && pageSize.height > 0
    }

    var fitWidthZoom: CGFloat { viewSize.width / pageSize.width }
    var fitPageZoom: CGFloat { min(fitWidthZoom, viewSize.height / pageSize.height) }
    /// Where a double tap on the whole page leads: the page's width, if that is clearly closer.
    var closerZoom: CGFloat { fitWidthZoom > fitPageZoom * 1.3 ? fitWidthZoom : fitPageZoom * 2 }
    var zoomRange: ClosedRange<CGFloat> { fitPageZoom...max(fitPageZoom, Self.maximumZoom) }

    var visibleHeight: CGFloat { max(viewSize.height - bottomInset, 1) }
    var visibleCenter: CGPoint { CGPoint(x: viewSize.width / 2, y: visibleHeight / 2) }

    func clampedZoom(_ zoom: CGFloat) -> CGFloat {
        min(max(zoom, zoomRange.lowerBound), zoomRange.upperBound)
    }

    func fitsPage(at zoom: CGFloat) -> Bool { abs(zoom / fitPageZoom - 1) < 0.001 }

    /// Margins that centre a page smaller than the view.
    func margins(at zoom: CGFloat) -> CGSize {
        CGSize(width: max(0, (viewSize.width - pageSize.width * zoom) / 2),
               height: max(0, (visibleHeight - pageSize.height * zoom) / 2))
    }

    func offsetLimits(at zoom: CGFloat) -> (low: CGPoint, high: CGPoint) {
        let margin = margins(at: zoom)
        let low = CGPoint(x: -margin.width, y: -margin.height)
        return (low, CGPoint(
            x: max(low.x, pageSize.width * zoom - viewSize.width + margin.width),
            y: max(low.y, pageSize.height * zoom - visibleHeight + margin.height)))
    }

    func clampedOffset(_ offset: CGPoint, zoom: CGFloat) -> CGPoint {
        let limits = offsetLimits(at: zoom)
        return CGPoint(x: min(max(offset.x, limits.low.x), limits.high.x),
                       y: min(max(offset.y, limits.low.y), limits.high.y))
    }

    /// How far an offset lies outside its limits. Positive past the right and bottom edges.
    func overscroll(_ offset: CGPoint, zoom: CGFloat) -> CGVector {
        let inside = clampedOffset(offset, zoom: zoom)
        return CGVector(dx: offset.x - inside.x, dy: offset.y - inside.y)
    }

    func transform(offset: CGPoint, zoom: CGFloat) -> PageTransform {
        PageTransform(zoom: zoom, origin: CGPoint(x: -offset.x, y: -offset.y))
    }

    /// The offset that puts a page point under a view point.
    func offset(placing pagePoint: CGPoint, at viewPoint: CGPoint, zoom: CGFloat) -> CGPoint {
        CGPoint(x: pagePoint.x * zoom - viewPoint.x, y: pagePoint.y * zoom - viewPoint.y)
    }

    /// The smallest scroll that shows a page rectangle. One too big to fit shows its top left.
    func offset(revealing rect: CGRect, from offset: CGPoint, zoom: CGFloat,
                margin: CGFloat) -> CGPoint {
        let box = CGRect(x: rect.minX * zoom, y: rect.minY * zoom,
                         width: rect.width * zoom, height: rect.height * zoom)
            .insetBy(dx: -margin, dy: -margin)
        let wanted = CGPoint(
            x: Self.start(showing: box.minX, box.maxX, from: offset.x, length: viewSize.width),
            y: Self.start(showing: box.minY, box.maxY, from: offset.y, length: visibleHeight))
        return clampedOffset(wanted, zoom: zoom)
    }

    private static func start(showing low: CGFloat, _ high: CGFloat, from start: CGFloat,
                              length: CGFloat) -> CGFloat {
        if low < start || high - low > length { return low }
        return max(start, high - length)
    }

    /// Where a neighbouring page comes to rest: same relative zoom, at the edge it came in by.
    func landing(on size: CGSize, turn: PageTurn, axis: PageTurnAxis, zoom: CGFloat,
                 offset: CGPoint) -> (zoom: CGFloat, offset: CGPoint) {
        var next = self
        next.pageSize = size
        let newZoom = fitsPage(at: zoom)
            ? next.fitPageZoom : next.clampedZoom(zoom / fitWidthZoom * next.fitWidthZoom)
        let limits = next.offsetLimits(at: newZoom)
        let edge = turn == .next ? limits.low : limits.high
        var wanted = offset
        switch axis {
        case .horizontal: wanted.x = edge.x
        case .vertical: wanted.y = edge.y
        }
        return (newZoom, next.clampedOffset(wanted, zoom: newZoom))
    }
}

/// When a drag past the page's edge turns the page. Distances are view points.
enum PageTurnRules {
    /// Pull needed to add a page.
    static let addDistance: CGFloat = 120
    private static let resistance: CGFloat = 0.55

    /// Only a drag that clearly runs along the turning direction starts a turn.
    static func starts(travel: CGVector, axis: PageTurnAxis) -> Bool {
        let (along, across) = axis == .horizontal ? (travel.dx, travel.dy) : (travel.dy, travel.dx)
        return abs(along) > 1.5 * abs(across)
    }

    /// Points per second. A page thrown back at this speed goes back, however far it was pulled.
    static let throwBack: CGFloat = 300

    /// `velocity` is positive when the finger was still pulling further.
    static func commits(distance: CGFloat, velocity: CGFloat, extent: CGFloat) -> Bool {
        distance > 0 && velocity > -throwBack && distance + velocity * 0.2 > extent * 0.25
    }

    /// Rubber band: follows the finger ever less, and never past `extent`.
    static func resisted(_ distance: CGFloat, extent: CGFloat) -> CGFloat {
        let pull = max(0, distance) * resistance
        return pull * extent / (extent + pull)
    }

    /// How much of the finger's speed is left at this distance.
    static func resistedShare(at distance: CGFloat, extent: CGFloat) -> CGFloat {
        let share = extent / (extent + max(0, distance) * resistance)
        return resistance * share * share
    }

    /// Finger travel behind a small rubber-banded distance.
    static func unresisted(_ shown: CGFloat, extent: CGFloat) -> CGFloat {
        let bounded = min(max(0, shown), extent * 0.9)
        return bounded * extent / (extent - bounded) / resistance
    }
}

/// Critically damped return to zero.
struct Spring: Equatable, Sendable {
    let displacement: CGFloat
    /// Units per second.
    let velocity: CGFloat
    var frequency: CGFloat = 16

    func value(at time: CGFloat) -> CGFloat {
        let t = max(0, time)
        return (displacement + (velocity + frequency * displacement) * t) * exp(-frequency * t)
    }

    func velocity(at time: CGFloat) -> CGFloat {
        let t = max(0, time)
        return (velocity - frequency * (velocity + frequency * displacement) * t) * exp(-frequency * t)
    }

    /// Passing through zero at speed does not count.
    func isAtRest(at time: CGFloat, tolerance: CGFloat) -> Bool {
        time > 0 && abs(value(at: time)) < tolerance && abs(velocity(at: time)) < tolerance * frequency
    }
}
