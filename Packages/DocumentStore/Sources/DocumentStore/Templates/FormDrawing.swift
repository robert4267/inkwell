import CoreContracts
import CoreGraphics
import Foundation

/// Ready-made pages for studying, planning, work and everyday life.
extension PlannerDrawing {
    private var isLandscape: Bool { size.width > size.height }

    func drawForm(_ kind: PaperTemplate.Kind) {
        switch kind {
        case .twoColumns, .linesAndSketch, .storyboard, .handwriting, .meetingNotes: drawWriting(kind)
        case .mindMap, .lectureNotes, .essayPlan, .vocabulary, .labReport, .readingNotes, .assignments, .semester,
             .courseInfo, .grades, .focusSessions, .flashcards, .caseNotes, .clinicalNotes: drawStudy(kind)
        case .yearPlanner, .timetable, .todoList, .projectPlan, .examPlan, .hourlyWeek, .checklistWeek,
             .yearCalendar, .quarterGoals, .focusDay, .priorityMatrix, .brainDump: drawPlan(kind)
        case .swot, .decision, .taskBoard, .projectTimeline: drawWork(kind)
        case .habitTracker, .moodTracker, .journal, .budget, .workoutLog, .mealPlan, .recipe, .travelPlan,
             .readingLog, .sleepTracker, .shoppingList, .selfCare, .dailyReflection: drawLife(kind)
        case .songLyrics: drawLyrics()
        default: assertionFailure("\(kind) is not a form")
        }
    }

    // MARK: Writing

    private func drawWriting(_ kind: PaperTemplate.Kind) {
        switch kind {
        case .twoColumns:
            for column in split(content, columns: 2, rows: 1, gap: 28 * unit) { drawRows(in: column) }
            pen.vertical(content.midX, from: content.minY, to: content.maxY, .strong)
        case .linesAndSketch:
            let parts = stack(content, [0.46, 0.54])
            pen.outline(parts[0], radius: 4 * unit)
            drawRows(in: parts[1])
        case .storyboard:
            for cell in split(content, columns: isLandscape ? 3 : 2, rows: isLandscape ? 2 : 3, gap: 20 * unit) {
                let parts = stack(cell, [0.7, 0.3], gap: 0)
                pen.outline(parts[0], radius: 4 * unit)
                drawRows(in: parts[1], count: 2)
            }
        case .handwriting:
            let count = max(1, Int(content.height / (76 * unit)))
            for row in split(content, columns: 1, rows: count, gap: 34 * unit) {
                pen.horizontal(row.minY, from: row.minX, to: row.maxX, .strong)
                pen.horizontal(row.midY, from: row.minX, to: row.maxX)
                pen.horizontal(row.maxY, from: row.minX, to: row.maxX, .strong)
            }
        default:
            drawHeader("Meeting", "Date")
            let parts = stack(body, [0.17, 0.5, 0.33])
            drawNotes("People", in: parts[0])
            drawNotes("Notes", in: parts[1])
            drawChecks("Next steps", in: parts[2])
        }
    }

    private func drawLyrics() {
        drawHeader("Song")
        let count = max(1, Int(body.height / (48 * unit)))
        let height = body.height / CGFloat(count)
        for i in 0..<count {
            let bottom = body.minY + CGFloat(i + 1) * height
            pen.horizontal(bottom - height * 0.5, from: body.minX, to: body.maxX)
            pen.horizontal(bottom, from: body.minX, to: body.maxX, .strong)
        }
    }

    // MARK: Study

    private func drawStudy(_ kind: PaperTemplate.Kind) {
        switch kind {
        case .mindMap: drawMindMap()
        case .lectureNotes:
            drawHeader("Lecture", "Date")
            let parts = stack(body, [0.78, 0.22])
            let upper = columns(parts[0], [0.67, 0.33])
            drawNotes("Notes", in: upper[0])
            drawNotes("Keywords", in: upper[1])
            drawNotes("Summary", in: parts[1])
        case .essayPlan:
            drawHeader("Question")
            drawList(["Introduction", "Point 1", "Point 2", "Point 3", "Conclusion"])
        case .vocabulary:
            drawHeader("Topic")
            drawTable(in: body, ["Word", "Meaning", "Example"], [1, 1, 1])
        case .labReport:
            drawHeader("Experiment", "Date")
            let parts = stack(body, [0.16, 0.32, 0.34, 0.18])
            drawNotes("Goal", in: parts[0])
            drawPair("Method", "Materials", in: parts[1])
            drawTable(in: drawSection("Results", in: parts[2]), Array(repeating: "", count: 5), [1, 1, 1, 1, 1])
            drawNotes("Conclusion", in: parts[3])
        case .readingNotes:
            drawHeader("Book", "Pages")
            let parts = stack(body, [0.36, 0.3, 0.34])
            for (part, title) in zip(parts, ["Main ideas", "Quotes", "My thoughts"]) { drawNotes(title, in: part) }
        case .assignments:
            drawHeader("Assignments")
            for row in drawTable(in: body, ["Subject", "Task", "Due", "Done"], [28, 38, 20, 14]) {
                drawCheck(in: row[3])
            }
        case .semester:
            drawHeader("Semester")
            let parts = stack(body, [0.33, 0.42, 0.25])
            drawPair("Courses", "Important dates", in: parts[0])
            let weeks = drawSection("Weeks", in: parts[1])
            drawGrid(in: weeks, columns: 6, rows: 3)
            for (i, cell) in split(weeks, columns: 6, rows: 3, gap: 0).enumerated() {
                drawCaption("\(i + 1)", in: cell)
            }
            drawNotes("Goals", in: parts[2])
        case .courseInfo:
            drawHeader("Course")
            let parts = stack(body, [0.27, 0.33, 0.4])
            drawPair("Teacher", "Times and rooms", in: parts[0])
            drawNotes("Topics", in: parts[1])
            drawPair("Books", "Exams", in: parts[2])
        case .grades:
            drawHeader("Grades")
            let parts = stack(body, [0.92, 0.08], gap: 6 * unit)
            drawTable(in: parts[0], ["Subject", "Test", "Weight", "Grade"], [36, 26, 19, 19])
            let end = columns(parts[1], [0.55, 0.45])[1]
            pen.label("Average", at: CGPoint(x: end.minX, y: end.maxY - 5 * unit), size: 10.5 * unit, bold: true)
            pen.horizontal(end.maxY, from: end.minX, to: end.maxX, .strong)
        case .focusSessions:
            drawHeader("Date", "25 min + 5 min break")
            for row in split(body, columns: 1, rows: isLandscape ? 4 : 6, gap: 18 * unit) {
                let parts = columns(row, [0.68, 0.32])
                drawNotes("Task", in: parts[0])
                for cell in split(parts[1], columns: 4, rows: 1, gap: 0) { drawCircle(in: cell, 20 * unit) }
            }
        case .flashcards:
            let cards = split(content, columns: isLandscape ? 4 : 2, rows: isLandscape ? 2 : 4, gap: 12 * unit)
            for (i, card) in cards.enumerated() {
                pen.outline(card, radius: 8 * unit)
                drawCaption(i.isMultiple(of: 2) ? "Question" : "Answer", in: card)
            }
        case .caseNotes:
            drawHeader("Case", "Court")
            drawList(["Facts", "Question", "Decision", "Reasoning", "What it means"])
        default:
            drawHeader("Placement", "Date")
            let parts = stack(body, [0.34, 0.33, 0.33])
            drawPair("What I saw", "Skills practised", in: parts[0])
            drawNotes("What I learned", in: parts[1])
            drawChecks("Look up later", in: parts[2])
        }
    }

    private func drawMindMap() {
        let center = CGPoint(x: content.midX, y: content.midY)
        func oval(_ middle: CGPoint, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            CGRect(x: middle.x - width / 2, y: middle.y - height / 2, width: width, height: height)
        }
        /// Distance from the middle of an oval to its edge, along a direction.
        func reach(_ dx: CGFloat, _ dy: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGFloat {
            1 / hypot(dx / (width / 2), dy / (height / 2))
        }
        let main = CGSize(width: content.width * 0.34, height: content.height * 0.14)
        let node = CGSize(width: content.width * 0.24, height: content.height * 0.1)
        pen.oval(oval(center, main.width, main.height), .strong)
        var lines: [(CGPoint, CGPoint)] = []
        let places: [(CGFloat, CGFloat)] = [(0.15, 0.2), (0.85, 0.2), (0.13, 0.5), (0.87, 0.5), (0.15, 0.8), (0.85, 0.8)]
        for (x, y) in places {
            let middle = CGPoint(x: content.minX + content.width * x, y: content.minY + content.height * y)
            pen.oval(oval(middle, node.width, node.height), .line)
            let dx = middle.x - center.x, dy = middle.y - center.y
            let from = reach(dx, dy, main.width, main.height), to = 1 - reach(dx, dy, node.width, node.height)
            lines.append((CGPoint(x: center.x + dx * from, y: center.y + dy * from),
                          CGPoint(x: center.x + dx * to, y: center.y + dy * to)))
        }
        pen.segments(lines)
    }

    // MARK: Planners

    private func drawPlan(_ kind: PaperTemplate.Kind) {
        switch kind {
        case .yearPlanner, .yearCalendar:
            drawHeader("Year")
            let cells = split(body, columns: isLandscape ? 4 : 3, rows: isLandscape ? 3 : 4, gap: 16 * unit)
            for (cell, month) in zip(cells, Calendar.current.shortStandaloneMonthSymbols) {
                if kind == .yearPlanner {
                    drawNotes(month, in: cell)
                } else {
                    drawGrid(in: drawSection(month, in: cell), columns: 7, rows: 6)
                }
            }
        case .timetable:
            drawHeader("Timetable")
            let days = Array(Calendar.current.shortStandaloneWeekdaySymbols[1...5])
            drawTable(in: body, [""] + days, [0.7, 1, 1, 1, 1, 1], leading: (8...17).map { Self.hourLabel($0) })
        case .hourlyWeek:
            drawHeader("Week")
            drawTable(in: body, [""] + Self.weekdays()[1], [0.9, 1, 1, 1, 1, 1, 1, 1],
                      leading: (7...21).map { Self.hourLabel($0) })
        case .todoList:
            drawHeader("To do", "Date")
            drawRows(in: body, checkboxes: true)
        case .projectPlan:
            drawHeader("Project")
            let parts = stack(body, [0.17, 0.52, 0.31])
            drawNotes("Goal", in: parts[0])
            let steps = columns(parts[1], [0.7, 0.3])
            drawChecks("Steps", in: steps[0])
            drawNotes("By when", in: steps[1])
            drawNotes("Notes", in: parts[2])
        case .examPlan:
            drawHeader("Exams")
            let parts = stack(body, [0.58, 0.42])
            for row in drawTable(in: parts[0], ["Subject", "Date", "Topics", "Ready"], [28, 20, 38, 14]) {
                drawCheck(in: row[3])
            }
            drawChecks("This week", in: parts[1])
        case .checklistWeek:
            drawHeader("Week")
            let cells = split(body, columns: isLandscape ? 4 : 2, rows: isLandscape ? 2 : 4, gap: 18 * unit)
            for (cell, title) in zip(cells, Self.weekdays()[0] + ["Next week"]) { drawChecks(title, in: cell) }
        case .quarterGoals:
            drawHeader("Quarter")
            let parts = stack(body, [0.17, 0.5, 0.33])
            drawNotes("Main goal", in: parts[0])
            for (i, part) in split(parts[1], columns: 3, rows: 1, gap: 18 * unit).enumerated() {
                drawChecks("Month \(i + 1)", in: part)
            }
            drawNotes("How it went", in: parts[2])
        case .focusDay:
            drawHeader("Today")
            let parts = stack(body, [0.54, 0.26, 0.2])
            for (i, box) in split(parts[0], columns: 1, rows: 3, gap: 12 * unit).enumerated() {
                pen.outline(box, radius: 6 * unit)
                pen.label("\(i + 1)", at: CGPoint(x: box.minX + 12 * unit, y: box.midY + 7 * unit),
                          size: 20 * unit, bold: true)
            }
            drawChecks("If there is time", in: parts[1])
            drawNotes("Not today", in: parts[2])
        case .priorityMatrix:
            drawHeader("Priorities")
            drawQuarters(["Urgent, important", "Not urgent, important", "Urgent, less important", "Neither"])
        default:
            drawHeader("Brain dump")
            let parts = stack(body, [0.66, 0.34])
            pen.outline(parts[0], radius: 8 * unit)
            let lower = columns(parts[1], [1, 1])
            drawChecks("Do next", in: lower[0])
            drawNotes("Later", in: lower[1])
        }
    }

    // MARK: Work

    private func drawWork(_ kind: PaperTemplate.Kind) {
        switch kind {
        case .swot:
            drawHeader("SWOT")
            drawQuarters(["Strengths", "Weaknesses", "Opportunities", "Threats"])
        case .decision:
            drawHeader("Decision")
            let parts = stack(body, [0.76, 0.24])
            drawTable(in: parts[0], ["Option", "For", "Against"], [1, 1, 1], rows: 5)
            drawNotes("My choice", in: parts[1])
        case .taskBoard:
            drawHeader("Board")
            for (area, title) in zip(split(body, columns: 3, rows: 1, gap: 16 * unit), ["To do", "Doing", "Done"]) {
                let space = drawSection(title, in: area)
                let cards = CGRect(x: space.minX, y: space.minY + 10 * unit, width: space.width,
                                   height: space.height - 10 * unit)
                for card in split(cards, columns: 1, rows: isLandscape ? 3 : 5, gap: 10 * unit) {
                    pen.outline(card, radius: 6 * unit)
                }
            }
        default:
            drawHeader("Project")
            let parts = stack(body, [0.8, 0.2])
            drawTable(in: parts[0], ["Task"] + (1...8).map { "\($0)" }, [4] + Array(repeating: 1, count: 8))
            drawNotes("Risks", in: parts[1])
        }
    }

    // MARK: Trackers and life

    private func drawLife(_ kind: PaperTemplate.Kind) {
        switch kind {
        case .habitTracker: drawHabits()
        case .moodTracker:
            drawHeader("Month")
            let cells = split(body, columns: isLandscape ? 8 : 5, rows: isLandscape ? 4 : 7, gap: 0)
            for (i, cell) in cells.prefix(31).enumerated() {
                let diameter = min(cell.width, cell.height) * 0.78
                drawCircle(in: cell, diameter)
                pen.label("\(i + 1)", at: CGPoint(x: cell.midX, y: cell.midY + 4 * unit), size: 11 * unit, .center)
            }
        case .journal:
            drawHeader("Date")
            let parts = stack(body, [0.2, 0.62, 0.18])
            for (part, title) in zip(parts, ["Grateful for", "Today", "Tomorrow"]) { drawNotes(title, in: part) }
        case .budget:
            drawHeader("Month")
            let parts = stack(body, [0.93, 0.07], gap: 4 * unit)
            drawTable(in: parts[0], ["Item", "Planned", "Spent"], [50, 25, 25])
            pen.label("Total", at: CGPoint(x: parts[1].minX, y: parts[1].maxY - 5 * unit), size: 10.5 * unit,
                      bold: true)
            pen.horizontal(parts[1].maxY, from: parts[1].minX, to: parts[1].maxX, .strong)
        case .workoutLog:
            drawHeader("Workout", "Date")
            let parts = stack(body, [0.8, 0.2])
            drawTable(in: parts[0], ["Exercise", "Sets", "Reps", "Weight"], [46, 17, 17, 20])
            drawNotes("Notes", in: parts[1])
        case .mealPlan:
            drawHeader("Week")
            let parts = stack(body, [0.78, 0.22])
            drawTable(in: parts[0], ["", "Breakfast", "Lunch", "Dinner"], [0.5, 1, 1, 1], leading: Self.weekdays()[1])
            drawNotes("Shopping", in: parts[1])
        case .recipe:
            drawHeader("Recipe")
            let parts = stack(body, [0.42, 0.58])
            let upper = columns(parts[0], [0.55, 0.45])
            drawChecks("Ingredients", in: upper[0])
            pen.outline(upper[1], radius: 6 * unit)
            drawNotes("Steps", in: parts[1])
        case .travelPlan:
            drawHeader("Trip", "Dates")
            let parts = stack(body, [0.32, 0.38, 0.3])
            drawPair("Travel", "Stay", in: parts[0])
            drawNotes("Day by day", in: parts[1])
            let packing = drawSection("Packing", in: parts[2])
            for column in columns(packing, [1, 1]) { drawRows(in: column, checkboxes: true) }
        case .readingLog:
            drawHeader("Books")
            for row in drawTable(in: body, ["Title", "Finished", "Rating"], [46, 24, 30]) {
                for cell in split(row[2].insetBy(dx: 5 * unit, dy: 0), columns: 5, rows: 1, gap: 0) {
                    drawCircle(in: cell, 9 * unit)
                }
            }
        case .sleepTracker: drawSleep()
        case .shoppingList:
            drawHeader("Shopping")
            let titles = ["Fruit and vegetables", "Bread and pasta", "Fridge", "Freezer", "Household", "Other"]
            let cells = split(body, columns: isLandscape ? 3 : 2, rows: isLandscape ? 2 : 3, gap: 18 * unit)
            for (cell, title) in zip(cells, titles) { drawChecks(title, in: cell) }
        case .selfCare:
            drawHeader("Date")
            let parts = stack(body, [0.11, 0.3, 0.33, 0.26])
            let water = columns(parts[0], [0.2, 0.8])
            pen.label("Water", at: CGPoint(x: water[0].minX, y: water[0].midY + 4 * unit), size: 10.5 * unit,
                      bold: true)
            for cell in split(water[1], columns: 8, rows: 1, gap: 0) { drawCircle(in: cell, 20 * unit) }
            drawChecks("Good for me today", in: parts[1])
            drawPair("Energy", "Worries", in: parts[2])
            drawNotes("One kind thing", in: parts[3])
        default:
            drawHeader("Date")
            drawList(["What went well?", "What was hard?", "What did I learn?", "What will I do differently?"])
        }
    }

    private func drawHabits() {
        drawHeader("Month")
        let parts = columns(body, [0.26, 0.74], gap: 10 * unit)
        let names = drawSection("Habit", in: parts[0])
        let count = max(1, Int(names.height / (26 * unit)))
        drawRows(in: names, count: count)
        let day = parts[1].width / 31, row = names.height / CGFloat(count)
        for i in 0..<31 {
            let x = parts[1].minX + CGFloat(i) * day
            pen.label("\(i + 1)", at: CGPoint(x: x + day / 2, y: names.minY - 5 * unit), size: 6 * unit, .center)
            for j in 0..<count {
                drawCircle(in: CGRect(x: x, y: names.minY + CGFloat(j) * row, width: day, height: row),
                           min(day * 0.72, row * 0.6))
            }
        }
    }

    private func drawSleep() {
        drawHeader("Month")
        pen.label("Hours", at: CGPoint(x: body.minX, y: body.minY + 9 * unit), size: 10.5 * unit, bold: true)
        let grid = CGRect(x: body.minX + 24 * unit, y: body.minY + 16 * unit, width: body.width - 24 * unit,
                          height: body.height - 50 * unit)
        drawGrid(in: grid, columns: 31, rows: 12)
        let row = grid.height / 12, day = grid.width / 31
        for i in 0..<12 {
            let y = grid.minY + (CGFloat(i) + 0.5) * row + 3 * unit
            pen.label("\(12 - i)", at: CGPoint(x: body.minX + 9 * unit, y: y), size: 9 * unit, .center)
        }
        for number in [1, 5, 10, 15, 20, 25, 31] {
            pen.label("\(number)", at: CGPoint(x: grid.minX + (CGFloat(number) - 0.5) * day, y: grid.maxY + 13 * unit),
                      size: 9 * unit, .center)
        }
        pen.label("Colour one box for each hour you slept.",
                  at: CGPoint(x: body.minX, y: body.maxY - 3 * unit), size: 9 * unit)
    }

    // MARK: Parts

    private func drawHeader(_ title: String, _ second: String? = nil) {
        guard let second else { return drawField(title, to: content.midX) }
        let start = content.minX + content.width * 0.62
        drawField(title, to: start - 20 * unit)
        drawField(second, from: start, to: content.maxX)
    }

    private func drawNotes(_ title: String, in area: CGRect) { drawRows(in: drawSection(title, in: area)) }

    private func drawChecks(_ title: String, in area: CGRect) {
        drawRows(in: drawSection(title, in: area), checkboxes: true)
    }

    private func drawPair(_ first: String, _ second: String, in area: CGRect) {
        let parts = columns(area, [1, 1])
        drawNotes(first, in: parts[0])
        drawNotes(second, in: parts[1])
    }

    private func drawList(_ titles: [String]) {
        for (area, title) in zip(split(body, columns: 1, rows: titles.count, gap: 18 * unit), titles) {
            drawNotes(title, in: area)
        }
    }

    private func drawQuarters(_ titles: [String]) {
        for (area, title) in zip(split(body, columns: 2, rows: 2, gap: 8 * unit), titles) {
            pen.outline(area, radius: 6 * unit)
            drawCaption(title, in: area)
        }
    }

    /// Small text in the top left corner of a box, shrunk to its width.
    private func drawCaption(_ text: String, in box: CGRect) {
        let inset = 4 * unit, natural = 9 * unit
        let width = pen.width(of: text, size: natural, bold: true)
        let size = natural * min(1, max(0, box.width - inset * 2) / max(width, 1))
        pen.label(text, at: CGPoint(x: box.minX + inset, y: box.minY + inset + 8 * unit), size: size, bold: true)
    }

    private func drawCircle(in cell: CGRect, _ diameter: CGFloat) {
        let diameter = min(diameter, cell.width * 0.9, cell.height * 0.9)
        pen.oval(CGRect(x: cell.midX - diameter / 2, y: cell.midY - diameter / 2, width: diameter, height: diameter),
                 .strong)
    }

    private func drawCheck(in cell: CGRect) {
        let box = min(10 * unit, cell.height * 0.6)
        pen.outline(CGRect(x: cell.midX - box / 2, y: cell.midY - box / 2, width: box, height: box), radius: 2 * unit)
    }

    private func drawGrid(in area: CGRect, columns: Int, rows: Int) {
        for i in 0...rows {
            pen.horizontal(area.minY + area.height * CGFloat(i) / CGFloat(rows), from: area.minX, to: area.maxX)
        }
        for i in 0...columns {
            pen.vertical(area.minX + area.width * CGFloat(i) / CGFloat(columns), from: area.minY, to: area.maxY)
        }
    }

    /// Titles above a grid. `leading` names the rows, in the first column. Returns the cells, row by row.
    @discardableResult
    private func drawTable(in area: CGRect, _ titles: [String], _ weights: [CGFloat], rows: Int? = nil,
                           leading: [String] = []) -> [[CGRect]] {
        let header = titles.allSatisfy(\.isEmpty) ? 0 : 18 * unit
        let grid = CGRect(x: area.minX, y: area.minY + header, width: area.width,
                          height: max(0, area.height - header))
        let count = rows ?? (leading.isEmpty ? max(1, Int(grid.height / (25 * unit))) : leading.count)
        let height = grid.height / CGFloat(count)
        let widths = columns(grid, weights, gap: 0)
        for (column, title) in zip(widths, titles) where !title.isEmpty {
            drawCaption(title, in: CGRect(x: column.minX, y: area.minY, width: column.width, height: header))
        }
        for i in 0...count { pen.horizontal(grid.minY + CGFloat(i) * height, from: grid.minX, to: grid.maxX) }
        for column in widths { pen.vertical(column.minX, from: grid.minY, to: grid.maxY) }
        pen.vertical(grid.maxX, from: grid.minY, to: grid.maxY)
        let cells = (0..<count).map { row in
            widths.map { CGRect(x: $0.minX, y: grid.minY + CGFloat(row) * height, width: $0.width, height: height) }
        }
        for (row, name) in zip(cells, leading) { drawCaption(name, in: row[0]) }
        return cells
    }

    /// Side by side, with widths in proportion to `weights`.
    private func columns(_ area: CGRect, _ weights: [CGFloat], gap: CGFloat? = nil) -> [CGRect] {
        let gap = gap ?? 18 * unit
        let space = area.width - gap * CGFloat(weights.count - 1), total = weights.reduce(0, +)
        var x = area.minX
        return weights.map { weight in
            let width = space * weight / total
            defer { x += width + gap }
            return CGRect(x: x, y: area.minY, width: width, height: area.height)
        }
    }

    /// Below each other, with heights in proportion to `weights`.
    private func stack(_ area: CGRect, _ weights: [CGFloat], gap: CGFloat? = nil) -> [CGRect] {
        let gap = gap ?? 18 * unit
        let space = area.height - gap * CGFloat(weights.count - 1), total = weights.reduce(0, +)
        var y = area.minY
        return weights.map { weight in
            let height = space * weight / total
            defer { y += height + gap }
            return CGRect(x: area.minX, y: y, width: area.width, height: height)
        }
    }
}
