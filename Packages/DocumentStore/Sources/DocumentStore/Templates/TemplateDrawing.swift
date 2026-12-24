import CoreContracts
import CoreGraphics

struct TemplateDrawing {
    let size: CGSize
    let pen: TemplatePen

    func draw(_ template: PaperTemplate) {
        switch template.kind {
        case .blank: break
        case .dotted: drawDots()
        case .squared: drawSquares()
        case .ruledNarrow: drawRules(.ruled(size, spacing: WritingLines.narrowSpacing))
        case .ruledWide: drawRules(.ruled(size, spacing: WritingLines.wideSpacing))
        case .cornell: drawCornell()
        case .music: drawStaves()
        case .dailyPlanner: PlannerDrawing(size: size, pen: pen).drawDay()
        case .weeklyPlanner: PlannerDrawing(size: size, pen: pen).drawWeek()
        case .monthlyPlanner: PlannerDrawing(size: size, pen: pen).drawMonth()
        case .imported:
            guard let asset = template.asset, let natural = AssetDrawing.naturalSize(of: asset) else { return }
            let fit = min(size.width / natural.width, size.height / natural.height)
            let width = natural.width * fit, height = natural.height * fit
            AssetDrawing.draw(asset, in: CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2,
                                                width: width, height: height),
                              scale: pen.scale, context: pen.context)
        }
    }

    private func drawRules(_ lines: WritingLines) {
        for i in 0..<lines.count {
            pen.horizontal(lines.y(i), from: lines.left, to: size.width - lines.right)
        }
    }

    private func drawDots() {
        let rows = WritingLines.lattice(size.height), columns = WritingLines.lattice(size.width)
        pen.dots(x: (columns.offset, columns.count), y: (rows.offset, rows.count),
                 spacing: WritingLines.squareSpacing)
    }

    private func drawSquares() {
        let lines = WritingLines.squares(size)
        for i in 0..<lines.count { pen.horizontal(lines.y(i), from: 0, to: size.width) }
        for i in 0..<WritingLines.lattice(size.width).count {
            pen.vertical(lines.left + CGFloat(i) * lines.spacing, from: 0, to: size.height)
        }
    }

    private func drawCornell() {
        let layout = CornellLayout(size), lines = layout.lines
        let end = size.width - lines.right
        for i in 0..<lines.count {
            let isDivider = i == 0 || i == layout.summary
            pen.horizontal(lines.y(i), from: isDivider || i > layout.summary ? lines.left : layout.cueX,
                           to: end, isDivider ? .strong : .line)
        }
        pen.vertical(layout.cueX, from: lines.y(0), to: lines.y(layout.summary), .strong)
    }

    private func drawStaves() {
        let gap: CGFloat = 6, staff = gap * 4
        let margin = min(max(size.width * 0.06, 14), 48)
        let height = size.height - margin * 2
        let count = max(1, Int((height + 40) / (staff + 40)))
        let step = count > 1 ? (height - staff) / CGFloat(count - 1) : 0
        for i in 0..<count {
            let top = count > 1 ? margin + CGFloat(i) * step : (size.height - staff) / 2
            for line in 0..<5 {
                pen.horizontal(top + CGFloat(line) * gap, from: margin, to: size.width - margin, .strong)
            }
        }
    }
}
