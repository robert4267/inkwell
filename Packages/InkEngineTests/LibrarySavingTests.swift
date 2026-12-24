import CoreContracts
import CoreGraphics
import DocumentStore
import XCTest
@testable import UI

/// The whole way from the editor to the disk and back, as after closing and starting the app.
@MainActor
final class LibrarySavingTests: XCTestCase {
    private var root = URL.temporaryDirectory

    override func setUp() async throws {
        root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private func start() async -> AppWindow {
        let library = LibraryModel(store: NotebookStore(root: root))
        await library.load()
        XCTAssertNil(library.problem)
        return AppWindow(library: library)
    }

    private func stroke(_ y: Float) -> Stroke {
        Stroke(style: InkStyle(tool: .ballPen, color: .black, width: 2), points: (0..<20).map {
            StrokePoint(x: 100 + Float($0) * 5, y: y, force: 0.5, altitude: 1, azimuth: 0, rollAngle: 0,
                        timestamp: Double($0) / 240)
        })
    }

    func testWritingIsThereAfterARestart() async throws {
        var window = await start()
        let folder = window.library.createFolder(name: "School", look: FolderLook(), in: nil)
        let id = window.library.createNotebook(title: "Maths", cover: CoverDesign(), in: folder,
                                               pages: [EditorDocument.firstPage])
        await window.open(id)
        var editor = try XCTUnwrap(window.editor)
        XCTAssertFalse(window.showsLibrary)
        editor.inkInput(didFinish: stroke(100))
        editor.addPage()
        editor.inkInput(didFinish: stroke(200))
        editor.document.toggleBookmark(editor.page.id)
        editor.document.title = "Algebra"
        let strokes = editor.page.strokes.map(\.id), page = editor.page.id, memory = window.memory
        await window.library.flush()
        XCTAssertNil(window.library.problem)

        window = await start()
        XCTAssertEqual(window.library.notebooks(in: folder).map(\.title), ["Algebra"])
        await window.restore(memory)
        editor = try XCTUnwrap(window.editor)
        XCTAssertFalse(window.showsLibrary)
        XCTAssertEqual(editor.document.pages.count, 2)
        XCTAssertEqual(editor.page.id, page, "it opens where it was left")
        XCTAssertEqual(editor.page.strokes.map(\.id), strokes)
        XCTAssertEqual(editor.document.bookmarks, [page])
        editor.goToPage(0)
        XCTAssertEqual(editor.page.strokes.count, 1)
    }

    func testDeletedAndTurnedPagesSurviveARestart() async throws {
        var window = await start()
        let id = window.library.createNotebook(title: "Notes", cover: nil, in: nil, pages: [EditorDocument.firstPage])
        await window.open(id)
        var editor = try XCTUnwrap(window.editor)
        let first = editor.page.id
        editor.addPage()
        editor.inkInput(didFinish: stroke(150))
        let second = editor.page.id, size = editor.page.size
        editor.deletePage(second)
        editor.turnPages([first])
        await window.library.flush()

        window = await start()
        await window.open(id)
        editor = try XCTUnwrap(window.editor)
        XCTAssertEqual(editor.page.size, CGSize(width: size.height, height: size.width))
        XCTAssertEqual(editor.page.paper.quarterTurns, 1)
        editor.recoverPages([second])
        XCTAssertEqual(editor.document.pages.map(\.id), [first, second])
        editor.goToPage(1)
        XCTAssertEqual(editor.page.strokes.count, 1)
    }

    func testANotebookIsOpenInOneWindow() async throws {
        let window = await start()
        let other = AppWindow(library: window.library)
        let id = window.library.createNotebook(title: "Notes", cover: nil, in: nil, pages: [EditorDocument.firstPage])
        await window.open(id)
        window.editor?.inkInput(didFinish: stroke(100))
        await other.open(id)
        XCTAssertNil(window.editor)
        XCTAssertTrue(window.showsLibrary)
        XCTAssertEqual(other.editor?.page.strokes.count, 1)
        window.library.moveToTrash(folders: [], notebooks: [id])
        XCTAssertNil(other.editor)
    }
}
