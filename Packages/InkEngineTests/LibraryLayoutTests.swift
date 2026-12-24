import CoreContracts
import SwiftUI
@testable import UI
import UIKit
import XCTest

@MainActor
final class LibraryLayoutTests: XCTestCase {
    private static let widths: [CGFloat] = [320, 375, 507, 639, 640, 694, 700, 744, 820, 1024, 1180, 1366]

    private func makeWindow() async throws -> AppWindow {
        let library = LibraryModel(store: MemoryLibrary())
        await library.load()
        let window = AppWindow(library: library)
        let outer = library.createFolder(name: "A folder with quite a long name for its place", look: FolderLook(), in: nil)
        let inner = library.createFolder(name: "Another long name inside of the first", look: FolderLook(), in: outer)
        library.createNotebook(title: "Notebook with a name that needs two lines", cover: CoverDesign(), in: inner,
                               pages: [EditorDocument.firstPage])
        LibraryState.of(window).show(inner)
        return window
    }

    private func width<Content: View>(of view: Content, in available: CGFloat) -> CGFloat {
        UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: available, height: 900)).width
    }

    func testBarsFitEveryWidth() async throws {
        let window = try await makeWindow()
        let state = LibraryState.of(window)
        let notebook = LibraryPicks(notebooks: Set(window.library.contents.notebooks.map(\.id)))
        for available in Self.widths {
            for sort in LibrarySort.allCases {
                state.sort = sort
                for selection in [nil, notebook] {
                    state.selection = selection
                    let header = LibraryHeader(state: state, isWide: available >= LibraryLayout.wide, width: available)
                    XCTAssertLessThanOrEqual(width(of: header, in: available), available, "header at \(available)")
                }
            }
            XCTAssertLessThanOrEqual(width(of: SelectionBar(state: state, selection: notebook), in: available), available)
            state.say("Locked. The cover stays visible, the pages do not.", LibraryToast.Action(title: "Undo") {})
            XCTAssertLessThanOrEqual(width(of: LibraryBottom(state: state), in: available), available, "at \(available)")
            let bar = ContinueBar(title: "A notebook with a very long name that goes on and on") {}
            XCTAssertLessThanOrEqual(width(of: bar, in: available), available)
        }
        state.sort = .edited
    }

    /// Shows the real screen in every place and size. Pictures of the folder go to the previews.
    func testScreensAppear() async throws {
        let window = try await makeWindow()
        let state = LibraryState.of(window)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let shown = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: LibraryScreen(window: window, version: "test"))
        let root = UIViewController()
        root.addChild(host)
        host.view.autoresizingMask = []
        root.view.addSubview(host.view)
        host.didMove(toParent: root)
        shown.rootViewController = root
        shown.makeKeyAndVisible()
        defer { shown.isHidden = true }
        for available in [CGFloat(320), 744, 1366] {
            host.view.frame = CGRect(x: 0, y: 0, width: available, height: 800)
            for tab in LibraryState.Tab.allCases {
                state.show(tab)
                shown.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(60))
            }
            state.show(.documents)
            try await Task.sleep(for: .milliseconds(600))
            let picture = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            try BackdropShot.savePreview(try XCTUnwrap(picture.cgImage), name: "library-\(Int(available))")
        }
    }
}
