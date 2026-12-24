import CoreContracts
import CoreGraphics

extension FolderLook.Tint {
    var hex: UInt32 {
        switch self {
        case .blue: 0x4a90d9
        case .navy: 0x2f6fb5
        case .teal: 0x2aa198
        case .green: 0x4caf6a
        case .lime: 0xa3b83a
        case .yellow: 0xe9b530
        case .orange: 0xee8a3c
        case .red: 0xe05a4e
        case .pink: 0xd9659a
        case .purple: 0x8d6cc4
        case .brown: 0x8a6f5a
        case .grey: 0x8a9099
        }
    }

    var name: String {
        switch self {
        case .blue: "Blue"
        case .navy: "Dark blue"
        case .teal: "Teal"
        case .green: "Green"
        case .lime: "Lime"
        case .yellow: "Yellow"
        case .orange: "Orange"
        case .red: "Red"
        case .pink: "Pink"
        case .purple: "Purple"
        case .brown: "Brown"
        case .grey: "Grey"
        }
    }
}

extension FolderLook.Icon {
    var name: String {
        switch self {
        case .none: "None"
        case .book: "Book"
        case .school: "School"
        case .maths: "Maths"
        case .science: "Science"
        case .globe: "Globe"
        case .code: "Code"
        case .law: "Law"
        case .health: "Health"
        case .work: "Work"
        case .money: "Money"
        case .chart: "Chart"
        case .home: "Home"
        case .calendar: "Calendar"
        case .star: "Star"
        case .music: "Music"
        case .art: "Art"
        case .camera: "Camera"
        case .travel: "Travel"
        case .sport: "Sport"
        case .food: "Food"
        case .ideas: "Ideas"
        case .lock: "Lock"
        case .archive: "Archive"
        }
    }

    /// Lines on a square of 24, 1.8 wide.
    var notation: String {
        switch self {
        case .none: ""
        case .book: "M4 5q4-2 8 1q4-3 8-1v13q-4-2-8 1q-4-3-8-1zM12 6v13"
        case .school: "M2 9l10-5l10 5l-10 5zM6 11v5q6 4 12 0v-5M22 9v6"
        case .maths: "M5 7h6M8 4v6M14 7h5M5 17h6M14 15h5M14 19h5"
        case .science: "M9 3h6M10 3v6l-5 10q0 2 2 2h10q2 0 2-2l-5-10V3M8 15h8"
        case .globe: "M12 3a9 9 0 100 18a9 9 0 000-18M3 12h18M12 3q-5 9 0 18M12 3q5 9 0 18"
        case .code: "M8 7l-5 5l5 5M16 7l5 5l-5 5M13 5l-2 14"
        case .law: "M12 4v16M8 20h8M5 7h14M5 7l-3 7h6zM19 7l-3 7h6z"
        case .health: "M12 20C2 13 3 5 8 5q3 0 4 3q1-3 4-3c5 0 6 8-4 15"
        case .work: "M3 8h18v11H3zM9 8V5h6v3M3 13h18"
        case .money: "M3 7h18v11H3zM12 10a2.5 2.5 0 100 5a2.5 2.5 0 000-5"
        case .chart: "M4 20h16M7 17v-5M12 17V6M17 17v-8"
        case .home: "M3 11l9-7l9 7M6 9v11h12V9M10 20v-6h4v6"
        case .calendar: "M4 6h16v14H4zM4 10h16M8 3v4M16 3v4"
        case .star: "M12 3l2.7 5.8l6.3.8l-4.6 4.3l1.2 6.2L12 17l-5.6 3.1l1.2-6.2L3 9.6l6.3-.8z"
        case .music: "M9 18V6l10-2v12M9 18a2.5 2.5 0 11-5 0a2.5 2.5 0 015 0M19 16a2.5 2.5 0 11-5 0a2.5 2.5 0 015 0"
        case .art: "M4 20l2-6L16 4l4 4L10 18zM14 6l4 4"
        case .camera: "M3 8h4l2-3h6l2 3h4v11H3zM12 10a3.5 3.5 0 100 7a3.5 3.5 0 000-7"
        case .travel: "M21 3L3 11l7 3l3 7zM10 14l5-5"
        case .sport: "M4 9v6M7 6v12M17 6v12M20 9v6M7 12h10"
        case .food: "M7 3v18M4 3v5q0 3 3 3t3-3V3M17 21V3q-4 3-4 10h4"
        case .ideas: "M9 18h6M10 21h4M8 15q-3-3-3-6a7 7 0 0114 0q0 3-3 6z"
        case .lock: "M5 11h14v9H5zM8 11V8a4 4 0 018 0v3"
        case .archive: "M3 5h18v4H3zM5 9v11h14V9M10 13h4"
        }
    }
}

/// Draws a folder on a sheet of 120 x 96 with the origin at the top left.
enum FolderPainter {
    static let sheet = CGSize(width: 120, height: 96)

    static func draw(_ look: FolderLook, in context: CGContext) {
        let color = CGColor.library(look.tint.hex)
        let back = PathNotation.path("M6 20q0-8 8-8h28q5 0 8 5l3 5h53q8 0 8 8v50H6z")
        for fill in [color, .library(0, alpha: 0.2)] {
            context.addPath(back)
            context.setFillColor(fill)
            context.fillPath()
        }
        context.addPath(CGPath(roundedRect: CGRect(x: 6, y: 30, width: 108, height: 58), cornerWidth: 8,
                               cornerHeight: 8, transform: nil))
        context.setFillColor(color)
        context.fillPath()
        context.addPath(CGPath(roundedRect: CGRect(x: 6, y: 30, width: 108, height: 1.5), cornerWidth: 0.7,
                               cornerHeight: 0.7, transform: nil))
        context.setFillColor(.library(0xffffff, alpha: 0.4))
        context.fillPath()

        context.saveGState()
        context.translateBy(x: 42, y: 41)
        context.scaleBy(x: 1.5, y: 1.5)
        context.addPath(PathNotation.path(look.icon.notation))
        context.setStrokeColor(.library(0xffffff))
        context.setLineWidth(1.8)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.strokePath()
        context.restoreGState()
    }
}

/// Folders added together in one tap.
struct FolderSet: Identifiable {
    let name: String
    let folders: [(name: String, look: FolderLook)]
    var id: String { name }

    private init(_ name: String, _ folders: [(String, FolderLook.Tint, FolderLook.Icon)]) {
        self.name = name
        self.folders = folders.map { (name: $0.0, look: FolderLook(tint: $0.1, icon: $0.2)) }
    }

    static let all = [
        FolderSet("School", [("Maths", .blue, .maths), ("Science", .green, .science), ("Languages", .yellow, .globe),
                             ("History", .brown, .book), ("Art", .pink, .art), ("Exams", .red, .star)]),
        FolderSet("University", [("Lectures", .navy, .school), ("Readings", .teal, .book),
                                 ("Assignments", .orange, .calendar), ("Research", .purple, .ideas),
                                 ("Lab", .green, .science), ("Programming", .grey, .code)]),
        FolderSet("Work", [("Meetings", .blue, .work), ("Projects", .orange, .chart), ("Contracts", .brown, .law),
                           ("Finance", .green, .money), ("Ideas", .yellow, .ideas), ("Archive", .grey, .archive)]),
        FolderSet("Personal", [("Journal", .pink, .health), ("Home", .teal, .home), ("Travel", .blue, .travel),
                               ("Recipes", .red, .food), ("Fitness", .lime, .sport), ("Private", .grey, .lock)]),
    ]
}
