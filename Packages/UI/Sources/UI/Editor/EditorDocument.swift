import CoreContracts
import CoreGraphics
import Foundation
import InkEngine
import Observation

/// An open notebook. Kept in memory only until storage arrives in Slice 5.
@MainActor
@Observable
final class EditorDocument: Identifiable {
    let id = NotebookID()
    var title: String
    private(set) var pages: [PageDocument]
    private(set) var bookmarks: Set<PageID> = []
    private(set) var outline: [PageID: String] = [:]
    /// Index of the page last looked at.
    var currentIndex = 0
    @ObservationIgnored var history: [PageID: UndoStack] = [:]

    init(title: String, pages: [PageDocument]) {
        precondition(!pages.isEmpty, "a notebook has at least one page")
        self.title = title
        self.pages = pages
    }

    func index(of id: PageID) -> Int? { pages.firstIndex { $0.id == id } }

    func update(_ page: PageDocument) {
        guard let i = index(of: page.id) else { return }
        pages[i] = page
    }

    func insert(_ page: PageDocument, at index: Int) {
        pages.insert(page, at: min(max(index, 0), pages.count))
    }

    /// The last remaining page stays.
    func remove(_ id: PageID) {
        guard pages.count > 1, let i = index(of: id) else { return }
        pages.remove(at: i)
        bookmarks.remove(id)
        outline[id] = nil
        history[id] = nil
    }

    func move(_ id: PageID, to target: Int) {
        guard let i = index(of: id) else { return }
        let page = pages.remove(at: i)
        pages.insert(page, at: min(max(target, 0), pages.count))
    }

    func toggleBookmark(_ id: PageID) {
        if bookmarks.remove(id) == nil { bookmarks.insert(id) }
    }

    /// Nil or an empty title removes the page from the outline.
    func setOutline(_ title: String?, for id: PageID) {
        outline[id] = title?.isEmpty == false ? title : nil
    }
}

/// The notebooks open as tabs in one window.
@MainActor
@Observable
final class Workspace {
    private(set) var documents: [EditorDocument]
    private(set) var active: EditorDocument

    init() {
        let first = Workspace.newDocument(title: "Notebook 1")
        documents = [first]
        active = first
    }

    func select(_ document: EditorDocument) { active = document }

    @discardableResult
    func addDocument() -> EditorDocument {
        let new = Workspace.newDocument(title: "Notebook \(documents.count + 1)")
        documents.append(new)
        active = new
        return new
    }

    /// The last tab stays open.
    func close(_ document: EditorDocument) {
        guard documents.count > 1, let i = documents.firstIndex(where: { $0 === document }) else { return }
        documents.remove(at: i)
        if active === document { active = documents[min(i, documents.count - 1)] }
    }

    private static func newDocument(title: String) -> EditorDocument {
        EditorDocument(title: title, pages: [
            PageDocument(size: CGSize(width: 595, height: 842),
                         paper: Paper(template: PaperTemplate(kind: .ruledWide))),
        ])
    }
}
