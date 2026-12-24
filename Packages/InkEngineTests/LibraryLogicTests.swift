import CoreContracts
import SwiftUI
@testable import UI
import UIKit
import XCTest

@MainActor
final class LibraryLogicTests: XCTestCase {
    private func makeState() async throws -> LibraryState {
        let name = "LibraryLogicTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let window = AppWindow(library: LibraryModel(store: MemoryLibrary()))
        await window.library.load()
        return LibraryState(window: window, defaults: defaults)
    }

    @discardableResult
    private func add(_ title: String, to state: LibraryState, in folder: FolderID? = nil, edited: Double = 0) -> NotebookID {
        let id = state.library.createNotebook(title: title, cover: CoverDesign(), in: folder,
                                              pages: [EditorDocument.firstPage])
        state.library.change(id) { $0.edited = Date(timeIntervalSince1970: edited) }
        return id
    }

    private func addFolder(_ name: String, to state: LibraryState, in parent: FolderID? = nil) -> FolderID {
        state.library.createFolder(name: name, look: FolderLook(), in: parent)
    }

    // MARK: Sorting and search

    func testSorting() {
        func note(_ title: String, made: Double, edited: Double) -> NotebookInfo {
            NotebookInfo(title: title, created: Date(timeIntervalSince1970: made), edited: Date(timeIntervalSince1970: edited))
        }
        let contents = LibraryContents(
            folders: [LibraryFolder(name: "Zoo", created: Date(timeIntervalSince1970: 9)),
                      LibraryFolder(name: "art", created: Date(timeIntervalSince1970: 1))],
            notebooks: [note("Page 10", made: 3, edited: 4), note("page 2", made: 1, edited: 9), note("Atlas", made: 2, edited: 4)])
        func names(_ sort: LibrarySort) -> [String] { sort.entries(of: contents).map(\.name) }
        XCTAssertEqual(names(.name), ["art", "Zoo", "Atlas", "page 2", "Page 10"])
        XCTAssertEqual(names(.made), ["Zoo", "art", "Page 10", "Atlas", "page 2"])
        XCTAssertEqual(names(.edited), ["Zoo", "art", "page 2", "Atlas", "Page 10"], "same dates go by name")
    }

    func testSortingAndViewAreRemembered() async throws {
        let state = try await makeState()
        state.sort = .name
        state.isList = true
        let next = LibraryState(window: AppWindow(library: state.library),
                                defaults: try XCTUnwrap(UserDefaults(suiteName: "LibraryLogicTests")))
        XCTAssertEqual(next.sort, .name)
        XCTAssertTrue(next.isList)
    }

    func testSearchLeavesOutTheTrash() async throws {
        let state = try await makeState()
        let folder = addFolder("Résumé drafts", to: state)
        let inside = add("Draft one", to: state, in: folder)
        add("Biology", to: state)
        state.show(.search)
        XCTAssertTrue(state.entries.isEmpty, "nothing is asked for yet")
        state.query = "draft"
        XCTAssertEqual(state.entries.map(\.id), [.folder(folder), .notebook(inside)])
        state.query = "resume"
        XCTAssertEqual(state.entries.map(\.id), [.folder(folder)])
        await state.trash(LibraryPicks(folders: [folder]))
        state.query = "draft"
        XCTAssertTrue(state.entries.isEmpty, "what a trashed folder holds is in the trash too")
    }

    // MARK: Moving

    func testAFolderDoesNotGoIntoItself() async throws {
        let state = try await makeState()
        let outer = addFolder("Outer", to: state), inner = addFolder("Inner", to: state, in: outer)
        let other = addFolder("Other", to: state)
        XCTAssertFalse(state.move(LibraryPicks(folders: [outer]), to: outer))
        XCTAssertFalse(state.move(LibraryPicks(folders: [outer]), to: inner))
        XCTAssertNil(state.library.folder(outer)?.parent)
        XCTAssertNil(state.toast)
        XCTAssertEqual(MoveSheet.places(for: LibraryPicks(folders: [outer]), in: state.library).map(\.id), [nil, other])
        let all = MoveSheet.places(for: LibraryPicks(), in: state.library)
        XCTAssertEqual(all.map(\.id), [nil, other, outer, inner], "by name, each followed by what is in it")
        XCTAssertEqual(all.map(\.depth), [0, 1, 1, 2])
    }

    func testUndoPutsEverythingBackWhereItWas() async throws {
        let state = try await makeState()
        let from = addFolder("From", to: state), to = addFolder("To", to: state)
        let a = add("A", to: state, in: from), b = add("B", to: state)
        XCTAssertTrue(state.move(LibraryPicks(notebooks: [a, b]), to: to))
        XCTAssertEqual(state.library.notebooks(in: to).count, 2)
        try XCTUnwrap(state.toast?.action).run()
        XCTAssertEqual(state.library.notebook(a)?.folder, from)
        XCTAssertNil(try XCTUnwrap(state.library.notebook(b)).folder)
    }

    func testUndoOfDuplicatesAndFolderSets() async throws {
        let state = try await makeState()
        let a = add("A", to: state)
        await state.duplicate([a])
        XCTAssertEqual(state.library.contents.notebooks.map(\.title), ["A", "A copy"])
        try XCTUnwrap(state.toast?.action).run()
        XCTAssertEqual(state.library.contents.notebooks.map(\.id), [a])

        let set = try XCTUnwrap(FolderSet.all.first)
        state.add(set)
        XCTAssertEqual(state.library.contents.folders.map(\.name), set.folders.reversed().map(\.name))
        let used = try XCTUnwrap(state.library.contents.folders.first?.id)
        let undo = try XCTUnwrap(state.toast?.action)
        state.library.move(folders: [], notebooks: [a], to: used)
        undo.run()
        XCTAssertEqual(state.library.contents.folders.map(\.id), [used], "a folder in use stays")
    }

    // MARK: Trash

    func testRestoringWhenTheFolderIsGone() async throws {
        let state = try await makeState()
        let folder = addFolder("Folder", to: state)
        let note = add("Note", to: state, in: folder)
        await state.trash(LibraryPicks(notebooks: [note]))
        await state.deleteForever(LibraryPicks(folders: [folder]))
        XCTAssertNotNil(state.library.notebook(note)?.trashed, "it was thrown away by itself, so it stays in the trash")
        state.restore(LibraryPicks(notebooks: [note]))
        XCTAssertNil(try XCTUnwrap(state.library.notebook(note)).folder, "its folder is gone")
        await state.deleteForever(LibraryPicks(notebooks: [note]))

        let second = addFolder("Second", to: state)
        let kept = add("Kept", to: state, in: second)
        await state.trash(LibraryPicks(notebooks: [kept]))
        await state.trash(LibraryPicks(folders: [second]))
        state.restore(LibraryPicks(notebooks: [kept]))
        XCTAssertNil(try XCTUnwrap(state.library.notebook(kept)).folder, "its folder is still in the trash")
        XCTAssertEqual(state.library.reachable.map(\.id), [kept])
    }

    func testTrashListsAFolderOnceAndEmpties() async throws {
        let state = try await makeState()
        let folder = addFolder("Folder", to: state)
        add("Inside", to: state, in: folder)
        let kept = add("Kept", to: state)
        state.show(folder)
        await state.trash(LibraryPicks(folders: [folder]))
        XCTAssertNil(state.place, "the folder on screen is gone")
        state.show(.trash)
        XCTAssertEqual(state.entries.map(\.id), [.folder(folder)])
        await state.emptyTrash()
        XCTAssertEqual(state.library.contents.notebooks.map(\.id), [kept])
        XCTAssertTrue(state.library.contents.folders.isEmpty)
        await state.library.flush()
        let stored = try await state.library.store.contents().library
        XCTAssertEqual(stored.notebooks.map(\.id), [kept])
        XCTAssertTrue(stored.folders.isEmpty)
    }

    // MARK: Selecting and making

    func testSelectModeTicksInsteadOfOpening() async throws {
        let state = try await makeState()
        let folder = addFolder("Folder", to: state), note = add("Note", to: state)
        state.selection = LibraryPicks()
        for entry in state.entries { state.choose(entry) }
        XCTAssertEqual(state.selection, LibraryPicks(folders: [folder], notebooks: [note]))
        XCTAssertNil(state.place)
        state.toggleFavorite([note])
        XCTAssertTrue(try XCTUnwrap(state.library.notebook(note)).isFavorite)
        XCTAssertNil(state.selection)
        state.toggleFavorite([note])
        XCTAssertFalse(try XCTUnwrap(state.library.notebook(note)).isFavorite)
    }

    func testNewThingsGoIntoTheFolderOnScreen() async throws {
        let state = try await makeState()
        let folder = addFolder("Folder", to: state)
        state.show(folder)
        state.createNotebook(title: "  ", cover: nil, page: EditorDocument.firstPage)
        let made = try XCTUnwrap(state.library.notebooks(in: folder).first)
        XCTAssertEqual(made.title, "Untitled notebook")
        state.createQuickNote()
        XCTAssertEqual(state.library.notebooks(in: folder).count, 1, "a second quick tap makes nothing")
        while state.isOpening { try await Task.sleep(for: .milliseconds(10)) }
        state.show(.favorites)
        state.createNotebook(title: "Top", cover: nil, page: EditorDocument.firstPage)
        XCTAssertEqual(state.library.notebooks(in: nil).map(\.title), ["Top"])
    }

    func testAPictureFillsItsPage() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 100)).image { drawing in
            UIColor.red.setFill()
            drawing.fill(CGRect(x: 0, y: 0, width: 300, height: 100))
        }
        let data = try XCTUnwrap(image.pngData())
        let page = try XCTUnwrap(PicturePage.make(PageAsset(kind: .image, data: data)))
        XCTAssertGreaterThan(page.size.width, page.size.height)
        let frame = try XCTUnwrap(page.items.first).frame
        XCTAssertEqual(frame.width / frame.height, 3, accuracy: 0.01)
        XCTAssertTrue(CGRect(origin: .zero, size: page.size).contains(frame))
        XCTAssertNil(PicturePage.make(PageAsset(kind: .image, data: Data([1, 2, 3]))))
    }

    func testTheLibraryIsWhereItWasAfterANotebook() {
        let window = AppWindow(library: LibraryModel(store: MemoryLibrary()))
        let state = LibraryState.of(window)
        XCTAssertTrue(LibraryState.of(window) === state)
        XCTAssertFalse(LibraryState.of(AppWindow(library: window.library)) === state)
    }
}
