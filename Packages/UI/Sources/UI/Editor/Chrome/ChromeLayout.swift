import CoreGraphics

/// What fits in the tool row. Works in slots of one button each.
struct BarLayout: Equatable, Sendable {
    static let button: CGFloat = 44
    static let gap: CGFloat = 2
    static let padding: CGFloat = 8
    /// Between the left, centre and right groups.
    static let groupGap: CGFloat = 8

    /// It is the first to go. The More menu always has it.
    let showsShare: Bool
    let showsReadOnly: Bool
    let tools: [ToolKind]
    /// Tools behind the overflow button, which also holds the accessories. Empty when all fit.
    let overflow: [ToolKind]

    init(width: CGFloat, arrangement: ToolbarArrangement, active: ToolKind) {
        // A hidden tool can still be picked by a shortcut or by pasting, and then it has to show.
        let wanted = arrangement.order.filter { !arrangement.hidden.contains($0) || $0 == active }
        let free = width - BarLayout.padding * 2 - BarLayout.groupGap * 2 + BarLayout.gap * 3
        let slots = max(0, Int(free / (BarLayout.button + BarLayout.gap)))

        // Page panel, add page, more, and accessories or overflow are always there.
        let fixed = 4
        showsShare = slots >= fixed + 2 + wanted.count
        let comfortable = slots - fixed - 1
        showsReadOnly = comfortable >= min(3, wanted.count)
        let room = max(1, showsShare ? wanted.count : showsReadOnly ? comfortable : slots - fixed)

        var shown = Array(wanted.prefix(room))
        if !shown.contains(active), wanted.contains(active) { shown[shown.count - 1] = active }
        tools = shown
        overflow = wanted.filter { !shown.contains($0) }
    }
}

/// Places the floating pills. Everything is in the coordinates of the canvas.
struct FloatingLayout: Equatable, Sendable {
    static let panelWidth: CGFloat = 264
    /// From this width on the page panel is docked and the pills make room for it.
    static let dockingWidth: CGFloat = 900
    static let margin: CGFloat = 12
    static let gap: CGFloat = 8
    static let pillHeight: CGFloat = 52
    static let undoWidth: CGFloat = 96
    /// The timer panel, as `TimerPanel` lays itself out.
    static let timerSize = CGSize(width: 264, height: 232)

    let size: CGSize
    let undoOnRight: Bool
    let isPanelDocked: Bool

    init(size: CGSize, showsPanel: Bool, undoOnRight: Bool) {
        self.size = size
        self.undoOnRight = undoOnRight
        isPanelDocked = showsPanel && size.width >= FloatingLayout.dockingWidth
    }

    /// Where pills may be.
    var area: CGRect {
        let left = (isPanelDocked ? FloatingLayout.panelWidth : 0) + FloatingLayout.margin
        return CGRect(x: left, y: FloatingLayout.margin,
                      width: max(0, size.width - left - FloatingLayout.margin),
                      height: max(FloatingLayout.pillHeight, size.height - FloatingLayout.margin * 2))
    }

    var undo: CGRect {
        CGRect(x: undoOnRight ? area.maxX - FloatingLayout.undoWidth : area.minX, y: area.minY,
               width: FloatingLayout.undoWidth, height: FloatingLayout.pillHeight)
    }

    /// `place` is where the user dragged the pill, see `place(of:)`.
    func options(contentWidth: CGFloat, place: CGPoint?) -> CGRect {
        let width = min(contentWidth, area.width)
        if let place, contentWidth <= area.width {
            return kept(CGRect(x: area.minX + place.x * area.width - width / 2,
                               y: area.minY + place.y * area.height - FloatingLayout.pillHeight / 2,
                               width: width, height: FloatingLayout.pillHeight))
        }
        var frame = CGRect(x: area.midX - width / 2, y: area.minY, width: width, height: FloatingLayout.pillHeight)
        let taken = undo.insetBy(dx: -FloatingLayout.gap, dy: 0)
        guard frame.intersects(taken) else { return frame }
        if area.width - undo.width - FloatingLayout.gap >= width {
            frame.origin.x = undoOnRight ? taken.minX - width : taken.maxX
        } else {
            frame.origin.y = undo.maxY + FloatingLayout.gap
        }
        return frame
    }

    func kept(_ frame: CGRect) -> CGRect {
        CGRect(x: max(area.minX, min(frame.minX, area.maxX - frame.width)),
               y: max(area.minY, min(frame.minY, area.maxY - frame.height)),
               width: frame.width, height: frame.height)
    }

    /// The centre as a fraction of `area`, which also makes sense in a window of another size.
    func place(of frame: CGRect) -> CGPoint {
        CGPoint(x: area.width > 0 ? (frame.midX - area.minX) / area.width : 0.5,
                y: (frame.midY - area.minY) / area.height)
    }

    /// Under the undo pill, or lower when the options are there.
    func timer(avoiding options: CGRect?) -> CGRect {
        var frame = CGRect(x: undoOnRight ? area.maxX - FloatingLayout.timerSize.width : area.minX,
                           y: undo.maxY + FloatingLayout.gap,
                           width: FloatingLayout.timerSize.width, height: FloatingLayout.timerSize.height)
        if let options, options.intersects(frame) { frame.origin.y = options.maxY + FloatingLayout.gap }
        return frame
    }
}

/// The squeeze palette: tools over the top of the outer ring, thicknesses at its bottom, colours on the inner ring.
enum PaletteLayout {
    static let innerRadius: CGFloat = 58
    static let outerRadius: CGFloat = 106
    static let radius: CGFloat = 132
    /// More quick colours would overlap on the inner ring. The first ones show.
    static let maxColors = 8

    /// Offsets from the centre, clockwise from the top.
    static func offsets(count: Int, radius: CGFloat) -> [CGSize] {
        (0..<count).map { i in
            let angle = CGFloat(i) / CGFloat(count) * 2 * .pi - .pi / 2
            return CGSize(width: cos(angle) * radius, height: sin(angle) * radius)
        }
    }

    /// Twelve places on the outer ring: up to nine tools and three thicknesses.
    private static let step = CGFloat.pi / 6

    /// From left to right, centred at the top.
    static func toolOffsets(count: Int) -> [CGSize] { arc(count: count, middle: -.pi / 2, step: step) }

    /// From left to right, centred at the bottom.
    static func widthOffsets(count: Int) -> [CGSize] { arc(count: count, middle: .pi / 2, step: -step) }

    private static func arc(count: Int, middle: CGFloat, step: CGFloat) -> [CGSize] {
        (0..<count).map { i in
            let angle = middle + (CGFloat(i) - CGFloat(count - 1) / 2) * step
            return CGSize(width: cos(angle) * outerRadius, height: sin(angle) * outerRadius)
        }
    }

    /// Keeps the whole palette in view. In a view that is too small it is centred.
    static func center(for point: CGPoint, in size: CGSize) -> CGPoint {
        func kept(_ value: CGFloat, _ length: CGFloat) -> CGFloat {
            let reach = radius + 8
            return length < reach * 2 ? length / 2 : min(max(value, reach), length - reach)
        }
        return CGPoint(x: kept(point.x, size.width), y: kept(point.y, size.height))
    }
}
