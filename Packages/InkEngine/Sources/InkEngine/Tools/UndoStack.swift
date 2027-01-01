import CoreContracts
import CoreGraphics

/// Undo and redo history for one page, stored as stroke deltas only.
public struct UndoStack: Sendable {
    private struct Step: Sendable {
        var edits: [PageEdit]
        var bytes: Int

        init(_ edits: [PageEdit]) {
            self.edits = edits
            bytes = edits.reduce(0) { $0 + Self.size(of: $1) }
        }

        private static func size(of edit: PageEdit) -> Int {
            let strokes = (edit.removals + edit.insertions).reduce(0) {
                $0 + MemoryLayout<PageEdit.Placed>.stride
                    + $1.stroke.points.count * MemoryLayout<StrokePoint>.stride
            }
            // Image and PDF bytes are shared with the page, so they are not counted.
            let items = edit.itemRemovals.count + edit.itemInsertions.count
            return strokes + items * MemoryLayout<PageEdit.PlacedItem>.stride
        }
    }

    private let byteLimit: Int
    private var undoSteps: [Step] = []
    private var redoSteps: [Step] = []
    /// Edits of the group being recorded, nil outside a group.
    private var openGroup: [PageEdit]?
    /// What could be redone before the group, in case the group is cancelled.
    private var redoBeforeGroup: [Step] = []

    public init(byteLimit: Int = 32 << 20) {
        self.byteLimit = byteLimit
    }

    public var canUndo: Bool { !undoSteps.isEmpty || !(openGroup ?? []).isEmpty }
    public var canRedo: Bool { !redoSteps.isEmpty }

    /// Call after applying `edit` to the page.
    public mutating func record(_ edit: PageEdit) {
        guard !edit.isEmpty else { return }
        redoSteps.removeAll()
        if openGroup != nil {
            openGroup?.append(edit)
        } else {
            push([edit])
        }
    }

    /// Edits recorded until `endGroup` become one step. An unfinished group is closed first.
    public mutating func beginGroup() {
        endGroup()
        openGroup = []
        redoBeforeGroup = redoSteps
    }

    /// Forgets the open group, as if it never happened. Returns the edits that take it back, to apply in order.
    public mutating func cancelGroup() -> [PageEdit] {
        guard let edits = openGroup else { return [] }
        openGroup = nil
        redoSteps = redoBeforeGroup
        redoBeforeGroup = []
        return edits.reversed().map(\.inverse)
    }

    public mutating func endGroup() {
        if let edits = openGroup, !edits.isEmpty { push(edits) }
        openGroup = nil
        redoBeforeGroup = []
    }

    /// Edits to apply in order. Empty when there is nothing to undo.
    public mutating func undo() -> [PageEdit] {
        endGroup()
        guard let step = undoSteps.popLast() else { return [] }
        redoSteps.append(step)
        return step.edits.reversed().map(\.inverse)
    }

    /// Edits to apply in order. Empty when there is nothing to redo.
    public mutating func redo() -> [PageEdit] {
        endGroup()
        guard let step = redoSteps.popLast() else { return [] }
        undoSteps.append(step)
        return step.edits
    }

    /// Swaps in a stroke whose pencil data was corrected after it was recorded.
    public mutating func replaceStroke(_ revised: Stroke) {
        undoSteps = undoSteps.map { Self.replacing(revised, in: $0) }
        redoSteps = redoSteps.map { Self.replacing(revised, in: $0) }
        openGroup = openGroup.map { $0.map { Self.replacing(revised, in: $0) } }
        trim()
    }

    /// Keeps the history of a page that was turned as a whole. `height` is that of the page before.
    public mutating func turnPage(height: CGFloat) {
        endGroup()
        undoSteps = undoSteps.map { Step($0.edits.map { PageTurner.turned($0, height: height) }) }
        redoSteps = redoSteps.map { Step($0.edits.map { PageTurner.turned($0, height: height) }) }
    }

    private mutating func push(_ edits: [PageEdit]) {
        undoSteps.append(Step(edits))
        trim()
    }

    private mutating func trim() {
        var total = (undoSteps + redoSteps).reduce(0) { $0 + $1.bytes }
        var dropped = 0
        while total > byteLimit, dropped < undoSteps.count - 1 {
            total -= undoSteps[dropped].bytes
            dropped += 1
        }
        undoSteps.removeFirst(dropped)
    }

    private static func replacing(_ revised: Stroke, in step: Step) -> Step {
        let isAffected = step.edits.contains { edit in
            edit.removals.contains { $0.stroke.id == revised.id }
                || edit.insertions.contains { $0.stroke.id == revised.id }
        }
        return isAffected ? Step(step.edits.map { replacing(revised, in: $0) }) : step
    }

    private static func replacing(_ revised: Stroke, in edit: PageEdit) -> PageEdit {
        func swap(_ placed: PageEdit.Placed) -> PageEdit.Placed {
            placed.stroke.id == revised.id
                ? PageEdit.Placed(index: placed.index, stroke: revised) : placed
        }
        return PageEdit(removals: edit.removals.map(swap), insertions: edit.insertions.map(swap),
                        itemRemovals: edit.itemRemovals, itemInsertions: edit.itemInsertions,
                        paper: edit.paper)
    }
}
