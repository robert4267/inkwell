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

    /// Returns the page after `edit`, which must have been made against this page.
    public func applying(_ edit: PageEdit) -> PageDocument {
        var result = strokes
        for r in edit.removals.sorted(by: { $0.index > $1.index }) {
            precondition(result[r.index].id == r.stroke.id, "edit does not match this page")
            result.remove(at: r.index)
        }
        for i in edit.insertions.sorted(by: { $0.index < $1.index }) {
            result.insert(i.stroke, at: i.index)
        }
        return PageDocument(id: id, size: size, paper: paper, strokes: result)
    }

    /// The edit that puts `stroke` on top.
    public func appending(_ stroke: Stroke) -> PageEdit {
        PageEdit(insertions: [.init(index: strokes.count, stroke: stroke)])
    }
}

/// A reversible stroke-level delta that keeps back-to-front order.
/// A pixel-eraser split removes one stroke and inserts its pieces in the same place.
public struct PageEdit: Equatable, Sendable {
    public struct Placed: Equatable, Sendable {
        public let index: Int
        public let stroke: Stroke
        public init(index: Int, stroke: Stroke) {
            self.index = index
            self.stroke = stroke
        }
    }

    /// Indices refer to the page before the edit.
    public let removals: [Placed]
    /// Indices refer to the page after the edit.
    public let insertions: [Placed]

    public init(removals: [Placed] = [], insertions: [Placed] = []) {
        self.removals = removals
        self.insertions = insertions
    }

    public var isEmpty: Bool { removals.isEmpty && insertions.isEmpty }
    /// Applying an edit and then its inverse restores the page exactly.
    public var inverse: PageEdit { PageEdit(removals: insertions, insertions: removals) }
}
