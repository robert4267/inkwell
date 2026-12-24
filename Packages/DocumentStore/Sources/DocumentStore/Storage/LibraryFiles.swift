import CoreContracts
import CoreGraphics
import Foundation

/// The files of a whole library: `folders.json` and one folder per notebook.
struct LibraryFiles: Sendable {
    private static let buildingPrefix = ".new-"
    private static let leavingPrefix = ".gone-"

    let root: URL

    var folders: URL { root.appending(path: "folders.json", directoryHint: .notDirectory) }
    var index: URL { root.appending(path: "index.sqlite", directoryHint: .notDirectory) }

    func notebook(_ id: NotebookID) -> NotebookFolder {
        NotebookFolder(url: root.appending(path: "\(id.rawValue.uuidString).\(NotebookFolder.nameExtension)",
                                           directoryHint: .isDirectory))
    }

    /// Creates the library, and removes what a crash left behind.
    func prepare() throws {
        try SafeFile.createFolder(root)
        for name in try names() where name.hasPrefix(Self.buildingPrefix) || name.hasPrefix(Self.leavingPrefix) {
            // One that cannot go away must not close the library.
            try? FileManager.default.removeItem(at: root.appending(path: name))
        }
    }

    func notebooks() throws -> [NotebookID] {
        let suffix = ".\(NotebookFolder.nameExtension)"
        return try names().filter { $0.hasSuffix(suffix) }
            .compactMap { UUID(uuidString: String($0.dropLast(suffix.count))) }
            .map { NotebookID($0) }
    }

    private func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))
    }

    // MARK: Folders

    func readFolders() throws -> [LibraryFolder] {
        guard let bytes = try SafeFile.read(folders) else { return [] }
        return try Self.folders(in: Data(bytes))
    }

    static func folders(in data: Data) throws -> [LibraryFolder] {
        try StorageJSON.decode(FoldersFile.self, from: data).folders.map(\.folder)
    }

    /// A damaged list is kept under another name before a new one takes its place.
    func changeFolders(_ change: (inout [LibraryFolder]) -> Void) throws {
        var all: [LibraryFolder] = []
        do {
            all = try readFolders()
        } catch StorageError.damaged {
            let name = "folders.\(UUID().uuidString).damaged"
            try FileManager.default.moveItem(at: folders, to: root.appending(path: name, directoryHint: .notDirectory))
        }
        change(&all)
        try SafeFile.write(StorageJSON.encode(FoldersFile(all)), to: folders)
    }

    // MARK: Notebooks

    static func info(in data: Data, of id: NotebookID) throws -> NotebookInfo {
        try StorageJSON.decode(InfoFile.self, from: data).info(id)
    }

    func readInfo(_ id: NotebookID) throws -> NotebookInfo {
        guard let bytes = try SafeFile.read(notebook(id).info) else { throw StorageError.damaged }
        return try Self.info(in: Data(bytes), of: id)
    }

    /// The temporary file stays out of the notebook, which may be being copied at this moment.
    func write(_ info: NotebookInfo, to folder: NotebookFolder) throws {
        let draft = root.appending(path: Self.buildingPrefix + UUID().uuidString, directoryHint: .notDirectory)
        try SafeFile.write(StorageJSON.encode(InfoFile(info)), to: folder.info, temporary: draft)
    }

    /// The notebook appears in the library once `fill` is done, or not at all.
    func build(_ id: NotebookID, _ fill: (NotebookFolder) throws -> Void) throws {
        let target = notebook(id)
        guard !target.exists else { throw StorageError.alreadyExists }
        let draft = NotebookFolder(url: root.appending(path: Self.buildingPrefix + UUID().uuidString,
                                                       directoryHint: .isDirectory))
        do {
            try fill(draft)
            SafeFile.syncFolder(draft.assets)
            SafeFile.syncFolder(draft.pages)
            try FileManager.default.moveItem(at: draft.url, to: target.url)
        } catch {
            try? FileManager.default.removeItem(at: draft.url)
            throw error
        }
        SafeFile.syncFolder(root)
    }

    /// The notebook is gone at once, even if removing its files is interrupted.
    func remove(_ id: NotebookID) throws {
        let folder = notebook(id)
        guard folder.exists else { return }
        let leaving = root.appending(path: Self.leavingPrefix + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: folder.url, to: leaving)
        SafeFile.syncFolder(root)
        try FileManager.default.removeItem(at: leaving)
    }
}

// MARK: - JSON

// Only what identifies a thing is required. Anything else that is missing or unknown gets a default.

struct InfoFile: Codable {
    private let version: Int
    private let title: String
    private let cover: CoverDesign?
    private let folder: UUID?
    private let isFavorite: Bool
    private let isLocked: Bool
    private let created: Date
    private let edited: Date
    private let trashed: Date?

    init(_ info: NotebookInfo) {
        version = 1
        title = info.title
        cover = info.cover
        folder = info.folder?.rawValue
        isFavorite = info.isFavorite
        isLocked = info.isLocked
        created = info.created
        edited = info.edited
        trashed = info.trashed
    }

    init(from decoder: any Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        version = try saved.decode(Int.self, forKey: .version)
        title = saved.lenient(String.self, .title) ?? "Notebook"
        cover = saved.lenient(CoverDesign.self, .cover)
        folder = saved.lenient(UUID.self, .folder)
        isFavorite = saved.lenient(Bool.self, .isFavorite) ?? false
        isLocked = saved.lenient(Bool.self, .isLocked) ?? false
        let start = saved.lenient(Date.self, .created) ?? Date(timeIntervalSinceReferenceDate: 0)
        created = start
        edited = saved.lenient(Date.self, .edited) ?? start
        trashed = saved.lenient(Date.self, .trashed)
    }

    /// The name of the notebook's folder decides about its ID.
    func info(_ id: NotebookID) -> NotebookInfo {
        NotebookInfo(id: id, title: title, cover: cover, folder: folder.map { FolderID($0) }, isFavorite: isFavorite,
                     isLocked: isLocked, created: created, edited: edited, trashed: trashed)
    }
}

struct FoldersFile: Codable {
    struct Entry: Codable {
        private let id: UUID
        private let name: String
        private let tint: FolderLook.Tint
        private let icon: FolderLook.Icon
        private let parent: UUID?
        private let created: Date
        private let trashed: Date?

        init(_ folder: LibraryFolder) {
            id = folder.id.rawValue
            name = folder.name
            tint = folder.look.tint
            icon = folder.look.icon
            parent = folder.parent?.rawValue
            created = folder.created
            trashed = folder.trashed
        }

        init(from decoder: any Decoder) throws {
            let saved = try decoder.container(keyedBy: CodingKeys.self)
            id = try saved.decode(UUID.self, forKey: .id)
            name = saved.lenient(String.self, .name) ?? "Folder"
            tint = saved.lenient(FolderLook.Tint.self, .tint) ?? FolderLook.Tint.blue
            icon = saved.lenient(FolderLook.Icon.self, .icon) ?? FolderLook.Icon.none
            parent = saved.lenient(UUID.self, .parent)
            created = saved.lenient(Date.self, .created) ?? Date(timeIntervalSinceReferenceDate: 0)
            trashed = saved.lenient(Date.self, .trashed)
        }

        var folder: LibraryFolder {
            LibraryFolder(id: FolderID(id), name: name, look: FolderLook(tint: tint, icon: icon),
                          parent: parent.map { FolderID($0) }, created: created, trashed: trashed)
        }
    }

    private let version: Int
    let folders: [Entry]

    init(_ folders: [LibraryFolder]) {
        version = 1
        self.folders = folders.map { Entry($0) }
    }
}

struct OutlineFile: Codable {
    private struct Page: Codable {
        let id: UUID
        let width: Double
        let height: Double
        let background: InkColor

        init(_ page: PageInfo) {
            id = page.id.rawValue
            width = Double(page.size.width)
            height = Double(page.size.height)
            background = page.background
        }

        init(from decoder: any Decoder) throws {
            let saved = try decoder.container(keyedBy: CodingKeys.self)
            id = try saved.decode(UUID.self, forKey: .id)
            width = try saved.decode(Double.self, forKey: .width)
            height = try saved.decode(Double.self, forKey: .height)
            background = saved.lenient(InkColor.self, .background) ?? InkColor.white
        }

        var info: PageInfo {
            PageInfo(id: PageID(id), size: CGSize(width: width, height: height), background: background)
        }
    }

    private struct Deleted: Codable {
        let page: Page
        let index: Int
        let date: Date
    }

    private struct Title: Codable {
        let page: UUID
        let title: String
    }

    private let version: Int
    private let pages: [Page]
    private let bookmarks: [UUID]
    private let titles: [Title]
    private let deleted: [Deleted]
    private let currentPage: UUID?

    init(_ outline: NotebookOutline) {
        version = 1
        pages = outline.pages.map { Page($0) }
        bookmarks = outline.bookmarks.map(\.rawValue)
        titles = outline.titles.map { Title(page: $0.key.rawValue, title: $0.value) }
        deleted = outline.deleted.map { Deleted(page: Page($0.page), index: $0.index, date: $0.date) }
        currentPage = outline.currentPage?.rawValue
    }

    init(from decoder: any Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        version = try saved.decode(Int.self, forKey: .version)
        pages = try saved.decode([Page].self, forKey: .pages)
        bookmarks = saved.lenient([UUID].self, .bookmarks) ?? []
        titles = saved.lenient([Title].self, .titles) ?? []
        // Pages that are named nowhere are removed, so a list that cannot be read must not pass for an empty one.
        deleted = try saved.decodeIfPresent([Deleted].self, forKey: .deleted) ?? []
        currentPage = saved.lenient(UUID.self, .currentPage)
    }

    var outline: NotebookOutline {
        NotebookOutline(pages: pages.map { $0.info }, bookmarks: Set(bookmarks.map { PageID($0) }),
                        titles: Dictionary(titles.map { (PageID($0.page), $0.title) }, uniquingKeysWith: { $1 }),
                        deleted: deleted.map { .init(page: $0.page.info, index: $0.index, date: $0.date) },
                        currentPage: currentPage.map { PageID($0) })
    }
}

extension KeyedDecodingContainer {
    /// Nil when the value is missing or of a kind this version does not know.
    fileprivate func lenient<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        try? decodeIfPresent(type, forKey: key)
    }
}
