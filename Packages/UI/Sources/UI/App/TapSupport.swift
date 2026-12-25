import UIKit

/// How long a message with an undo button stays.
@MainActor
enum MessageTime {
    /// People who listen to the screen need longer, and so do the tests that press buttons, on slow Macs even more.
    static func seconds(_ usual: Int) -> Int {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "probe") { return 60 }
        #endif
        return UIAccessibility.isVoiceOverRunning ? 20 : usual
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

/// Where the page area is, for the probe.
@MainActor
@Observable
final class TapPlace {
    static let shared = TapPlace()
    var canvas = CGRect.zero
}

/// An invisible text that tells a test what the page and the tools look like inside.
struct TapProbe: View {
    let model: EditorModel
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
        if UserDefaults.standard.bool(forKey: "probe") {
            let canvas = TapPlace.shared.canvas
            ZStack {
                Text(verbatim: " ")
                    .frame(width: 2, height: 2)
                    .accessibilityElement()
                    .accessibilityIdentifier("probe")
                    .accessibilityLabel(text(origin: canvas.origin))
                    .position(x: canvas.minX + 1, y: canvas.minY + 1)
                // A place for gestures with several fingers, away from the bars.
                Color.clear
                    .frame(width: canvas.width * 0.6, height: canvas.height * 0.5)
                    .accessibilityElement()
                    .accessibilityIdentifier("middle")
                    .accessibilityLabel("Middle of the page")
                    .position(x: canvas.midX, y: canvas.minY + canvas.height * 0.55)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .task(id: ObjectIdentifier(model)) { if UserDefaults.standard.bool(forKey: "finger") { model.drawsWithFinger = true } }
        }
    }
}
#endif
