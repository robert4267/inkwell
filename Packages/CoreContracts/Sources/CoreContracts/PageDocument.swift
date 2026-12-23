import CoreGraphics

public enum PaperColor: UInt8, Sendable, Codable, CaseIterable {
    case white = 1
    case cream = 2
    case dark = 3
}

/// An immutable page snapshot. Edits produce a new value.
public struct PageDocument: Identifiable, Equatable, Sendable, Codable {
    public let id: PageID
    public let size: CGSize
    public let paper: PaperColor
    /// Back-to-front order.
    public let strokes: [Stroke]

    public init(id: PageID = PageID(), size: CGSize, paper: PaperColor = .white,
                strokes: [Stroke] = []) {
        self.id = id
        self.size = size
        self.paper = paper
        self.strokes = strokes
    }

    public func applying(_ edit: PageEdit) -> PageDocument {
        let kept = strokes.filter { !edit.removed.contains($0.id) }
        return PageDocument(id: id, size: size, paper: paper, strokes: kept + edit.added)
    }
}

/// Stroke-level delta. A pixel-eraser split removes one stroke and adds its pieces.
public struct PageEdit: Equatable, Sendable {
    public let removed: Set<StrokeID>
    public let added: [Stroke]

    public init(removed: Set<StrokeID> = [], added: [Stroke] = []) {
        self.removed = removed
        self.added = added
    }
}
