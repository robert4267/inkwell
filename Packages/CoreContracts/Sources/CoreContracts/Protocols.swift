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

/// Receives finished pencil input on the main actor.
@MainActor
public protocol InkInputDelegate: AnyObject {
    func inkInput(didUpdate stroke: LiveStroke)
    func inkInput(didFinish stroke: Stroke)
    func inkInputDidCancel(_ id: StrokeID)
}

/// Owns Metal. Implementations are actors, so encoding never blocks touch handling.
public protocol InkRendering: Actor {
    func setPage(_ page: PageDocument)
    func setLiveStroke(_ stroke: LiveStroke?)
    func setTransform(_ transform: PageTransform)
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
