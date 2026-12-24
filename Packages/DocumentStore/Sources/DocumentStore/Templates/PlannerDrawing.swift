import CoreContracts
import CoreGraphics
import Foundation

/// Undated planners. Everything scales with the shorter side of the page.
struct PlannerDrawing {
    let size: CGSize
    let pen: TemplatePen
    let unit: CGFloat
    let content: CGRect

    init(size: CGSize, pen: TemplatePen) {
        self.size = size
        self.pen = pen
        unit = min(max(min(size.width, size.height) / 595, 0.35), 1.5)
        content = CGRect(origin: .zero, size: size).insetBy(dx: 36 * unit, dy: 36 * unit)
    }

    func drawDay() {
        let days = Self.weekdays()[2]
        let circle = 20 * unit, step = 26 * unit
        let firstCircle = content.maxX - step * 6 - circle
        drawField("Date", to: firstCircle - 20 * unit)
        for (i, day) in days.enumerated() {
            let box = CGRect(x: firstCircle + CGFloat(i) * step, y: content.minY, width: circle, height: circle)
            pen.outline(box, radius: circle / 2)
            pen.label(day, at: CGPoint(x: box.midX, y: box.midY + 3.2 * unit), size: 9 * unit, .center)
        }

        let columns = split(body, columns: 2, rows: 1, gap: 22 * unit)
        let schedule = drawSection("Schedule", in: columns[0])
        let hours = 7...21
        let row = schedule.height / CGFloat(hours.count)
        for (i, hour) in hours.enumerated() {
            let y = schedule.minY + CGFloat(i + 1) * row
            pen.label(Self.hourLabel(hour), at: CGPoint(x: schedule.minX, y: y - row + 13 * unit), size: 9 * unit)
            pen.horizontal(y, from: schedule.minX, to: schedule.maxX)
        }

        let right = columns[1], gap = 18 * unit
        let priorities = right.height * 0.2, tasks = right.height * 0.42
        drawRows(in: drawSection("Priorities", in: slice(right, from: 0, height: priorities)),
                 count: 3, checkboxes: true)
        drawRows(in: drawSection("To do", in: slice(right, from: priorities + gap, height: tasks)),
                 checkboxes: true)
        let top = priorities + tasks + gap * 2
        drawRows(in: drawSection("Notes", in: slice(right, from: top, height: right.height - top)))
    }

    func drawWeek() {
        drawField("Week", to: content.midX)
        let landscape = size.width > size.height
        let cells = split(body, columns: landscape ? 4 : 2, rows: landscape ? 2 : 4, gap: 18 * unit)
        for (cell, title) in zip(cells, Self.weekdays()[0] + ["Notes"]) {
            drawRows(in: drawSection(title, in: cell))
        }
    }

    func drawMonth() {
        drawField("Month", to: content.midX)
        let hasNotes = size.height >= size.width
        let notes = hasNotes ? body.height * 0.2 : 0
        let header = 20 * unit
        let grid = CGRect(x: body.minX, y: body.minY + header, width: body.width,
                          height: body.height - header - notes - (hasNotes ? 20 * unit : 0))
        let column = grid.width / 7, row = grid.height / 6
        pen.band(CGRect(x: grid.minX, y: body.minY, width: grid.width, height: header), radius: 0)
        let labelSize = 9.5 * unit
        let names = Self.weekdays()
        let fitting = names.first { variant in
            variant.allSatisfy { pen.width(of: $0, size: labelSize, bold: true) < column * 0.9 }
        } ?? names[2]
        for (i, name) in fitting.enumerated() {
            pen.label(name, at: CGPoint(x: grid.minX + (CGFloat(i) + 0.5) * column, y: grid.minY - 6.5 * unit),
                      size: labelSize, bold: true, .center)
        }
        for i in 0...6 { pen.horizontal(grid.minY + CGFloat(i) * row, from: grid.minX, to: grid.maxX) }
        for i in 0...7 { pen.vertical(grid.minX + CGFloat(i) * column, from: body.minY, to: grid.maxY) }
        if hasNotes {
            drawRows(in: drawSection("Notes", in: slice(body, from: body.height - notes, height: notes)))
        }
    }

    // MARK: Parts

    /// Below the line at the top of the page.
    var body: CGRect {
        let header = 44 * unit
        return CGRect(x: content.minX, y: content.minY + header, width: content.width,
                      height: content.height - header)
    }

    func drawField(_ title: String, from start: CGFloat? = nil, to end: CGFloat) {
        let baseline = content.minY + 16 * unit, start = start ?? content.minX
        pen.label(title, at: CGPoint(x: start, y: baseline), size: fitting(title, 14 * unit, end - start), bold: true)
        pen.horizontal(baseline + 4 * unit, from: start, to: end, .strong)
    }

    /// `size`, or less when bold text would be wider than `width`.
    private func fitting(_ text: String, _ size: CGFloat, _ width: CGFloat) -> CGFloat {
        size * min(1, max(0, width) / max(pen.width(of: text, size: size, bold: true), 1))
    }

    /// Returns the space below the title.
    func drawSection(_ title: String, in area: CGRect) -> CGRect {
        pen.label(title, at: CGPoint(x: area.minX, y: area.minY + 10 * unit),
                  size: fitting(title, 10.5 * unit, area.width), bold: true)
        let line = 16 * unit
        pen.horizontal(area.minY + line, from: area.minX, to: area.maxX, .strong)
        return CGRect(x: area.minX, y: area.minY + line, width: area.width, height: max(0, area.height - line))
    }

    /// Evenly spaced lines. The last one is on the bottom edge.
    func drawRows(in area: CGRect, count: Int? = nil, checkboxes: Bool = false) {
        let rows = count ?? max(1, Int(area.height / (21 * unit)))
        let height = area.height / CGFloat(rows)
        let box = min(10 * unit, height * 0.6)
        for i in 0..<rows {
            let bottom = area.minY + CGFloat(i + 1) * height
            pen.horizontal(bottom, from: area.minX, to: area.maxX)
            if checkboxes {
                pen.outline(CGRect(x: area.minX + unit, y: bottom - height / 2 - box / 2, width: box, height: box),
                            radius: 2 * unit)
            }
        }
    }

    private func slice(_ area: CGRect, from top: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: area.minX, y: area.minY + top, width: area.width, height: height)
    }

    /// Row by row.
    func split(_ area: CGRect, columns: Int, rows: Int, gap: CGFloat) -> [CGRect] {
        let width = (area.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let height = (area.height - gap * CGFloat(rows - 1)) / CGFloat(rows)
        return (0..<columns * rows).map { i in
            CGRect(x: area.minX + CGFloat(i % columns) * (width + gap),
                   y: area.minY + CGFloat(i / columns) * (height + gap), width: width, height: height)
        }
    }

    // MARK: Locale

    /// Full, short and one-letter names, each starting with the calendar's first weekday.
    static func weekdays(_ calendar: Calendar = .current) -> [[String]] {
        let first = calendar.firstWeekday - 1
        return [calendar.standaloneWeekdaySymbols, calendar.shortStandaloneWeekdaySymbols,
                calendar.veryShortStandaloneWeekdaySymbols].map { Array($0[first...] + $0[..<first]) }
    }

    static func hourLabel(_ hour: Int, locale: Locale = .current, calendar: Calendar = .current) -> String {
        switch locale.hourCycle {
        case .zeroToTwentyThree, .oneToTwentyFour: "\(hour):00"
        default: "\((hour + 11) % 12 + 1) \(hour < 12 ? calendar.amSymbol : calendar.pmSymbol)"
        }
    }
}
