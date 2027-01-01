import CoreGraphics
import Foundation

/// Raw values are persisted. Never renumber or reuse one.
public enum PaperColor: UInt8, Sendable, Codable, CaseIterable {
    case white = 1
    case cream = 2
    case dark = 3

    public var color: InkColor {
        switch self {
        case .white: InkColor(red: 1, green: 1, blue: 1)
        case .cream: InkColor(red: 0.98, green: 0.96, blue: 0.90)
        case .dark: InkColor(red: 0.11, green: 0.11, blue: 0.12)
        }
    }
}

/// Bytes of an imported image or PDF. The data never changes, so equality compares IDs only.
public struct PageAsset: Identifiable, Hashable, Sendable, Codable {
    public enum Kind: UInt8, Sendable, Codable {
        case image = 1
        case pdf = 2
    }

    public let id: AssetID
    public let kind: Kind
    public let data: Data

    public init(id: AssetID = AssetID(), kind: Kind, data: Data) {
        self.id = id
        self.kind = kind
        self.data = data
    }

    public static func == (a: PageAsset, b: PageAsset) -> Bool { a.id == b.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// What is printed on the paper.
public struct PaperTemplate: Hashable, Sendable, Codable {
    /// Raw values are persisted. Never renumber or reuse one.
    public enum Kind: UInt8, Sendable, Codable, CaseIterable {
        case blank = 1
        case dotted = 2
        case squared = 3
        case ruledNarrow = 4
        case ruledWide = 5
        case cornell = 6
        case music = 7
        case dailyPlanner = 8
        case weeklyPlanner = 9
        case monthlyPlanner = 10
        /// Uses `asset`.
        case imported = 11
        case smallDots = 12
        case largeDots = 13
        case smallSquares = 14
        case largeSquares = 15
        case ruledExtraWide = 16
        case ruledMargin = 17
        case cornellDotted = 18
        case cornellSquared = 19
        case twoColumns = 20
        case linesAndSketch = 21
        case storyboard = 22
        case handwriting = 23
        case meetingNotes = 24
        case graphAxes = 25
        case isometricDots = 26
        case isometricLines = 27
        case hexagons = 28
        case lectureNotes = 29
        case essayPlan = 30
        case vocabulary = 31
        case labReport = 32
        case mindMap = 33
        case readingNotes = 34
        case assignments = 35
        case semester = 36
        case courseInfo = 37
        case grades = 38
        case focusSessions = 39
        case flashcards = 40
        case caseNotes = 41
        case clinicalNotes = 42
        case yearPlanner = 43
        case timetable = 44
        case todoList = 45
        case projectPlan = 46
        case examPlan = 47
        case hourlyWeek = 48
        case checklistWeek = 49
        case yearCalendar = 50
        case quarterGoals = 51
        case focusDay = 52
        case priorityMatrix = 53
        case brainDump = 54
        case swot = 55
        case decision = 56
        case taskBoard = 57
        case projectTimeline = 58
        case habitTracker = 59
        case moodTracker = 60
        case journal = 61
        case budget = 62
        case workoutLog = 63
        case mealPlan = 64
        case recipe = 65
        case travelPlan = 66
        case readingLog = 67
        case sleepTracker = 68
        case shoppingList = 69
        case selfCare = 70
        case dailyReflection = 71
        case piano = 72
        case guitarTab = 73
        case songLyrics = 74
    }

    public let kind: Kind
    /// Nil uses the page's `PaperColor`.
    public let background: InkColor?
    /// Nil picks a quiet colour that suits the background.
    public let lineColor: InkColor?
    public let asset: PageAsset?
    /// Page of a PDF `asset`, from 1. Nil means 1, as in everything saved before build 43.
    /// All pages of an imported PDF share one asset.
    public let assetPage: Int?

    public init(kind: Kind, background: InkColor? = nil, lineColor: InkColor? = nil,
                asset: PageAsset? = nil, assetPage: Int? = nil) {
        self.kind = kind
        self.background = background
        self.lineColor = lineColor
        self.asset = asset
        self.assetPage = assetPage
    }

    public static let blank = PaperTemplate(kind: .blank)
}

/// Everything about a page's paper that can be changed later and undone.
public struct Paper: Hashable, Sendable, Codable {
    public let color: PaperColor
    public let template: PaperTemplate
    /// Clockwise quarter turns of the printed template, 0...3. Ink and items hold their turned places themselves.
    public let quarterTurns: Int

    private enum CodingKeys: CodingKey { case color, template, quarterTurns }

    public init(color: PaperColor = .white, template: PaperTemplate = .blank, quarterTurns: Int = 0) {
        self.color = color
        self.template = template
        self.quarterTurns = ((quarterTurns % 4) + 4) % 4
    }

    /// Paper remembered before pages could be turned has no turns.
    public init(from decoder: any Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        self.init(color: try saved.decode(PaperColor.self, forKey: .color),
                  template: try saved.decode(PaperTemplate.self, forKey: .template),
                  quarterTurns: try saved.decodeIfPresent(Int.self, forKey: .quarterTurns) ?? 0)
    }

    public var background: InkColor { template.background ?? color.color }
    /// Default-coloured ink is drawn light on dark paper.
    public var isDark: Bool { background.luminance < 0.4 }
}

/// Writing lines of a template, for the zoom window and page-wide typing.
public struct LineGrid: Equatable, Sendable {
    /// Page y of the first line.
    public let firstLine: CGFloat
    /// Distance between lines.
    public let spacing: CGFloat
    public let leftMargin: CGFloat
    public let rightMargin: CGFloat

    public init(firstLine: CGFloat, spacing: CGFloat, leftMargin: CGFloat, rightMargin: CGFloat) {
        self.firstLine = firstLine
        self.spacing = spacing
        self.leftMargin = leftMargin
        self.rightMargin = rightMargin
    }
}
