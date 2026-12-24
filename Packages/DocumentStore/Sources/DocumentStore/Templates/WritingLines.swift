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
    static let extraWideSpacing: CGFloat = 32
    /// 5 mm.
    static let squareSpacing: CGFloat = 72 / 25.4 * 5
    /// 3.5 mm.
    static let smallSpacing: CGFloat = 72 / 25.4 * 3.5
    /// 8 mm.
    static let largeSpacing: CGFloat = 72 / 25.4 * 8

    /// Whole rows only. What is left over is shared between the top and the bottom.
    static func ruled(_ size: CGSize, spacing: CGFloat) -> WritingLines {
        let margin = min(max(size.width * 0.06, 14), 48)
        let top = spacing * 2.5
        let space = max(0, size.height - top - spacing * 1.5)
        let rows = (space / spacing).rounded(.down)
        return WritingLines(first: top + (space - rows * spacing) / 2, spacing: spacing,
                            count: Int(rows) + 1, left: margin, right: margin)
    }

    static func squares(_ size: CGSize, spacing: CGFloat = squareSpacing) -> WritingLines {
        let rows = lattice(size.height, spacing: spacing), columns = lattice(size.width, spacing: spacing)
        return WritingLines(first: rows.offset, spacing: spacing, count: rows.count,
                            left: columns.offset, right: columns.offset)
    }

    /// Lines across `length`, with equal part squares at both edges that are never slivers.
    static func lattice(_ length: CGFloat, spacing: CGFloat = squareSpacing) -> (offset: CGFloat, count: Int) {
        var cells = (length / spacing).rounded(.down)
        var offset = (length - cells * spacing) / 2
        if offset < spacing / 4, cells >= 1 {
            offset += spacing / 2
            cells -= 1
        }
        return (offset, Int(cells) + 1)
    }

    /// Where the red line of paper with a margin goes.
    static func marginX(_ size: CGSize) -> CGFloat { size.width * 0.16 }
}

/// Header line, cue column, ruled notes, and a summary across the bottom. Every line is on one grid.
struct CornellLayout {
    let lines: WritingLines
    let cueX: CGFloat
    /// Index of the line above the summary.
    let summary: Int

    init(_ size: CGSize, spacing: CGFloat = WritingLines.wideSpacing) {
        lines = .ruled(size, spacing: spacing)
        cueX = lines.left + (size.width - lines.left - lines.right) * 0.28
        summary = max(1, lines.count - 1 - max(3, lines.count / 5))
    }
}

func templateLineGrid(_ kind: PaperTemplate.Kind, size: CGSize) -> LineGrid? {
    let lines: WritingLines
    switch kind {
    case .ruledNarrow: lines = .ruled(size, spacing: WritingLines.narrowSpacing)
    case .ruledWide: lines = .ruled(size, spacing: WritingLines.wideSpacing)
    case .ruledExtraWide: lines = .ruled(size, spacing: WritingLines.extraWideSpacing)
    case .ruledMargin:
        let ruled = WritingLines.ruled(size, spacing: WritingLines.wideSpacing)
        return LineGrid(firstLine: ruled.first, spacing: ruled.spacing,
                        leftMargin: WritingLines.marginX(size) + 8, rightMargin: ruled.right)
    case .squared, .dotted: lines = .squares(size)
    case .smallSquares, .smallDots: lines = .squares(size, spacing: WritingLines.smallSpacing)
    case .largeSquares, .largeDots: lines = .squares(size, spacing: WritingLines.largeSpacing)
    case .cornell, .cornellDotted, .cornellSquared:
        let layout = CornellLayout(size, spacing: kind == .cornell ? WritingLines.wideSpacing
            : WritingLines.squareSpacing)
        return LineGrid(firstLine: layout.lines.y(1), spacing: layout.lines.spacing,
                        leftMargin: layout.cueX + 8, rightMargin: layout.lines.right)
    default: return nil
    }
    return LineGrid(firstLine: lines.first, spacing: lines.spacing,
                    leftMargin: lines.left, rightMargin: lines.right)
}
