import CoreGraphics

// Contracts for the rich editing tools of slices 2 and 3.

public struct LassoSettings: Equatable, Sendable, Codable {
    public enum Shape: Sendable, Codable { case freehand, rectangle }

    public struct Filter: OptionSet, Sendable, Codable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let handwriting = Filter(rawValue: 1)
        public static let highlighter = Filter(rawValue: 2)
        public static let tape = Filter(rawValue: 4)
        public static let images = Filter(rawValue: 8)
        public static let text = Filter(rawValue: 16)
        public static let shapes = Filter(rawValue: 32)
        public static let stickyNotes = Filter(rawValue: 64)
        public static let all: Filter = [.handwriting, .highlighter, .tape, .images, .text, .shapes, .stickyNotes]
    }

    public var shape: Shape
    public var filter: Filter

    public init(shape: Shape = .freehand, filter: Filter = .all) {
        self.shape = shape
        self.filter = filter
    }
}

/// What the lasso holds. Order follows the page.
public struct PageSelection: Equatable, Sendable {
    public let strokes: [StrokeID]
    public let items: [ItemID]
    /// Page-space box around everything selected.
    public let bounds: CGRect

    public init(strokes: [StrokeID], items: [ItemID], bounds: CGRect) {
        self.strokes = strokes
        self.items = items
        self.bounds = bounds
    }

    public var isEmpty: Bool { strokes.isEmpty && items.isEmpty }
}

public protocol LassoSelecting: Sendable {
    /// Selects by winding number. A stroke counts when most of it lies inside.
    func select(in page: PageDocument, path: [CGPoint], settings: LassoSettings) -> PageSelection
    /// `transform` is in page space: move, uniform or free scale, rotate. IDs are kept.
    /// Stroke widths follow the average scale.
    func transform(_ selection: PageSelection, by transform: CGAffineTransform,
                   in page: PageDocument) -> PageEdit
    func recolor(_ selection: PageSelection, to color: InkColor, in page: PageDocument) -> PageEdit
    func delete(_ selection: PageSelection, in page: PageDocument) -> PageEdit
    /// Copies get new IDs. Returns the edit and what the copies select as.
    func duplicate(_ selection: PageSelection, offset: CGVector,
                   in page: PageDocument) -> (edit: PageEdit, selection: PageSelection)
    func reorder(_ selection: PageSelection, toFront: Bool, in page: PageDocument) -> PageEdit
}

/// A tidy version of a hand-drawn shape.
public struct RecognizedShape: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case line, arrow, polygon, ellipse, arc }

    public let kind: Kind
    /// Centreline in drawing order, dense enough to draw as it is.
    public let outline: [CGPoint]
    /// Corners of lines and polygons. Empty for curves.
    public let corners: [CGPoint]
    public let isClosed: Bool

    public init(kind: Kind, outline: [CGPoint], corners: [CGPoint] = [], isClosed: Bool) {
        self.kind = kind
        self.outline = outline
        self.corners = corners
        self.isClosed = isClosed
    }
}

public protocol ShapeRecognizing: Sendable {
    /// Nil when the points look like writing.
    func recognize(_ points: [StrokePoint]) -> RecognizedShape?
    /// Rebuilds a stroke's samples along the shape with even pressure.
    func points(for shape: RecognizedShape, like original: [StrokePoint]) -> [StrokePoint]
}

public protocol ScribbleDetecting: Sendable {
    /// Strokes a fast back-and-forth scribble wants gone. Empty for normal writing.
    func targets(of scribble: Stroke, in page: PageDocument) -> [StrokeID]
    /// Typed text and shapes it wants gone. Never pictures or notes, because people write on them.
    func itemTargets(of scribble: Stroke, in page: PageDocument) -> [ItemID]
}

/// Draws everything below the ink except the plain paper colour.
/// Called from background threads. Must not touch UIKit views.
public protocol BackdropDrawing: Sendable {
    /// `context` is in page space with the origin at the top left and y pointing down.
    /// Only `rect` needs to be drawn. `scale` is pixels per page point.
    func draw(_ page: PageDocument, hiding: Set<ItemID>, in rect: CGRect, scale: CGFloat,
              context: CGContext)
    /// False when the page is only its paper colour.
    func hasContent(_ page: PageDocument, hiding: Set<ItemID>) -> Bool
    /// Page area whose appearance `item` can affect, shadows included.
    func extent(of item: PageItem) -> CGRect
    /// Nil when the template has no writing lines.
    func lineGrid(for page: PageDocument) -> LineGrid?
}

/// Ink shown away from its stored place while it is dragged, scaled or rotated.
public struct FloatingInk: Equatable, Sendable {
    public let strokes: Set<StrokeID>
    public let transform: CGAffineTransform

    public init(strokes: Set<StrokeID>, transform: CGAffineTransform) {
        self.strokes = strokes
        self.transform = transform
    }
}
