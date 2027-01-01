import CoreContracts
import Observation
import UIKit

/// The ticked pages of the page overview.
struct PageTicks: Equatable {
    private(set) var ids: Set<PageID> = []

    init(_ ids: Set<PageID> = []) { self.ids = ids }

    var title: String { ids.isEmpty ? "Select pages" : "\(ids.count) selected" }

    mutating func toggle(_ id: PageID) { if ids.remove(id) == nil { ids.insert(id) } }

    func hasAll(of shown: [PageID]) -> Bool { !shown.isEmpty && ids.isSuperset(of: shown) }

    /// Ticks everything that is shown, or nothing when all of it is ticked already.
    mutating func toggleAll(of shown: [PageID]) { ids = hasAll(of: shown) ? [] : Set(shown) }

    /// Nothing out of sight stays ticked.
    mutating func keep(_ shown: [PageID]) { ids.formIntersection(shown) }
}

/// Where copied or moved pages go.
enum PagePlace: Equatable {
    case afterCurrent, end
    case notebook(NotebookID)
}

/// Says for a moment what happened to pages.
struct PageNotice: Identifiable {
    /// What it takes to bring deleted pages back.
    struct Deletion {
        let pages: Set<PageID>
        let bookmarks: Set<PageID>
        /// The page that was on screen, when it was one of them.
        let current: PageID?
    }

    let id = UUID()
    let document: EditorDocument
    let text: String
    /// Offers to undo when set.
    let deletion: Deletion?
}

/// How far work on many pages has come.
struct PageProgress: Equatable {
    /// Such as "Turning".
    let verb: String
    let done: Int
    let total: Int

    var text: String { "\(verb) pages: \(done) of \(total)" }
}

/// Selecting, turning, copying, moving and deleting pages. Shared by the page panel and its overview.
@MainActor
@Observable
final class PageManager {
    enum Outcome: Equatable {
        case done, cancelled
        case failed(String)
    }

    /// Nil while nothing is being selected.
    private(set) var ticks: PageTicks?
    /// Quarter turns made here. Lets a thumbnail turn while its new picture is on the way.
    private(set) var turns: [PageID: Int] = [:]
    private var latestNotice: PageNotice?
    /// Nil unless many pages are being changed right now.
    private(set) var progress: PageProgress?
    /// More pages than this are changed one after another, so that the app can still be used meanwhile.
    static let atOnce = 8

    nonisolated static func count(_ pages: Int) -> String { pages == 1 ? "1 page" : "\(pages) pages" }

    // MARK: Selecting

    func startSelecting(with id: PageID? = nil) { ticks = PageTicks(id.map { Set([$0]) } ?? []) }
    func stopSelecting() { ticks = nil }
    /// For a moment after selecting, a quick second tap on the action bar must not open the page behind it.
    var justStopped: Bool { ContinuousClock.now - stopped < .milliseconds(400) }
    @ObservationIgnored private var stopped = ContinuousClock.now - .seconds(1)
    func toggle(_ id: PageID) { ticks?.toggle(id) }
    func toggleAll(of shown: [PageID]) { ticks?.toggleAll(of: shown) }
    func keepTicks(_ shown: [PageID]) { ticks?.keep(shown) }

    /// Selecting ends once something was done with exactly the ticked pages.
    private func finish(_ ids: Set<PageID>) {
        guard ticks?.ids == ids else { return }
        stopped = .now
        ticks = nil
    }

    // MARK: Notices

    func notice(in document: EditorDocument) -> PageNotice? {
        latestNotice.flatMap { $0.document === document ? $0 : nil }
    }

    func hideNotice(_ id: UUID) { if latestNotice?.id == id { latestNotice = nil } }

    private func show(_ text: String, in document: EditorDocument, deletion: PageNotice.Deletion? = nil) {
        latestNotice = PageNotice(document: document, text: text, deletion: deletion)
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    // MARK: Changing pages

    /// A quarter clockwise.
    func turn(_ ids: Set<PageID>, in model: EditorModel) {
        guard ids.count > Self.atOnce else { return turnNow(ids, in: model) }
        workThrough(ids, in: model, verb: "Turning") { self.turnNow([$0], in: model) }
    }

    private func turnNow(_ ids: Set<PageID>, in model: EditorModel) {
        model.turnPages(ids)
        for id in ids where !model.document.unreadable.contains(id) { turns[id, default: 0] += 1 }
    }

    /// Reads each page off the main thread, and takes a short break after it.
    private func workThrough(_ ids: Set<PageID>, in model: EditorModel, verb: String,
                             step: @escaping @MainActor (PageID) -> Void) {
        guard progress == nil else { return }
        let document = model.document, order = document.inOrder(ids)
        progress = PageProgress(verb: verb, done: 0, total: order.count)
        Task {
            for (i, id) in order.enumerated() {
                await document.prepare(id)
                guard model.document === document else {
                    show("Stopped after \(i) of \(Self.count(order.count)).", in: document)
                    break
                }
                if document.index(of: id) != nil { step(id) }
                progress = PageProgress(verb: verb, done: i + 1, total: order.count)
                try? await Task.sleep(for: .milliseconds(1))
            }
            progress = nil
        }
    }

    /// Like `EditorModel.copies`, but many pages do not hold up the app. Nil when another notebook came to the front.
    private func copies(of ids: Set<PageID>, in model: EditorModel) async -> [PageDocument]? {
        guard ids.count > Self.atOnce else { return model.copies(of: ids) }
        let document = model.document
        var all: [PageDocument] = []
        for id in document.inOrder(ids) {
            await document.prepare(id)
            guard model.document === document else { return nil }
            all += model.copies(of: [id])
            try? await Task.sleep(for: .milliseconds(1))
        }
        return model.document === document ? all : nil
    }

    /// Each copy lands right after its page.
    func duplicate(_ ids: Set<PageID>, in model: EditorModel) {
        // The bar still takes a second tap while it goes away.
        guard !justStopped, progress == nil else { return }
        if ids.count > Self.atOnce {
            workThrough(ids, in: model, verb: "Duplicating") { model.duplicatePage($0) }
        } else {
            for id in model.document.inOrder(ids) { model.duplicatePage(id) }
        }
        finish(ids)
    }

    func delete(_ ids: Set<PageID>, in model: EditorModel) {
        let document = model.document
        guard !ids.isEmpty, document.keepsAPage(without: ids) else { return }
        let deletion = PageNotice.Deletion(pages: ids, bookmarks: document.bookmarks.intersection(ids),
                                           current: ids.contains(model.page.id) ? model.page.id : nil)
        model.deletePages(ids)
        finish(ids)
        show("Deleted. Find \(ids.count == 1 ? "it" : "them") under Deleted pages.", in: document, deletion: deletion)
    }

    func undoDeletion(in model: EditorModel) {
        let document = model.document
        guard let deletion = notice(in: document)?.deletion else { return }
        latestNotice = nil
        model.recoverPages(deletion.pages)
        for id in deletion.bookmarks where document.index(of: id) != nil && !document.bookmarks.contains(id) {
            document.toggleBookmark(id)
        }
        if let current = deletion.current, let index = document.index(of: current) { model.goToPage(index) }
    }

    /// Copies pages, or moves them. Moved pages leave this notebook only once they are safe in the other one.
    func send(_ ids: Set<PageID>, to place: PagePlace, moving: Bool, in model: EditorModel,
              library: LibraryModel?) async -> Outcome {
        let document = model.document
        guard !ids.isEmpty, !moving || document.keepsAPage(without: ids) else { return .cancelled }
        if case .notebook(let id) = place {
            guard let library else { return .failed("The library is not open.") }
            return await send(ids, to: id, of: library, moving: moving, in: model)
        }
        if moving {
            rearrange(document.inOrder(ids), after: place == .afterCurrent ? model.page.id : nil, in: model)
            finish(ids)
            show("\(Self.count(ids.count)) moved.", in: document)
            return .done
        }
        guard let copies = await copies(of: ids, in: model) else { return .cancelled }
        guard !copies.isEmpty else { return Self.unreadable }
        document.insert(copies, at: place == .afterCurrent ? document.currentIndex + 1 : document.pages.count)
        finish(ids)
        show("\(Self.count(copies.count)) copied.", in: document)
        return .done
    }

    private static let unreadable = Outcome.failed("These pages could not be read, so they were left alone.")

    private func send(_ ids: Set<PageID>, to target: NotebookID, of library: LibraryModel, moving: Bool,
                      in model: EditorModel) async -> Outcome {
        let document = model.document
        guard await library.unlock(target, reason: "Add pages to a locked notebook") else { return .cancelled }
        guard model.document === document else { return .cancelled }
        guard let copies = await copies(of: ids, in: model) else { return .cancelled }
        // Damaged pages are not copied, so they must not go either.
        let copied = ids.subtracting(document.unreadable)
        guard !copies.isEmpty, !copied.isEmpty else { return Self.unreadable }
        // What the outline says about a page moves along with it.
        let pairs = Array(zip(document.inOrder(copied), copies.map(\.id)))
        let marks = moving ? Set(pairs.filter { document.bookmarks.contains($0.0) }.map(\.1)) : []
        let titles = moving ? pairs.reduce(into: [PageID: String]()) { $0[$1.1] = document.outline[$1.0] } : [:]
        guard await library.append(copies, to: target, bookmarks: marks, titles: titles) else {
            // Shown here, because the library's own alert is hidden behind this screen.
            let reason = library.problem ?? "The pages could not be saved."
            library.problem = nil
            return .failed("\(reason) Nothing was removed from this notebook.")
        }
        let title = library.notebook(target)?.title ?? "the other notebook"
        if moving {
            // Another window may have taken the notebook over in the meantime.
            guard model.document === document, document.keepsAPage(without: copied) else {
                return .failed("The pages were copied, but they are still in this notebook too.")
            }
            model.deletePages(copied)
        }
        finish(ids)
        var text = "\(Self.count(copied.count)) \(moving ? "moved" : "copied") to \u{201C}\(title)\u{201D}."
        let left = ids.count - copied.count
        if left > 0 { text += " \(Self.count(left)) could not be read." }
        show(text, in: document)
        return .done
    }

    /// Puts the pages one after another behind `anchor`, or at the end.
    private func rearrange(_ ids: [PageID], after anchor: PageID?, in model: EditorModel) {
        let document = model.document
        guard let anchor else {
            for id in ids { model.movePage(id, to: document.pages.count) }
            return
        }
        var last = anchor
        for id in ids where id != anchor {
            guard let from = document.index(of: id), let to = document.index(of: last) else { continue }
            // Taking the page out first moves everything behind it forward by one.
            model.movePage(id, to: from < to ? to : to + 1)
            last = id
        }
    }
}

extension EditorDocument {
    /// Unlike the page itself, this does not change with every stroke.
    var currentPageID: PageID? { pages.indices.contains(currentIndex) ? pages[currentIndex].id : nil }

    func keepsAPage(without ids: Set<PageID>) -> Bool { pages.contains { !ids.contains($0.id) } }

    func inOrder(_ ids: Set<PageID>) -> [PageID] { pages.map(\.id).filter(ids.contains) }

    func shownPages(onlyBookmarks: Bool) -> [PageInfo] {
        onlyBookmarks ? pages.filter { bookmarks.contains($0.id) } : pages
    }
}

/// A notebook that pages can go to.
struct NotebookTarget: Identifiable, Equatable {
    let id: NotebookID
    let title: String
    let folder: String
    let isLocked: Bool
}

extension LibraryModel {
    /// Last edited first. Leaves out the trash.
    func pageTargets(except open: NotebookID, matching search: String) -> [NotebookTarget] {
        let words = search.split(separator: " ")
        return reachable.filter { $0.id != open }.sorted { $0.edited > $1.edited }.compactMap { info in
            let folders = path(to: info.folder).map(\.name)
            let target = NotebookTarget(id: info.id, title: info.title,
                                        folder: folders.isEmpty ? "Documents" : folders.joined(separator: " \u{203A} "),
                                        isLocked: info.isLocked)
            let text = "\(target.title) \(target.folder)"
            return words.allSatisfy { text.localizedStandardContains($0) } ? target : nil
        }
    }
}

enum PageGridLayout {
    static let spacing: CGFloat = 14
    static let padding: CGFloat = 12

    static func columns(for width: CGFloat) -> Int { width < 500 ? 2 : 4 }

    /// Height over width of the room each page gets: enough for the tallest one. All pages share it,
    /// so that turning a page moves nothing around it.
    static func slotRatio(for pages: [PageInfo]) -> CGFloat {
        let tallest = pages.map { $0.size.height / max($0.size.width, 1) }.max() ?? 1.414
        return min(max(tallest, 0.6), 1.5)
    }

    /// The largest size with the page's proportions that fits.
    static func fitted(_ page: CGSize, in room: CGSize) -> CGSize {
        guard page.width > 0, page.height > 0 else { return .zero }
        let scale = max(min(room.width / page.width, room.height / page.height), 0)
        return CGSize(width: page.width * scale, height: page.height * scale)
    }
}

enum PageDateWords {
    static func deleted(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return "Deleted today"
        case 1: return "Deleted yesterday"
        case 2...6: return "Deleted \(days) days ago"
        default:
            let style = Date.FormatStyle(locale: Locale(identifier: "en_GB"), calendar: calendar,
                                         timeZone: calendar.timeZone)
            return "Deleted on \(date.formatted(style.day().month(.wide).year()))"
        }
    }
}
