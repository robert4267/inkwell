import CoreContracts
import CoreGraphics
import Foundation

/// The files of one notebook: `info.json`, `outline.json`, `pages/<uuid>.inkp` with its change log
/// `pages/<uuid>.log`, and `assets/<uuid>`.
struct NotebookFolder: Sendable {
    static let nameExtension = "inknotebook"
    private static let pageExtension = "inkp"
    private static let logExtension = "log"
    private static let damagedExtension = "damaged"

    struct LoadedPage {
        let page: PageDocument
        /// Not everything in the log could be read. The page is as it was before that point.
        let isLogDamaged: Bool
    }

    let url: URL

    var info: URL { url.appending(path: "info.json", directoryHint: .notDirectory) }
    var outline: URL { url.appending(path: "outline.json", directoryHint: .notDirectory) }
    var pages: URL { url.appending(path: "pages", directoryHint: .isDirectory) }
    var assets: URL { url.appending(path: "assets", directoryHint: .isDirectory) }

    func pageFile(_ id: PageID) -> URL { page(id, Self.pageExtension) }
    func logFile(_ id: PageID) -> URL { page(id, Self.logExtension) }

    private func page(_ id: PageID, _ kind: String) -> URL {
        pages.appending(path: "\(id.rawValue.uuidString).\(kind)", directoryHint: .notDirectory)
    }

    func assetFile(_ id: AssetID) -> URL {
        assets.appending(path: id.rawValue.uuidString, directoryHint: .notDirectory)
    }

    var exists: Bool { SafeFile.exists(url) }

    func create() throws {
        for folder in [url, pages, assets] { try SafeFile.createFolder(folder) }
    }

    // MARK: Outline

    func readOutline() throws -> NotebookOutline {
        guard let bytes = try SafeFile.read(outline) else { throw StorageError.damaged }
        let saved = try StorageJSON.decode(OutlineFile.self, from: Data(bytes)).outline
        guard !saved.pages.isEmpty else { throw StorageError.damaged }
        return saved
    }

    func write(_ new: NotebookOutline) throws {
        try SafeFile.write(StorageJSON.encode(OutlineFile(new)), to: outline)
    }

    /// For a list of pages that is damaged or gone. The page files hold no order, so the oldest file comes first.
    /// Deleted pages are back among the others. The damaged list stays under another name.
    func rebuildOutline() throws -> NotebookOutline {
        var found: [(page: PageInfo, made: Date)] = []
        for id in try pageIDs() {
            guard let info = pageInfo(id) else { continue }
            let made = (try? pageFile(id).resourceValues(forKeys: [.creationDateKey]))?.creationDate
            found.append((info, made ?? .distantPast))
        }
        guard !found.isEmpty else { throw StorageError.damaged }
        if SafeFile.exists(outline) {
            let name = "\(outline.lastPathComponent).\(UUID().uuidString).\(Self.damagedExtension)"
            try FileManager.default.copyItem(at: outline, to: url.appending(path: name, directoryHint: .notDirectory))
        }
        let new = NotebookOutline(pages: found.sorted { $0.made < $1.made }.map { $0.page })
        try write(new)
        return new
    }

    /// Of a damaged page at least the size, when its file still tells.
    private func pageInfo(_ id: PageID) -> PageInfo? {
        if let page = try? load(id).page { return PageInfo(page) }
        guard let file = try? Data(contentsOf: pageFile(id), options: .alwaysMapped),
              let head = try? PageCodec.head(of: file), head.id == id else { return nil }
        return PageInfo(id: id, size: head.size, background: head.paper.background)
    }

    /// Adds written pages that `saved` does not name to the deleted ones, where the user can find them.
    /// On a full disk a page may still have fitted when the longer list of pages did not.
    func addingLostPages(to saved: NotebookOutline) throws -> NotebookOutline {
        let known = Set(saved.pages.map(\.id) + saved.deleted.map(\.id))
        var result = saved
        for id in try pageIDs() where !known.contains(id) {
            guard let page = try? load(id).page, !Self.isBlank(page) else { continue }
            result.deleted.append(.init(page: PageInfo(page), index: saved.pages.count))
        }
        return result
    }

    private static func isBlank(_ page: PageDocument) -> Bool {
        page.strokes.isEmpty && page.items.isEmpty && page.paper.template.asset == nil
    }

    // MARK: Pages

    func pageIDs() throws -> [PageID] { try names(in: pages).compactMap { pageID(of: $0, Self.pageExtension) } }

    /// Every asset is mapped, so its bytes are only read when they are needed.
    /// The page still opens when an asset is gone, because its ink matters more than a picture.
    private func resolve(_ asset: PageAsset) -> PageAsset {
        PageAsset(id: asset.id, kind: asset.kind,
                  data: (try? Data(contentsOf: assetFile(asset.id), options: .alwaysMapped)) ?? Data())
    }

    /// The page file and what its log adds.
    func load(_ id: PageID) throws -> LoadedPage {
        guard let bytes = try SafeFile.read(pageFile(id)) else { throw StorageError.missingPage }
        let saved = try PageCodec.decode(bytes, resolve: resolve)
        guard saved.page.id == id else { throw StorageError.damaged }
        guard let logged = try SafeFile.read(logFile(id)) else {
            return LoadedPage(page: saved.page, isLogDamaged: false)
        }
        let log = PageCodec.decodeLog(logged, resolve: resolve)
        // A crash can leave the log of the page file before this one.
        guard log.revision == saved.revision else {
            return LoadedPage(page: saved.page, isLogDamaged: log.isDamaged && log.revision == nil)
        }
        var replay = PageReplay(saved.page)
        for edit in log.edits {
            guard replay.apply(edit) else { return LoadedPage(page: replay.result, isLogDamaged: true) }
        }
        return LoadedPage(page: replay.result, isLogDamaged: log.isDamaged)
    }

    /// Replaces the page file. A log beside it is out of date from then on.
    @discardableResult
    func save(_ page: PageDocument, syncsFolder: Bool = true,
              hook: SaveHook? = nil) throws -> (revision: UInt64, size: Int) {
        for asset in PageCodec.assets(of: page) { try store(asset, syncsFolder: syncsFolder) }
        let revision = UInt64.random(in: 1...UInt64.max)
        let bytes = try PageCodec.encode(page, revision: revision)
        // What replaces the old file must be known to open.
        let copy = try PageCodec.decode(bytes, resolve: { $0 }).page
        guard copy.id == page.id, copy.strokes.map(\.id) == page.strokes.map(\.id),
              copy.items.map(\.id) == page.items.map(\.id) else { throw StorageError.cannotWrite }
        try SafeFile.write(Data(bytes), to: pageFile(page.id), syncsFolder: syncsFolder, hook: hook)
        return (revision, bytes.count)
    }

    /// Nil when the page file cannot be continued by a new log.
    func continuable(_ id: PageID) -> (revision: UInt64, size: Int)? {
        guard !SafeFile.exists(logFile(id)),
              let file = try? Data(contentsOf: pageFile(id), options: .alwaysMapped),
              let head = try? PageCodec.head(of: file), head.id == id else { return nil }
        return (head.revision, file.count)
    }

    func removePage(_ id: PageID) throws {
        try SafeFile.remove(pageFile(id))
        try SafeFile.remove(logFile(id))
    }

    /// Before a page is replaced as a whole: keeps files that cannot be read, under another name.
    func setAsideDamage(_ id: PageID) throws {
        do {
            if try load(id).isLogDamaged { try setAside(logFile(id)) }
        } catch StorageError.missingPage {
            return
        } catch let error as StorageError where error == .damaged || error == .newerVersion {
            try setAside(pageFile(id))
            if SafeFile.exists(logFile(id)) { try setAside(logFile(id)) }
        }
    }

    private func setAside(_ file: URL) throws {
        let name = "\(file.lastPathComponent).\(UUID().uuidString).\(Self.damagedExtension)"
        try FileManager.default.moveItem(at: file, to: pages.appending(path: name, directoryHint: .notDirectory))
    }

    // MARK: Assets

    /// Assets never change, so one that is there is complete.
    func store(_ asset: PageAsset, syncsFolder: Bool = true) throws {
        let file = assetFile(asset.id)
        // Without bytes it was missing already when its page was read.
        guard !asset.data.isEmpty, !SafeFile.exists(file) else { return }
        try SafeFile.write(asset.data, to: file, syncsFolder: syncsFolder)
    }

    /// Of the page file and its log, without reading the page.
    private func usedAssets(by id: PageID) throws -> Set<AssetID> {
        let head = try PageCodec.head(of: Data(contentsOf: pageFile(id), options: .alwaysMapped))
        guard let bytes = try SafeFile.read(logFile(id)) else { return head.assets }
        let log = PageCodec.decodeLog(bytes, resolve: { $0 })
        guard !log.isDamaged else { throw StorageError.damaged }
        return head.assets.union(log.edits.flatMap(\.assets).map(\.id))
    }

    /// Frees the space of assets that no page file or log names. Leaves all of them when a page cannot be read.
    func removeUnusedAssets() throws {
        let stored = try names(in: assets)
        guard !stored.isEmpty else { return }
        var used: Set<String> = []
        for name in try names(in: pages) {
            guard !name.hasSuffix(".\(Self.damagedExtension)") else { return }
            guard let id = pageID(of: name, Self.pageExtension) else { continue }
            for asset in try usedAssets(by: id) { used.insert(asset.rawValue.uuidString) }
        }
        for name in stored where !used.contains(name) {
            try SafeFile.remove(assets.appending(path: name, directoryHint: .notDirectory))
        }
    }

    // MARK: The notebook as a whole

    /// Removes what a crash or an erased page left behind. Only while nobody has the notebook open.
    func tidy(_ outline: NotebookOutline) throws {
        let known = Set(outline.pages.map(\.id) + outline.deleted.map(\.id))
        for name in try names(in: pages) {
            let isDraft = name.hasSuffix(".\(SafeFile.temporaryExtension)")
            let id = pageID(of: name, Self.pageExtension) ?? pageID(of: name, Self.logExtension)
            let isUnknown = id.map { !known.contains($0) && isWorthless($0) } ?? false
            guard isDraft || isUnknown else { continue }
            try SafeFile.remove(pages.appending(path: name, directoryHint: .notDirectory))
        }
        try removeUnusedAssets()
    }

    /// True without a page file, and for a blank page. One that cannot be read may still hold something.
    private func isWorthless(_ id: PageID) -> Bool {
        guard SafeFile.exists(pageFile(id)) else { return true }
        guard let page = try? load(id).page else { return false }
        return Self.isBlank(page)
    }

    /// Copies the pages, not the deleted ones. `target` must have been created.
    func copyPages(to target: NotebookFolder) throws {
        let outline = try readOutline()
        let files = FileManager.default
        for page in outline.pages {
            let pairs = [(pageFile(page.id), target.pageFile(page.id)), (logFile(page.id), target.logFile(page.id))]
            for (from, to) in pairs where SafeFile.exists(from) { try files.copyItem(at: from, to: to) }
        }
        for name in try names(in: assets) where UUID(uuidString: name) != nil {
            try files.copyItem(at: assets.appending(path: name, directoryHint: .notDirectory),
                               to: target.assets.appending(path: name, directoryHint: .notDirectory))
        }
        let kept = Set(outline.pages.map(\.id))
        try target.write(NotebookOutline(pages: outline.pages, bookmarks: outline.bookmarks.intersection(kept),
                                         titles: outline.titles.filter { kept.contains($0.key) },
                                         currentPage: outline.currentPage))
    }

    /// True when `other` holds nothing that is not here: the same pages in the same order with the same content.
    func covers(_ other: NotebookFolder) throws -> Bool {
        let mine = try readOutline(), theirs = try other.readOutline()
        let known = Set(mine.pages.map(\.id) + mine.deleted.map(\.id))
        guard mine.pages == theirs.pages, mine.titles == theirs.titles,
              theirs.deleted.allSatisfy({ known.contains($0.id) }) else { return false }
        return (theirs.pages + theirs.deleted.map(\.page)).allSatisfy { hasSamePage($0.id, as: other) }
    }

    private func hasSamePage(_ id: PageID, as other: NotebookFolder) -> Bool {
        if !SafeFile.exists(logFile(id)), !SafeFile.exists(other.logFile(id)),
           FileManager.default.contentsEqual(atPath: pageFile(id).path(percentEncoded: false),
                                             andPath: other.pageFile(id).path(percentEncoded: false)) { return true }
        // Nothing is gained from a page that cannot be read.
        guard let theirs = try? other.load(id) else { return true }
        guard let mine = try? load(id) else { return false }
        return mine.page == theirs.page
    }

    private func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
    }

    private func pageID(of name: String, _ kind: String) -> PageID? {
        guard name.hasSuffix(".\(kind)") else { return nil }
        return UUID(uuidString: String(name.dropLast(kind.count + 1))).map { PageID($0) }
    }
}
