import CoreContracts
import CoreGraphics

/// The part of a page's layout the zoom window moves along.
struct ZoomWindowPage: Equatable, Sendable {
    struct Lines: Equatable, Sendable {
        /// Page y of the first line with room to write above it.
        let first: CGFloat
        let spacing: CGFloat
        /// Index of the last line, counted from `first`.
        let last: Int

        func y(_ index: Int) -> CGFloat { first + CGFloat(index) * spacing }
    }

    /// Smallest margin, as a share of the page width.
    private static let margin: CGFloat = 0.04

    let size: CGSize
    /// Nil on paper without writing lines.
    let lines: Lines?
    /// Page x where a line of writing starts and ends.
    let lineStart: CGFloat
    let lineEnd: CGFloat

    init(size: CGSize, grid: LineGrid?, template: PaperTemplate.Kind) {
        self.size = size
        let margin = size.width * Self.margin
        lineStart = max(grid?.leftMargin ?? 0, margin)
        lineEnd = max(size.width - max(grid?.rightMargin ?? 0, margin), lineStart)
        lines = grid.map { grid in
            // Squared paper has its first line so close to the edge that nothing fits above it.
            let skipped = max(0, ((grid.spacing - grid.firstLine) / grid.spacing).rounded(.up))
            let first = grid.firstLine + skipped * grid.spacing
            // Ruled paper always leaves at least one and a half rows free below its last line.
            let isRuled = [.ruledNarrow, .ruledWide, .ruledExtraWide, .ruledMargin, .cornell, .cornellDotted,
                           .cornellSquared].contains(template)
            let bottom = size.height - (isRuled ? grid.spacing * 1.5 : 0)
            let rows = ((bottom - first) / grid.spacing + 0.0001).rounded(.down)
            return Lines(first: first, spacing: grid.spacing, last: max(0, Int(rows)))
        }
    }

    init(_ page: PageDocument, drawing: some BackdropDrawing) {
        self.init(size: page.size, grid: drawing.lineGrid(for: page), template: page.paper.template.kind)
    }
}

/// Which part of the page the zoom window shows, and how it moves.
struct ZoomWindowGeometry: Equatable, Sendable {
    enum Step: Equatable, Sendable { case moved, newLine, endOfPage }

    static let zoomLevels: [CGFloat] = [2, 2.5, 3, 3.5, 4, 5, 6, 8]
    static let maximumZoom: CGFloat = 8
    static let zoneRange: ClosedRange<CGFloat> = 0.05...0.5
    /// Where the last written word ends up after an advance, as a share of the width.
    static let lead: CGFloat = 0.08
    /// Less room than this share of the width at the end of a line is not worth moving to.
    static let shortestRest: CGFloat = 0.1
    /// Where the writing line sits in the window, as a share of the height.
    private static let lineHeight: CGFloat = 0.65

    private(set) var page: ZoomWindowPage
    /// Size of the writing area in view points.
    private(set) var viewSize = CGSize.zero
    /// Width of the advance zone as a share of the window.
    private(set) var zone: CGFloat = 0.15
    private(set) var left: CGFloat = 0
    /// Line written on. Only used when the paper has lines.
    private(set) var line = 0
    private var wantedZoom: CGFloat = 3.5
    private var freeTop: CGFloat = 0

    init(page: ZoomWindowPage = ZoomWindowPage(size: CGSize(width: 595, height: 842), grid: nil, template: .blank),
         viewSize: CGSize = .zero) {
        self.page = page
        self.viewSize = viewSize
        start()
    }

    // MARK: What is shown

    var isReady: Bool { viewSize.width > 0 && viewSize.height > 0 }

    /// View points per page point. Never so small that more than the page's width shows.
    var zoom: CGFloat { max(min(wantedZoom, Self.maximumZoom), viewSize.width / page.size.width) }
    var width: CGFloat { viewSize.width / zoom }
    var height: CGFloat { viewSize.height / zoom }

    var top: CGFloat {
        guard let lines = page.lines else { return freeTop }
        return lines.y(line) - lineOffset(lines)
    }

    /// The magnified part, in page space. May reach past the bottom of the page.
    var rect: CGRect { CGRect(x: left, y: top, width: width, height: height) }
    var transform: PageTransform { PageTransform(zoom: zoom, origin: CGPoint(x: -left * zoom, y: -top * zoom)) }

    /// Page x where the advance zone begins. At the end of a line this is the page's margin.
    var zoneStart: CGFloat { isAtLineEnd ? page.lineEnd : left + (1 - zone) * width }
    var isAtLineEnd: Bool { left >= lastLeft - 0.01 }

    var canMoveLeft: Bool { left > 0.01 }
    var canMoveRight: Bool { !isAtLineEnd }
    var canMoveUp: Bool { page.lines == nil ? freeTop > 0.01 : line > 0 }
    var canMoveDown: Bool {
        guard let lines = page.lines else { return freeTop < lastTop - 0.01 }
        return line < lines.last
    }

    /// Distance from the top of the window to the writing line. Never pushes the first line's
    /// window above the page, so every step is exactly one line.
    private func lineOffset(_ lines: ZoomWindowPage.Lines) -> CGFloat {
        min(height * Self.lineHeight, lines.first)
    }

    private var lineStartLeft: CGFloat { min(max(0, page.lineStart - 0.04 * width), lastLeft) }
    /// The position whose zone begins right at the margin, as far as the page allows.
    private var lastLeft: CGFloat {
        max(0, min(page.size.width - width, page.lineEnd - (1 - zone) * width))
    }
    private var lastTop: CGFloat { max(0, page.size.height - height) }

    // MARK: Moving

    mutating func start() {
        line = 0
        freeTop = 0
        left = lineStartLeft
    }

    /// Another page starts at its first line. The same page with other paper keeps the position.
    mutating func show(_ new: ZoomWindowPage, restarts: Bool) {
        let oldTop = top
        page = new
        if restarts { start() } else { move(to: CGPoint(x: left, y: oldTop)) }
    }

    mutating func resize(to size: CGSize) {
        // A window that closes shrinks to nothing first. It opens again where it was.
        guard size != viewSize, size.width > 0, size.height > 0 else { return }
        let wasReady = isReady
        viewSize = size
        if wasReady { clamp() } else { start() }
    }

    mutating func setZoom(_ zoom: CGFloat) {
        guard zoom.isFinite, zoom > 0 else { return }
        wantedZoom = min(zoom, Self.maximumZoom)
        clamp()
    }

    /// Shows this many page points across.
    mutating func setWidth(_ width: CGFloat) {
        guard isReady else { return }
        setZoom(viewSize.width / min(max(width, viewSize.width / Self.maximumZoom), page.size.width))
    }

    mutating func setZone(_ share: CGFloat) {
        zone = min(max(share, Self.zoneRange.lowerBound), Self.zoneRange.upperBound)
    }

    /// Goes as close to a top-left corner as the page and its lines allow.
    mutating func move(to origin: CGPoint) {
        left = origin.x
        if let lines = page.lines {
            line = Int(((origin.y + lineOffset(lines) - lines.first) / lines.spacing).rounded())
        } else {
            freeTop = origin.y
        }
        clamp()
    }

    mutating func moveLeft() { left = max(0, left - width / 2) }
    mutating func moveRight() { if canMoveRight { left = min(lastLeft, left + width / 2) } }

    /// Down one line, or one window height on plain paper, and back to the left margin.
    /// Returns false at the bottom of the page.
    @discardableResult
    mutating func newLine() -> Bool {
        guard canMoveDown else { return false }
        if page.lines == nil { freeTop = min(freeTop + height, lastTop) } else { line += 1 }
        left = lineStartLeft
        return true
    }

    mutating func moveUp() {
        guard canMoveUp else { return }
        if page.lines == nil { freeTop = max(0, freeTop - height) } else { line -= 1 }
    }

    /// Moves on after writing reached `inkEnd`, a page x inside the advance zone.
    mutating func advance(past inkEnd: CGFloat) -> Step {
        let inkEnd = min(inkEnd, left + width)
        if isAtLineEnd || page.lineEnd - inkEnd < Self.shortestRest * width {
            return newLine() ? .newLine : .endOfPage
        }
        left = min(max(left, inkEnd - Self.lead * width), lastLeft)
        return .moved
    }

    private mutating func clamp() {
        left = min(max(left, 0), max(0, page.size.width - width))
        freeTop = min(max(freeTop, 0), lastTop)
        line = min(max(line, 0), page.lines?.last ?? 0)
    }
}
