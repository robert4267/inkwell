import CoreContracts
import CoreGraphics

/// What the template picker shows.
public enum TemplateGallery {
    public enum Group: String, Sendable, CaseIterable, Identifiable {
        case basic = "Basic"
        case writing = "Writing"
        case study = "Study"
        case planner = "Planners"
        case work = "Work"
        case life = "Trackers and life"
        case music = "Music"

        public var id: String { rawValue }
    }

    public struct Entry: Identifiable, Hashable, Sendable {
        public let kind: PaperTemplate.Kind
        public let name: String
        public let group: Group

        public var id: PaperTemplate.Kind { kind }
    }

    /// In display order. Imported paper is not listed, because it needs a file.
    public static let entries = [
        Entry(kind: .blank, name: "Blank", group: .basic),
        Entry(kind: .dotted, name: "Dotted", group: .basic),
        Entry(kind: .squared, name: "Squared", group: .basic),
        Entry(kind: .ruledNarrow, name: "Ruled narrow", group: .basic),
        Entry(kind: .ruledWide, name: "Ruled wide", group: .basic),
        Entry(kind: .smallDots, name: "Small dots", group: .basic),
        Entry(kind: .largeDots, name: "Large dots", group: .basic),
        Entry(kind: .smallSquares, name: "Small squares", group: .basic),
        Entry(kind: .largeSquares, name: "Large squares", group: .basic),
        Entry(kind: .ruledExtraWide, name: "Ruled extra wide", group: .basic),
        Entry(kind: .ruledMargin, name: "Ruled with margin", group: .basic),
        Entry(kind: .cornell, name: "Cornell", group: .writing),
        Entry(kind: .cornellDotted, name: "Cornell dotted", group: .writing),
        Entry(kind: .cornellSquared, name: "Cornell squared", group: .writing),
        Entry(kind: .twoColumns, name: "Two columns", group: .writing),
        Entry(kind: .linesAndSketch, name: "Lines and sketch", group: .writing),
        Entry(kind: .storyboard, name: "Storyboard", group: .writing),
        Entry(kind: .handwriting, name: "Handwriting practice", group: .writing),
        Entry(kind: .meetingNotes, name: "Meeting notes", group: .writing),
        Entry(kind: .graphAxes, name: "Graph with axes", group: .study),
        Entry(kind: .isometricDots, name: "Isometric dots", group: .study),
        Entry(kind: .isometricLines, name: "Isometric lines", group: .study),
        Entry(kind: .hexagons, name: "Hexagons", group: .study),
        Entry(kind: .lectureNotes, name: "Lecture notes", group: .study),
        Entry(kind: .essayPlan, name: "Essay plan", group: .study),
        Entry(kind: .vocabulary, name: "Vocabulary", group: .study),
        Entry(kind: .labReport, name: "Lab report", group: .study),
        Entry(kind: .mindMap, name: "Mind map", group: .study),
        Entry(kind: .readingNotes, name: "Reading notes", group: .study),
        Entry(kind: .assignments, name: "Assignment tracker", group: .study),
        Entry(kind: .semester, name: "Semester overview", group: .study),
        Entry(kind: .courseInfo, name: "Course info", group: .study),
        Entry(kind: .grades, name: "Grade tracker", group: .study),
        Entry(kind: .focusSessions, name: "Focus sessions", group: .study),
        Entry(kind: .flashcards, name: "Flashcards", group: .study),
        Entry(kind: .caseNotes, name: "Case notes", group: .study),
        Entry(kind: .clinicalNotes, name: "Clinical notes", group: .study),
        Entry(kind: .dailyPlanner, name: "Daily", group: .planner),
        Entry(kind: .weeklyPlanner, name: "Weekly", group: .planner),
        Entry(kind: .monthlyPlanner, name: "Monthly", group: .planner),
        Entry(kind: .yearPlanner, name: "Year", group: .planner),
        Entry(kind: .timetable, name: "Timetable", group: .planner),
        Entry(kind: .todoList, name: "To-do list", group: .planner),
        Entry(kind: .projectPlan, name: "Project plan", group: .planner),
        Entry(kind: .examPlan, name: "Exam plan", group: .planner),
        Entry(kind: .hourlyWeek, name: "Week by hour", group: .planner),
        Entry(kind: .checklistWeek, name: "Week with checklists", group: .planner),
        Entry(kind: .yearCalendar, name: "Year calendar", group: .planner),
        Entry(kind: .quarterGoals, name: "90-day goals", group: .planner),
        Entry(kind: .focusDay, name: "Simple focus day", group: .planner),
        Entry(kind: .priorityMatrix, name: "Priority matrix", group: .planner),
        Entry(kind: .brainDump, name: "Brain dump", group: .planner),
        Entry(kind: .swot, name: "SWOT", group: .work),
        Entry(kind: .decision, name: "Decision table", group: .work),
        Entry(kind: .taskBoard, name: "Task board", group: .work),
        Entry(kind: .projectTimeline, name: "Project timeline", group: .work),
        Entry(kind: .habitTracker, name: "Habit tracker", group: .life),
        Entry(kind: .moodTracker, name: "Mood tracker", group: .life),
        Entry(kind: .journal, name: "Journal", group: .life),
        Entry(kind: .budget, name: "Budget", group: .life),
        Entry(kind: .workoutLog, name: "Workout log", group: .life),
        Entry(kind: .mealPlan, name: "Meal plan", group: .life),
        Entry(kind: .recipe, name: "Recipe", group: .life),
        Entry(kind: .travelPlan, name: "Travel plan", group: .life),
        Entry(kind: .readingLog, name: "Reading log", group: .life),
        Entry(kind: .sleepTracker, name: "Sleep tracker", group: .life),
        Entry(kind: .shoppingList, name: "Shopping list", group: .life),
        Entry(kind: .selfCare, name: "Self-care", group: .life),
        Entry(kind: .dailyReflection, name: "Daily reflection", group: .life),
        Entry(kind: .music, name: "Music", group: .music),
        Entry(kind: .piano, name: "Piano", group: .music),
        Entry(kind: .guitarTab, name: "Guitar tab", group: .music),
        Entry(kind: .songLyrics, name: "Song lyrics", group: .music),
    ]

    public static func entries(in group: Group) -> [Entry] { entries.filter { $0.group == group } }

    /// Draws `paper` with the proportions of `pageSize`, `pixelWidth` pixels wide. The page is laid
    /// out smaller than it is, so that lines stay apart in a thumbnail. Runs off the main thread.
    public static func preview(of paper: Paper, pageSize: CGSize,
                               pixelWidth: Int) async -> CGImage? {
        guard pixelWidth > 0, pageSize.width > 0, pageSize.height > 0 else { return nil }
        let shrink = min(1, 300 / min(pageSize.width, pageSize.height))
        let size = CGSize(width: pageSize.width * shrink, height: pageSize.height * shrink)
        let scale = CGFloat(pixelWidth) / size.width
        let pixelHeight = max(1, Int((size.height * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(pixelHeight))
        context.scaleBy(x: scale, y: -scale)
        let all = CGRect(origin: .zero, size: size)
        context.setFillColor(paper.background.cgColor)
        context.fill(all.insetBy(dx: -1, dy: -1))
        BackdropRenderer().draw(PageDocument(size: size, paper: paper), hiding: [], in: all,
                                scale: scale, context: context)
        return context.makeImage()
    }
}
