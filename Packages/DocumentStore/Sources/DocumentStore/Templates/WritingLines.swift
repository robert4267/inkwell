import CoreContracts
import CoreGraphics

/// Where the horizontal lines of ruled, Cornell, squared and dotted paper go.
struct WritingLines: Equatable {
    let first: CGFloat
    let spacing: CGFloat
    let count: Int
    let left: CGFloat
    let right: CGFloat

    func y(_ index: Int) -> CGFloat { first + CGFloat(index) * spacing }

    static let narrowSpacing: CGFloat = 18
    static let wideSpacing: CGFloat = 22.6
    /// 5 mm.
    static let squareSpacing: CGFloat = 72 / 25.4 * 5

    /// Whole rows only. What is left over is shared between the top and the bottom.
    static func ruled(_ size: CGSize, spacing: CGFloat) -> WritingLines {
        let margin = min(max(size.width * 0.06, 14), 48)
        let top = spacing * 2.5
        let space = max(0, size.height - top - spacing * 1.5)
        let rows = (space / spacing).rounded(.down)
        return WritingLines(first: top + (space - rows * spacing) / 2, spacing: spacing,
                            count: Int(rows) + 1, left: margin, right: margin)
    }

    static func squares(_ size: CGSize) -> WritingLines {
        let rows = lattice(size.height), columns = lattice(size.width)
        return WritingLines(first: rows.offset, spacing: squareSpacing, count: rows.count,
                            left: columns.offset, right: columns.offset)
    }

    /// Lines across `length`, with equal part squares at both edges that are never slivers.
    static func lattice(_ length: CGFloat) -> (offset: CGFloat, count: Int) {
        var cells = (length / squareSpacing).rounded(.down)
        var offset = (length - cells * squareSpacing) / 2
        if offset < squareSpacing / 4, cells >= 1 {
            offset += squareSpacing / 2
            cells -= 1
        }
        return (offset, Int(cells) + 1)
    }
}

/// Header line, cue column, ruled notes, and a summary across the bottom. Every line is on one grid.
struct CornellLayout {
    let lines: WritingLines
    let cueX: CGFloat
    /// Index of the line above the summary.
    let summary: Int

    init(_ size: CGSize) {
        lines = .ruled(size, spacing: WritingLines.wideSpacing)
        cueX = lines.left + (size.width - lines.left - lines.right) * 0.28
        summary = max(1, lines.count - 1 - max(3, lines.count / 5))
    }
}

func templateLineGrid(_ kind: PaperTemplate.Kind, size: CGSize) -> LineGrid? {
    let lines: WritingLines
    switch kind {
    case .ruledNarrow: lines = .ruled(size, spacing: WritingLines.narrowSpacing)
    case .ruledWide: lines = .ruled(size, spacing: WritingLines.wideSpacing)
    case .squared, .dotted: lines = .squares(size)
    case .cornell:
        let layout = CornellLayout(size)
        return LineGrid(firstLine: layout.lines.y(1), spacing: layout.lines.spacing,
                        leftMargin: layout.cueX + 8, rightMargin: layout.lines.right)
    case .blank, .music, .dailyPlanner, .weeklyPlanner, .monthlyPlanner, .imported: return nil
    }
    return LineGrid(firstLine: lines.first, spacing: lines.spacing,
                    leftMargin: lines.left, rightMargin: lines.right)
}
