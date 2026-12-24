#if DEBUG
import CoreContracts
import CoreGraphics
import Foundation

/// Fills the library for the automatic screenshots: `-demo library`, `library-list`, `library-new`,
/// `library-folder`, `library-settings` and `library-trash`.
@MainActor
enum LibraryDemo {
    static func start(_ name: String, in window: AppWindow) async {
        let state = LibraryState.of(window)
        fill(window.library)
        state.isList = name == "library-list"
        state.sort = .edited
        switch name {
        case "library-new": state.sheet = .newNotebook
        case "library-folder": state.sheet = .newFolder
        case "library-settings": state.show(.settings)
        case "library-trash": state.show(.trash)
        default: break
        }
    }

    private static func fill(_ library: LibraryModel) {
        let university = library.createFolder(name: "University", look: FolderLook(tint: .navy, icon: .school), in: nil)
        let personal = library.createFolder(name: "Personal", look: FolderLook(tint: .pink, icon: .home), in: nil)
        let lectures = library.createFolder(name: "Lectures", look: FolderLook(tint: .yellow, icon: .book), in: university)

        func add(_ title: String, _ cover: CoverDesign?, _ paper: PaperTemplate.Kind, in folder: FolderID? = nil,
                 daysAgo: Double, _ edit: (inout NotebookInfo) -> Void = { _ in }) {
            let id = library.createNotebook(title: title, cover: cover, in: folder, pages: [page(paper)])
            library.change(id) {
                $0.edited = Date(timeIntervalSinceNow: -daysAgo * 86_400)
                edit(&$0)
            }
        }
        add("Biology", CoverDesign(style: .leaves, tint: .forest), .cornell, in: university, daysAgo: 2) { $0.isFavorite = true }
        add("Statistics", CoverDesign(style: .grid, tint: .navy), .squared, in: university, daysAgo: 4)
        add("Lab book", CoverDesign(style: .pulse, tint: .coral), .ruledWide, in: lectures, daysAgo: 12)
        add("Recipes", CoverDesign(style: .terrazzo, tint: .mustard), .blank, in: personal, daysAgo: 15)
        add("Weekly plan", CoverDesign(style: .arches, tint: .sand), .weeklyPlanner, daysAgo: 0) { $0.isFavorite = true }
        add("Journal", CoverDesign(style: .night, tint: .plum), .ruledWide, daysAgo: 1) { $0.isLocked = true }
        add("QuickNote 22 Dec", nil, .ruledWide, daysAgo: 2)
        add("Sketchbook", CoverDesign(style: .hills, tint: .teal), .dotted, daysAgo: 3)
        add("Book notes", CoverDesign(style: .books, tint: .blush), .ruledWide, daysAgo: 6)
        add("Ideas", CoverDesign(style: .space, tint: .graphite), .dotted, daysAgo: 9)
        add("Old notes", CoverDesign(style: .band, tint: .sky), .ruledWide, daysAgo: 21) { $0.trashed = Date() }
    }

    /// A page with a few written lines.
    private static func page(_ kind: PaperTemplate.Kind) -> PageDocument {
        let style = InkStyle(tool: .fountainPen, color: InkColor(red: 0.11, green: 0.25, blue: 0.47), width: 2.4)
        let strokes = (0..<6).map { row in
            let points = (0..<160).map { i in
                let t = Float(i) / 159
                return StrokePoint(x: 80 + t * (300 + 30 * Float(row % 3)), y: 130 + Float(row) * 45 + sin(t * 60) * 8,
                                   force: 0.5, altitude: 1, azimuth: 0.6, rollAngle: 0, timestamp: Double(i) / 240)
            }
            return Stroke(id: StrokeID(), style: style, points: points)
        }
        return PageDocument(size: EditorDocument.firstPage.size, paper: Paper(template: PaperTemplate(kind: kind)),
                            strokes: strokes)
    }
}
#endif
