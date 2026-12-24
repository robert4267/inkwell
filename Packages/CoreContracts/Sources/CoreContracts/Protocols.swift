import CoreGraphics
import Foundation

/// The stroke being drawn, split by how final its samples are.
public struct LiveStroke: Equatable, Sendable {
    public let id: StrokeID
    public let style: InkStyle
    /// Final samples from coalesced touches.
    public let committed: [StrokePoint]
    /// Real samples whose force or angle may still be revised.
    public let pendingEstimates: [StrokePoint]
    /// Guesses, replaced on every touch event and never stored.
    public let predicted: [StrokePoint]
    /// Increases on every touch event, so stale predictions can be dropped.
    public let generation: UInt64

    public init(id: StrokeID, style: InkStyle, committed: [StrokePoint],
                pendingEstimates: [StrokePoint], predicted: [StrokePoint],
                generation: UInt64) {
        self.id = id
        self.style = style
        self.committed = committed
        self.pendingEstimates = pendingEstimates
        self.predicted = predicted
        self.generation = generation
    }
}

/// Everything a finger or pencil can ask of the canvas. Points are in page space.
@MainActor
public protocol InkInputDelegate: AnyObject {
    /// The live stroke changed. It is already in the mailbox; schedule a frame.
    func inkInput(didUpdate stroke: LiveStroke)
    func inkInput(didFinish stroke: Stroke)
    func inkInputDidCancel(_ id: StrokeID)
    /// A late force or angle correction for a stroke that already finished.
    func inkInput(didRevise stroke: Stroke)
    /// New eraser positions since the last call. The drag ends with `.ended` or `.cancelled`.
    func inkInput(didErase path: [CGPoint], phase: InputPhase)
    /// Nil when the pencil leaves hover range.
    func inkInput(didHover preview: HoverPreview?)
    func inkInput(didRequest command: InkCommand)
    /// Path of the lasso, laser or pointer tool. `path` holds only the points since the last call.
    func inkInput(didTrace path: [CGPoint], phase: InputPhase)
    /// A short tap that drew nothing: with a pointer-like tool, or a finger with any tool.
    func inkInput(didTapAt point: CGPoint)
}

public enum InputPhase: Sendable { case began, moved, ended, cancelled }

public enum InkCommand: Equatable, Sendable {
    case undo
    case redo
    case toggleEraser
    /// Squeeze. The point is in view space, nil when the pencil was out of hover range.
    case showPalette(at: CGPoint?)
    /// A finger held still on the page. The point is in page space.
    case showPageMenu(at: CGPoint)
    case togglePerformanceHUD
    /// Shows a reference picture over the app to compare layouts.
    case toggleGhostOverlay
}

public struct HoverPreview: Equatable, Sendable {
    public let location: CGPoint
    public let altitude: Float
    public let azimuth: Float
    public let rollAngle: Float

    public init(location: CGPoint, altitude: Float, azimuth: Float, rollAngle: Float) {
        self.location = location
        self.altitude = altitude
        self.azimuth = azimuth
        self.rollAngle = rollAngle
    }
}

public enum ActiveTool: Equatable, Sendable {
    case ink(InkStyle)
    case eraser(EraserSettings)
    case lasso(LassoSettings)
    case laser
    /// Text, images, shapes and sticky notes: the editor decides what a tap or drag does.
    case pointer
    /// Reading only. Every touch scrolls or follows links.
    case readOnly
}

/// How input behaves besides the tool in hand.
public struct InputOptions: Equatable, Sendable {
    public var fingerDraws = false
    /// Holding still at the end of a stroke turns it into a clean shape.
    public var drawAndHold = true
    /// These tools always draw straight lines.
    public var straightTools: Set<InkTool> = []
    /// Ruler edge in page space. Ink that starts close to it follows it.
    public var ruler: RulerEdge?

    public init() {}
}

public struct RulerEdge: Equatable, Sendable {
    public let center: CGPoint
    /// Radians.
    public let angle: CGFloat
    /// Distance between the two drawing edges, in page points.
    public let thickness: CGFloat

    public init(center: CGPoint, angle: CGFloat, thickness: CGFloat) {
        self.center = center
        self.angle = angle
        self.thickness = thickness
    }
}

public struct EraserSettings: Equatable, Sendable, Codable {
    public enum Mode: Sendable, Codable {
        /// Cuts exactly where the eraser passes.
        case precision
        /// Cuts like precision, and drops leftover crumbs shorter than the eraser.
        case standard
        /// Removes every stroke it touches.
        case stroke
    }

    /// Which ink the eraser touches.
    public enum Target: Sendable, Codable {
        /// All ink. Tape is only removed as a whole stroke.
        case everything
        case highlighter
        case tape
    }

    public let mode: Mode
    /// Page points.
    public let radius: CGFloat
    public let target: Target
    /// Return to the previous tool after one erase.
    public let autoDeselect: Bool

    public init(mode: Mode = .standard, radius: CGFloat = 8,
                target: Target = .everything, autoDeselect: Bool = false) {
        self.mode = mode
        self.radius = radius
        self.target = target
        self.autoDeselect = autoDeselect
    }
}

/// Turns samples into drawable nodes. The renderer and the eraser share it,
/// so what you see is exactly what gets erased.
public protocol StrokeShaping: Sendable {
    /// Nodes are ordered along the stroke and close enough to join with straight capsules.
    /// While drawing, appending points may only change nodes whose `source` lies in
    /// the last three points, so settled ink never wobbles.
    func nodes(for points: [StrokePoint], style: InkStyle) -> [InkNode]
}

/// Computes what one eraser movement does to a page.
public protocol StrokeErasing: Sendable {
    /// Returns an empty edit when nothing was hit. Split pieces get new IDs.
    func erase(_ page: PageDocument, along path: [CGPoint],
               settings: EraserSettings) -> PageEdit
}

public enum PageChange: Sendable {
    case reload
    case edited(PageEdit)
}

/// Owns every Metal object. Metal types are not Sendable, so none may leave the actor.
public protocol InkRendering: Actor {
    func setPage(_ page: PageDocument, change: PageChange)
    func setTransform(_ transform: PageTransform)
    /// Strokes to show moved. They leave their stored place until this is nil again.
    func setFloating(_ ink: FloatingInk?)
    /// Items the editor is showing itself, for example while typing in them.
    func setHidden(_ items: Set<ItemID>)
}

/// Derived, throwaway lookup over one page. Never serialised or stored in undo.
public protocol StrokeSpatialIndex: Sendable {
    init(strokes: [Stroke])
    /// Broad phase: strokes whose bounds touch the rectangle.
    func candidates(in rect: CGRect) -> [StrokeID]
}

public protocol PageStoring: Sendable {
    func loadPage(_ id: PageID) async throws -> PageDocument
    func savePage(_ page: PageDocument) async throws
}

public struct SearchHit: Equatable, Sendable {
    public let page: PageID
    public let text: String
    /// Canonical page space.
    public let rect: CGRect

    public init(page: PageID, text: String, rect: CGRect) {
        self.page = page
        self.text = text
        self.rect = rect
    }
}

public protocol PageSearching: Sendable {
    func index(_ page: PageDocument) async throws
    func search(_ query: String) async throws -> [SearchHit]
}
