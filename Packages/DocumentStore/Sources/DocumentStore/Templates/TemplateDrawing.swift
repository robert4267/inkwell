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
        case .smallDots: drawDots(WritingLines.smallSpacing)
        case .largeDots: drawDots(WritingLines.largeSpacing)
        case .smallSquares: drawSquares(WritingLines.smallSpacing)
        case .largeSquares: drawSquares(WritingLines.largeSpacing)
        case .ruledExtraWide: drawRules(.ruled(size, spacing: WritingLines.extraWideSpacing))
        case .ruledMargin:
            let lines = WritingLines.ruled(size, spacing: WritingLines.wideSpacing)
            for i in 0..<lines.count { pen.horizontal(lines.y(i), from: 0, to: size.width) }
            pen.vertical(WritingLines.marginX(size), from: 0, to: size.height, .margin)
        case .cornellDotted, .cornellSquared: drawCornellLattice(dotted: template.kind == .cornellDotted)
        case .graphAxes: drawAxes()
        case .isometricDots: drawIsometricDots()
        case .isometricLines: drawIsometricLines()
        case .hexagons: drawHexagons()
        case .piano: drawStaves(pairs: true)
        case .guitarTab: drawStaves(lines: 6, gap: 8, name: "TAB")
        case .dailyPlanner: PlannerDrawing(size: size, pen: pen).drawDay()
        case .weeklyPlanner: PlannerDrawing(size: size, pen: pen).drawWeek()
        case .monthlyPlanner: PlannerDrawing(size: size, pen: pen).drawMonth()
        case .imported:
            let number = template.assetPage ?? 1
            guard let asset = template.asset, let natural = AssetDrawing.naturalSize(of: asset, page: number)
            else { return }
            let fit = min(size.width / natural.width, size.height / natural.height)
            let width = natural.width * fit, height = natural.height * fit
            AssetDrawing.draw(asset, page: number,
                              in: CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2,
                                         width: width, height: height),
                              scale: pen.scale, context: pen.context)
        default: PlannerDrawing(size: size, pen: pen).drawForm(template.kind)
        }
    }

    private func drawRules(_ lines: WritingLines) {
        for i in 0..<lines.count {
            pen.horizontal(lines.y(i), from: lines.left, to: size.width - lines.right)
        }
    }

    private func drawDots(_ spacing: CGFloat = WritingLines.squareSpacing) {
        let rows = WritingLines.lattice(size.height, spacing: spacing)
        let columns = WritingLines.lattice(size.width, spacing: spacing)
        pen.dots(x: (columns.offset, columns.count), y: (rows.offset, rows.count), spacing: spacing)
    }

    private func drawSquares(_ spacing: CGFloat = WritingLines.squareSpacing) {
        let lines = WritingLines.squares(size, spacing: spacing)
        for i in 0..<lines.count { pen.horizontal(lines.y(i), from: 0, to: size.width) }
        for i in 0..<WritingLines.lattice(size.width, spacing: spacing).count {
            pen.vertical(lines.left + CGFloat(i) * spacing, from: 0, to: size.height)
        }
    }

    /// Cornell with dots or squares for the notes, and open space for the summary.
    private func drawCornellLattice(dotted: Bool) {
        let layout = CornellLayout(size, spacing: WritingLines.squareSpacing), lines = layout.lines
        let end = size.width - lines.right, top = lines.y(0), bottom = lines.y(layout.summary)
        let columns = Int((end - layout.cueX) / lines.spacing)
        if dotted {
            pen.dots(x: (layout.cueX + lines.spacing, columns), y: (lines.y(1), layout.summary - 1),
                     spacing: lines.spacing)
        } else {
            for i in 1..<max(2, layout.summary) { pen.horizontal(lines.y(i), from: layout.cueX, to: end) }
            for i in 1...max(1, columns) {
                pen.vertical(layout.cueX + CGFloat(i) * lines.spacing, from: top, to: bottom)
            }
        }
        for y in [top, bottom] { pen.horizontal(y, from: lines.left, to: end, .strong) }
        pen.vertical(layout.cueX, from: top, to: bottom, .strong)
    }

    private func drawAxes() {
        let spacing = WritingLines.squareSpacing
        func half(_ length: CGFloat) -> CGFloat { max(1, ((length - spacing * 2) / spacing / 2).rounded(.down)) }
        let columns = half(size.width), rows = half(size.height)
        let area = CGRect(x: size.width / 2 - columns * spacing, y: size.height / 2 - rows * spacing,
                          width: columns * spacing * 2, height: rows * spacing * 2)
        for i in 0...Int(rows * 2) where i != Int(rows) {
            pen.horizontal(area.minY + CGFloat(i) * spacing, from: area.minX, to: area.maxX)
        }
        for i in 0...Int(columns * 2) where i != Int(columns) {
            pen.vertical(area.minX + CGFloat(i) * spacing, from: area.minY, to: area.maxY)
        }
        pen.horizontal(area.midY, from: area.minX, to: area.maxX, .strong)
        pen.vertical(area.midX, from: area.minY, to: area.maxY, .strong)
    }

    private func drawIsometricDots() {
        let spacing = WritingLines.squareSpacing, row = spacing * 3.squareRoot() / 2
        for odd in [false, true] {
            pen.dots(x: (odd ? spacing : spacing / 2, Int(size.width / spacing) + 1),
                     y: (odd ? row * 1.5 : row / 2, Int(size.height / row / 2) + 1),
                     spacing: spacing, rowSpacing: row * 2)
        }
    }

    private func drawIsometricLines() {
        let spacing = WritingLines.squareSpacing, column = spacing * 3.squareRoot() / 2
        for i in 0...Int(size.width / column) { pen.vertical(CGFloat(i) * column, from: 0, to: size.height) }
        let fall = size.width / 3.squareRoot()
        let lines = (-Int(fall / spacing) - 1...Int(size.height / spacing) + 1).flatMap { i -> [(CGPoint, CGPoint)] in
            let y = CGFloat(i) * spacing
            return [(CGPoint(x: 0, y: y), CGPoint(x: size.width, y: y + fall)),
                    (CGPoint(x: 0, y: y + fall), CGPoint(x: size.width, y: y))]
        }
        pen.segments(lines)
    }

    private func drawHexagons() {
        let side = WritingLines.squareSpacing * 0.8, width = side * 3.squareRoot()
        var lines: [(CGPoint, CGPoint)] = []
        for row in 0...Int(size.height / (side * 1.5)) + 1 {
            for column in 0...Int(size.width / width) + 1 {
                let x = (CGFloat(column) + (row.isMultiple(of: 2) ? 0 : 0.5)) * width
                let y = CGFloat(row) * side * 1.5
                // The other three sides belong to neighbours.
                let left = CGPoint(x: x - width / 2, y: y - side / 2), top = CGPoint(x: x, y: y - side)
                lines.append((CGPoint(x: left.x, y: y + side / 2), left))
                lines.append((left, top))
                lines.append((top, CGPoint(x: x + width / 2, y: left.y)))
            }
        }
        pen.segments(lines)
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

    private func drawStaves(lines: Int = 5, gap: CGFloat = 6, pairs: Bool = false, name: String? = nil) {
        let staff = gap * CGFloat(lines - 1), between: CGFloat = 30
        let system = pairs ? staff * 2 + between : staff
        let margin = min(max(size.width * 0.06, 14), 48)
        let height = size.height - margin * 2
        let count = max(1, Int((height + 40) / (system + 40)))
        let step = count > 1 ? (height - system) / CGFloat(count - 1) : 0
        for i in 0..<count {
            let top = count > 1 ? margin + CGFloat(i) * step : (size.height - system) / 2
            for start in pairs ? [top, top + staff + between] : [top] {
                for line in 0..<lines {
                    pen.horizontal(start + CGFloat(line) * gap, from: margin, to: size.width - margin, .strong)
                }
            }
            if pairs { pen.vertical(margin, from: top, to: top + system, .strong) }
            if let name {
                for (j, letter) in name.enumerated() {
                    let y = top + staff / 2 + CGFloat(j - 1) * 11 + 3.5
                    pen.label(String(letter), at: CGPoint(x: margin + 8, y: y), size: 10, bold: true, .center)
                }
            }
        }
    }
}
