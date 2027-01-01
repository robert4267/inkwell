import CoreContracts
import CoreGraphics
import Foundation
import InkEngine
import Observation
import UIKit

/// An open notebook. Only the pages in use are in memory, and every change goes to the session at once.
@MainActor
@Observable
final class EditorDocument: Identifiable {
    private static let pagesInMemory = 7

    let id: NotebookID
    var title: String { didSet { if title != oldValue { didRename?(title) } } }
    private(set) var pages: [PageInfo]
    private(set) var bookmarks: Set<PageID>
    private(set) var outline: [PageID: String]
    /// Oldest first.
    private(set) var deleted: [NotebookOutline.DeletedPage]
    /// Index of the page last looked at.
    var currentIndex: Int { didSet { if currentIndex != oldValue { saveOutline() } } }
    /// Counts the changes of each page, so that its picture knows when to redraw.
    private(set) var revisions: [PageID: Int] = [:]

    @ObservationIgnored var history: [PageID: UndoStack] = [:]
    @ObservationIgnored var didRename: ((String) -> Void)?
    /// Something in the notebook changed.
    @ObservationIgnored var didChange: (() -> Void)?
    @ObservationIgnored let session: any NotebookSession
    @ObservationIgnored var pictures = PagePictures()
    @ObservationIgnored private var contents: [PageID: PageDocument] = [:]
    /// Most recently used last.
    @ObservationIgnored private var recent: [PageID] = []

    init(id: NotebookID, title: String, session: any NotebookSession) {
        let saved = session.outline
        precondition(!saved.pages.isEmpty, "a notebook has at least one page")
        self.id = id
        self.title = title
        self.session = session
        pages = saved.pages
        bookmarks = saved.bookmarks
        outline = saved.titles
        deleted = saved.deleted
        currentIndex = saved.currentPage.flatMap { page in saved.pages.firstIndex { $0.id == page } } ?? 0
    }

    /// Lives in memory only.
    static func temporary(title: String, pages: [PageDocument]? = nil) -> EditorDocument {
        EditorDocument(id: NotebookID(), title: title, session: MemorySession(pages: pages ?? [firstPage]))
    }

    static var firstPage: PageDocument {
        PageDocument(size: CGSize(width: 595.28, height: 841.89),
                     paper: Paper(template: PaperTemplate(kind: .ruledWide)))
    }

    func index(of id: PageID) -> Int? { pages.firstIndex { $0.id == id } }

    // MARK: Content

    /// Blank when the page cannot be read. The file stays as it is.
    func content(of info: PageInfo) -> PageDocument {
        if let known = contents[info.id] {
            touch(info.id)
            return known
        }
        let page: PageDocument
        do {
            page = try session.page(info.id)
        } catch {
            unreadable.insert(info.id)
            return PageDocument(id: info.id, size: info.size)
        }
        keep(page)
        return page
    }

    /// Pages whose file is damaged. They are shown blank and cannot be changed.
    private(set) var unreadable: Set<PageID> = []

    /// Reads the pages beside the current one ahead of time.
    func prepareNeighbours() {
        for i in [currentIndex + 1, currentIndex - 1] where pages.indices.contains(i) {
            let id = pages[i].id
            Task { await prepare(id) }
        }
    }

    /// Reads a page off the main thread, so that working on it right after does not hold up the app.
    func prepare(_ id: PageID) async {
        guard contents[id] == nil, !unreadable.contains(id) else { return }
        let revision = revisions[id]
        guard let page = await Self.read(id, from: session), contents[id] == nil, revisions[id] == revision,
              index(of: id) != nil else { return }
        keep(page)
    }

    /// For pictures. Does not keep the page in memory.
    func contentInBackground(of id: PageID) async -> PageDocument? {
        if let known = contents[id] { return known }
        return await Self.read(id, from: session)
    }

    private nonisolated static func read(_ id: PageID, from session: any NotebookSession) async -> PageDocument? {
        try? session.page(id)
    }

    private func keep(_ page: PageDocument) {
        contents[page.id] = page
        touch(page.id)
        while recent.count > Self.pagesInMemory { contents[recent.removeFirst()] = nil }
    }

    private func touch(_ id: PageID) {
        recent.removeAll { $0 == id }
        recent.append(id)
    }

    // MARK: Changes

    func update(_ page: PageDocument, after edit: PageEdit) {
        guard let i = index(of: page.id), !unreadable.contains(page.id) else { return }
        keep(page)
        session.record(edit, page: page)
        revisions[page.id, default: 0] += 1
        let info = PageInfo(page)
        if pages[i] != info {
            pages[i] = info
            saveOutline()
        }
        didChange?()
    }

    /// Replaces a page as a whole. Its undo steps no longer fit, unless the caller changes them too.
    func rewrite(_ page: PageDocument) {
        guard let i = index(of: page.id), !unreadable.contains(page.id) else { return }
        keep(page)
        session.write(page)
        history[page.id] = nil
        revisions[page.id, default: 0] += 1
        pages[i] = PageInfo(page)
        saveOutline()
        didChange?()
    }

    func insert(_ new: [PageDocument], at index: Int) {
        for page in new {
            keep(page)
            session.write(page)
        }
        pages.insert(contentsOf: new.map(PageInfo.init), at: min(max(index, 0), pages.count))
        saveOutline()
        didChange?()
    }

    /// Moves pages to the deleted ones. At least one page stays.
    func remove(_ ids: Set<PageID>) {
        let gone = pages.enumerated().filter { ids.contains($1.id) }
        guard !gone.isEmpty, gone.count < pages.count else { return }
        let now = Date()
        deleted += gone.map { .init(page: $1, index: $0, date: now) }
        pages.removeAll { ids.contains($0.id) }
        // Bookmarks and titles stay, in case the page is recovered.
        for id in ids { history[id] = nil }
        saveOutline()
        didChange?()
    }

    /// Puts deleted pages back where they were, as far as that place still exists.
    func recover(_ ids: Set<PageID>) {
        // The last deletion is undone first, because its places count without the pages deleted before it.
        let back = deleted.filter { ids.contains($0.id) }
            .sorted { $0.date != $1.date ? $0.date > $1.date : $0.index < $1.index }
        for page in back {
            pages.insert(page.page, at: min(page.index, pages.count))
        }
        deleted.removeAll { ids.contains($0.id) }
        saveOutline()
        didChange?()
    }

    /// Cannot be undone.
    func eraseDeleted(_ ids: Set<PageID>) {
        let gone = deleted.map(\.id).filter(ids.contains)
        deleted.removeAll { ids.contains($0.id) }
        for id in gone {
            outline[id] = nil
            bookmarks.remove(id)
            contents[id] = nil
            recent.removeAll { $0 == id }
        }
        saveOutline()
        session.erase(gone)
        didChange?()
    }

    func move(_ id: PageID, to target: Int) {
        guard let i = index(of: id) else { return }
        let page = pages.remove(at: i)
        pages.insert(page, at: min(max(target, 0), pages.count))
        saveOutline()
        didChange?()
    }

    /// The pages take the place of `target`, in their order. False when there is nothing to move.
    func move(_ ids: Set<PageID>, onto target: PageID) -> Bool {
        let moving = pages.filter { ids.contains($0.id) }
        guard !ids.contains(target), let first = moving.first, let from = index(of: first.id),
              let to = index(of: target) else { return false }
        var rest = pages.filter { !ids.contains($0.id) }
        guard let place = rest.firstIndex(where: { $0.id == target }) else { return false }
        rest.insert(contentsOf: moving, at: from < to ? place + 1 : place)
        pages = rest
        saveOutline()
        didChange?()
        return true
    }

    func toggleBookmark(_ id: PageID) {
        if bookmarks.remove(id) == nil { bookmarks.insert(id) }
        saveOutline()
        didChange?()
    }

    /// Nil or an empty title removes the page from the outline.
    func setOutline(_ title: String?, for id: PageID) {
        let title = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        outline[id] = title?.isEmpty == false ? title : nil
        saveOutline()
        didChange?()
    }

    private func saveOutline() {
        session.save(NotebookOutline(pages: pages, bookmarks: bookmarks, titles: outline, deleted: deleted,
                                     currentPage: pages.indices.contains(currentIndex) ? pages[currentIndex].id : nil))
    }
}

/// Small pictures of pages, each good until its page changes. The least recently used ones go first.
struct PagePictures {
    private struct Entry {
        let revision: Int
        let pixels: Int
        let image: UIImage
    }

    /// About 0.5 MB each. More than fit on the screen twice.
    private static let limit = 80
    private var entries: [PageID: Entry] = [:]
    /// Most recently used last.
    private var recent: [PageID] = []

    mutating func image(of id: PageID, revision: Int, pixels: Int) -> UIImage? {
        guard let entry = entries[id], entry.revision == revision, entry.pixels >= pixels else { return nil }
        touch(id)
        return entry.image
    }

    mutating func keep(_ image: UIImage, of id: PageID, revision: Int, pixels: Int) {
        entries[id] = Entry(revision: revision, pixels: pixels, image: image)
        touch(id)
        while recent.count > Self.limit { entries[recent.removeFirst()] = nil }
    }

    private mutating func touch(_ id: PageID) {
        recent.removeAll { $0 == id }
        recent.append(id)
    }
}

/// The notebooks open as tabs in one window.
@MainActor
@Observable
final class Workspace {
    private(set) var documents: [EditorDocument]
    private(set) var active: EditorDocument

    init(_ first: EditorDocument) {
        documents = [first]
        active = first
    }

    /// Opens a tab when the notebook has none yet.
    func select(_ document: EditorDocument) {
        if !documents.contains(where: { $0 === document }) { documents.append(document) }
        active = document
    }

    /// The last tab stays open.
    func close(_ document: EditorDocument) {
        guard documents.count > 1, let i = documents.firstIndex(where: { $0 === document }) else { return }
        documents.remove(at: i)
        if active === document { active = documents[min(i, documents.count - 1)] }
    }
}
