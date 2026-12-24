import UIKit

/// How long a message with an undo button stays.
@MainActor
enum MessageTime {
    /// People who listen to the screen need longer, and so do the tests that press buttons.
    static var isLong: Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "probe") { return true }
        #endif
        return UIAccessibility.isVoiceOverRunning
    }
}

#if DEBUG
import CoreContracts
import DocumentStore
import Foundation
import SwiftUI

/// Launch options for the tests in `Taps/`, which press the buttons of the running app.
/// `-reset YES` starts with an empty app, `-finger YES` lets a finger draw, `-probe YES` shows the state to the test.
@MainActor
enum TapSupport {
    static func resetIfAsked() {
        guard UserDefaults.standard.bool(forKey: "reset"), let name = Bundle.main.bundleIdentifier else { return }
        UserDefaults.standard.removePersistentDomain(forName: name)
        for folder in [URL.applicationSupportDirectory, URL.documentsDirectory] {
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for file in files { try? FileManager.default.removeItem(at: file) }
        }
    }
}

/// An invisible text that tells a test what the page and the tools look like inside.
struct TapProbe: View {
    let model: EditorModel
    @Environment(AppWindow.self) private var window: AppWindow?

    private struct State: Encodable {
        let tool: String
        let pen: String
        let color: String
        let width: Double
        let page: Int
        let pages: Int
        let strokes: Int
        let items: Int
        let kinds: [String]
        let selectedStrokes: Int
        let selectedItems: Int
        let isEditingText: Bool
        let canUndo: Bool
        let canRedo: Bool
        let zoom: Double
        let paper: String
        let isDarkPaper: Bool
        let pageWidth: Double
        let pageHeight: Double
        let bookmarks: Int
        let deleted: Int
        let tabs: [String]
        /// The page on screen, in points of the window: x, y, width, height.
        let pageFrame: [Double]
    }

    private func text(origin: CGPoint) -> String {
        let page = model.page, zoom = Double(model.camera.zoomReadout)
        let frame = model.camera.transform.toView(CGRect(origin: .zero, size: page.size))
            .offsetBy(dx: origin.x, dy: origin.y)
        let state = State(
            tool: "\(model.tools.kind)", pen: "\(model.tools.pen)", color: "\(model.tools.penStyle.color)",
            width: Double(model.tools.penStyle.width), page: model.document.currentIndex, pages: model.document.pages.count,
            strokes: page.strokes.count, items: page.items.count,
            kinds: page.items.map { String("\($0.content)".prefix { $0 != "(" }) },
            selectedStrokes: model.selection?.strokes.count ?? 0, selectedItems: model.selection?.items.count ?? 0,
            isEditingText: model.editingItem != nil, canUndo: model.canUndo, canRedo: model.canRedo, zoom: zoom,
            paper: "\(page.paper.template.kind)", isDarkPaper: page.paper.isDark, pageWidth: page.size.width,
            pageHeight: page.size.height, bookmarks: model.document.shownPages(onlyBookmarks: true).count, deleted: model.document.deleted.count,
            tabs: model.workspace.documents.map(\.title),
            pageFrame: [frame.minX, frame.minY, frame.width, frame.height].map(Double.init))
        return (try? JSONEncoder().encode(state)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    var body: some View {
        if UserDefaults.standard.bool(forKey: "probe"), window?.showsLibrary != true {
            GeometryReader { geometry in
                Text(verbatim: " ")
                    .frame(width: 2, height: 2)
                    .accessibilityElement()
                    .accessibilityIdentifier("probe")
                    .accessibilityLabel(text(origin: geometry.frame(in: .global).origin))
            }
            // A place for gestures with several fingers, away from the bars.
            .overlay {
                GeometryReader { geometry in
                    Color.clear
                        .frame(width: geometry.size.width * 0.6, height: geometry.size.height * 0.5)
                        .accessibilityElement()
                        .accessibilityIdentifier("middle")
                        .position(x: geometry.size.width / 2, y: geometry.size.height * 0.55)
                }
            }
            .allowsHitTesting(false)
            .task { if UserDefaults.standard.bool(forKey: "finger") { model.drawsWithFinger = true } }
        }
    }
}
#endif
