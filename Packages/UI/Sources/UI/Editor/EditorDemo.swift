#if DEBUG
import CoreContracts
import CoreGraphics
import Foundation
import SwiftUI

/// Fills the editor for the automatic screenshots: `simctl launch booted <app> -demo writing`.
@MainActor
enum EditorDemo {
    static var name: String? { UserDefaults.standard.string(forKey: "demo") }

    /// Shows the state asked for. False without one. Names that start with "library" belong to `LibraryDemo`.
    static func start(_ window: AppWindow) async -> Bool {
        guard let name else { return false }
        if name.hasPrefix("library") {
            await LibraryDemo.start(name, in: window)
            return true
        }
        let id = window.library.createNotebook(title: "Notebook 1", cover: CoverDesign(), in: nil,
                                               pages: [EditorDocument.firstPage])
        await window.open(id)
        if let editor = window.editor { prepare(editor, as: name) }
        return true
    }

    private static func prepare(_ model: EditorModel, as name: String) {
        write(on: model)
        switch name {
        case "items": addItems(to: model)
        case "dark":
            addItems(to: model)
            model.setPaper(Paper(color: .dark, template: model.page.paper.template))
            model.palette = CGPoint(x: 400, y: 600)
        case "pages":
            model.addPage(paper: Paper(template: PaperTemplate(kind: .cornell)))
            model.addPage(paper: Paper(template: PaperTemplate(kind: .weeklyPlanner)))
            model.goToPage(0)
            model.showsPagePanel = true
        case "many":
            let paper = Paper(template: PaperTemplate(kind: .cornell))
            model.document.insert((1..<45).map { _ in PageDocument(size: model.page.size, paper: paper) }, at: 1)
        case "manage":
            for kind in [PaperTemplate.Kind.cornell, .weeklyPlanner, .cornellDotted] {
                model.addPage(paper: Paper(template: PaperTemplate(kind: kind)))
            }
            model.deletePage(model.page.id)
            model.goToPage(0)
            model.turnPages([model.document.pages[1].id])
        case "lasso":
            model.send(.select(.lasso))
            model.showsTimer = true
            model.select(items: [], strokes: model.page.strokes.prefix(2).map(\.id))
        case "zoom":
            model.showsZoomWindow = true
            model.ruler = .level(at: CGPoint(x: 300, y: 330), zoom: 1)
        case "typing":
            model.send(.select(.text))
            model.insert(PageItem(frame: CGRect(x: 60, y: 400, width: 260, height: 130),
                                  content: .text(TextBox(text: """
                                      Typed right on the page
                                      \u{2022} a point that is long enough to go on in a second line
                                      1. first
                                      \u{25CB} to do
                                      \u{2713} done
                                      """, spans: [TextSpan(start: 0, length: 5, isBold: true, isItalic: false,
                                                            isUnderlined: true, color: ToolState.inkColors[1])]))),
                         editsText: true)
        case "menu":
            // The menu closes when the page moves, as it does during launch.
            Task {
                for _ in 0..<40 {
                    try? await Task.sleep(for: .milliseconds(500))
                    if model.pageMenu == nil { model.pageMenu = CGPoint(x: 250, y: 420) }
                }
            }
        case "tape": model.send(.selectPen(.tape))
        default: break
        }
    }

    /// Sheets and popovers, which the screenshots cannot open by themselves.
    @ViewBuilder
    static func part(_ model: EditorModel) -> some View {
        switch name {
        case "papers": TemplateSheet(model: model, purpose: .change).background(.background)
        case "manage":
            let manager = PageManager()
            let _ = manager.startSelecting(with: model.document.pages[0].id)
            PageOverview(model: model, manager: manager)
        case "tape":
            VStack(spacing: 24) {
                PenSettings(model: model, title: "Tape")
                ColorPopover(model: model, slot: 1)
            }
            .background(.regularMaterial)
        default: EmptyView()
        }
    }

    private static func write(on model: EditorModel) {
        var edit: [Stroke] = []
        for (row, tool) in [InkTool.fountainPen, .ballPen, .brushPen, .pencil, .highlighter].enumerated() {
            let y = 120 + Float(row) * 45.2
            let style = model.tools.pens[tool]?.style ?? InkStyle(tool: tool, color: .black, width: 2)
            let points = (0..<220).map { i in
                let t = Float(i) / 219
                let wave = tool == .highlighter ? 0 : sin(t * 46) * 9
                return StrokePoint(x: 70 + t * 420, y: y + wave, force: 0.35 + 0.3 * abs(sin(t * 23)),
                                   altitude: 1, azimuth: 0.6, rollAngle: 0, timestamp: Double(i) / 240)
            }
            edit.append(Stroke(id: StrokeID(), style: style, points: points))
        }
        model.perform(PageEdit(insertions: edit.enumerated().map { .init(index: $0, stroke: $1) }))
    }

    private static func addItems(to model: EditorModel) {
        model.insert(PageItem(frame: CGRect(x: 60, y: 400, width: 200, height: 60),
                              content: .text(TextBox(text: "A text box", style: TextStyle(size: 22)))))
        model.insert(PageItem(frame: CGRect(x: 60, y: 480, width: 150, height: 150),
                              content: .stickyNote(StickyNote(color: model.tools.noteColor,
                                                              text: TextBox(text: "Buy milk", style: TextStyle())))))
        model.send(.select(.shapes))
        model.insert(PageItem(frame: CGRect(x: 300, y: 420, width: 180, height: 120),
                              content: .shape(ShapeItem(kind: .ellipse, color: .black, width: 2, pattern: .solid,
                                                        fill: InkColor(red: 0.6, green: 0.85, blue: 1)))))
    }
}
#endif
