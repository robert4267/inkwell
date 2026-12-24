import CoreContracts
import Foundation
import Synchronization

/// Keeps a notebook in memory, for tests, screenshots and samples.
final class MemorySession: NotebookSession {
    private struct State {
        var outline: NotebookOutline
        var pages: [PageID: PageDocument]
    }

    struct MissingPage: Error {}

    private let state: Mutex<State>

    init(pages: [PageDocument]) {
        state = Mutex(State(outline: NotebookOutline(pages: pages.map(PageInfo.init)),
                            pages: Dictionary(uniqueKeysWithValues: pages.map { ($0.id, $0) })))
    }

    var outline: NotebookOutline { state.withLock { $0.outline } }

    func page(_ id: PageID) throws -> PageDocument {
        guard let page = state.withLock({ $0.pages[id] }) else { throw MissingPage() }
        return page
    }

    func record(_ edit: PageEdit, page: PageDocument) { write(page) }
    func write(_ page: PageDocument) { state.withLock { $0.pages[page.id] = page } }
    func erase(_ pages: [PageID]) { state.withLock { state in for id in pages { state.pages[id] = nil } } }
    func save(_ outline: NotebookOutline) { state.withLock { $0.outline = outline } }
    func flush() async throws {}
}

actor MemoryLibrary: LibraryStoring {
    struct MissingNotebook: Error {}

    private var library = LibraryContents()
    private var sessions: [NotebookID: MemorySession] = [:]

    func contents() -> (library: LibraryContents, problems: [String]) { (library, []) }

    func save(_ folder: LibraryFolder) {
        library.folders.removeAll { $0.id == folder.id }
        library.folders.append(folder)
    }

    func deleteForever(_ folder: FolderID) { library.folders.removeAll { $0.id == folder } }

    func create(_ notebook: NotebookInfo, pages: [PageDocument]) {
        library.notebooks.append(notebook)
        sessions[notebook.id] = MemorySession(pages: pages)
    }

    func save(_ notebook: NotebookInfo) {
        guard let i = library.notebooks.firstIndex(where: { $0.id == notebook.id }) else { return }
        library.notebooks[i] = notebook
    }

    func duplicate(_ id: NotebookID, as copy: NotebookInfo) throws {
        guard let source = sessions[id] else { throw MissingNotebook() }
        create(copy, pages: try source.outline.pages.map { try source.page($0.id) })
    }

    func deleteForever(_ notebook: NotebookID) {
        library.notebooks.removeAll { $0.id == notebook }
        sessions[notebook] = nil
    }

    func open(_ id: NotebookID) throws -> any NotebookSession {
        guard let session = sessions[id] else { throw MissingNotebook() }
        return session
    }
}
