import CoreGraphics
import Foundation

public struct FolderID: Hashable, Sendable, Codable {
    public let rawValue: UUID
    public init(_ rawValue: UUID = UUID()) { self.rawValue = rawValue }
}

/// Raw values are persisted. Never renumber or reuse one.
public struct CoverDesign: Hashable, Sendable, Codable {
    public enum Style: UInt8, Sendable, Codable, CaseIterable {
        case plain = 1, label, band, stripes, dots, grid, hills, waves, arcs, leaves, night, blocks, terrazzo,
             arches, flowers, bow, space, cat, books, pulse, softSky
    }

    public enum Tint: UInt8, Sendable, Codable, CaseIterable {
        case navy = 1, teal, forest, mustard, coral, rose, plum, graphite, blush, sky, mint, lavender, sand
    }

    public var style: Style
    public var tint: Tint

    public init(style: Style = .hills, tint: Tint = .teal) {
        self.style = style
        self.tint = tint
    }
}

/// Raw values are persisted. Never renumber or reuse one.
public struct FolderLook: Hashable, Sendable, Codable {
    public enum Tint: UInt8, Sendable, Codable, CaseIterable {
        case blue = 1, navy, teal, green, lime, yellow, orange, red, pink, purple, brown, grey
    }

    public enum Icon: UInt8, Sendable, Codable, CaseIterable {
        case none = 1, book, school, maths, science, globe, code, law, health, work, money, chart, home, calendar,
             star, music, art, camera, travel, sport, food, ideas, lock, archive
    }

    public var tint: Tint
    public var icon: Icon

    public init(tint: Tint = .blue, icon: Icon = .none) {
        self.tint = tint
        self.icon = icon
    }
}

public struct LibraryFolder: Identifiable, Equatable, Sendable, Codable {
    public let id: FolderID
    public var name: String
    public var look: FolderLook
    /// Nil is the top level.
    public var parent: FolderID?
    public let created: Date
    /// Set while the folder is in the trash. What it holds goes and returns with it, without being marked.
    public var trashed: Date?

    public init(id: FolderID = FolderID(), name: String, look: FolderLook = FolderLook(), parent: FolderID? = nil,
                created: Date = Date(), trashed: Date? = nil) {
        self.id = id
        self.name = name
        self.look = look
        self.parent = parent
        self.created = created
        self.trashed = trashed
    }
}

/// What the library knows about a notebook without opening it.
public struct NotebookInfo: Identifiable, Equatable, Sendable, Codable {
    public let id: NotebookID
    public var title: String
    /// Nil shows the first page instead.
    public var cover: CoverDesign?
    /// Nil is the top level.
    public var folder: FolderID?
    public var isFavorite: Bool
    /// Asks for the iPad's passcode or Touch ID before opening. The files are not encrypted.
    public var isLocked: Bool
    public let created: Date
    public var edited: Date
    public var trashed: Date?

    public init(id: NotebookID = NotebookID(), title: String, cover: CoverDesign? = nil, folder: FolderID? = nil,
                isFavorite: Bool = false, isLocked: Bool = false, created: Date = Date(), edited: Date? = nil,
                trashed: Date? = nil) {
        self.id = id
        self.title = title
        self.cover = cover
        self.folder = folder
        self.isFavorite = isFavorite
        self.isLocked = isLocked
        self.created = created
        self.edited = edited ?? created
        self.trashed = trashed
    }
}

/// What can be known about a page without reading its content.
public struct PageInfo: Identifiable, Equatable, Sendable, Codable {
    public let id: PageID
    public let size: CGSize
    public let background: InkColor

    public init(id: PageID, size: CGSize, background: InkColor) {
        self.id = id
        self.size = size
        self.background = background
    }

    public init(_ page: PageDocument) {
        self.init(id: page.id, size: page.size, background: page.paper.background)
    }
}

/// The order and markings of a notebook's pages.
public struct NotebookOutline: Equatable, Sendable, Codable {
    public struct DeletedPage: Identifiable, Equatable, Sendable, Codable {
        public let page: PageInfo
        /// Where it was.
        public let index: Int
        public let date: Date
        public var id: PageID { page.id }

        public init(page: PageInfo, index: Int, date: Date = Date()) {
            self.page = page
            self.index = index
            self.date = date
        }
    }

    /// Never empty.
    public var pages: [PageInfo]
    public var bookmarks: Set<PageID>
    public var titles: [PageID: String]
    /// Oldest first. Their content is kept until they are deleted for good.
    public var deleted: [DeletedPage]
    public var currentPage: PageID?

    public init(pages: [PageInfo], bookmarks: Set<PageID> = [], titles: [PageID: String] = [:],
                deleted: [DeletedPage] = [], currentPage: PageID? = nil) {
        self.pages = pages
        self.bookmarks = bookmarks
        self.titles = titles
        self.deleted = deleted
        self.currentPage = currentPage
    }
}

public struct LibraryContents: Equatable, Sendable {
    public var folders: [LibraryFolder]
    public var notebooks: [NotebookInfo]

    public init(folders: [LibraryFolder] = [], notebooks: [NotebookInfo] = []) {
        self.folders = folders
        self.notebooks = notebooks
    }
}

/// Every notebook and folder on this iPad.
public protocol LibraryStoring: Sendable {
    /// Damaged notebooks are left out and named in `problems`, never deleted.
    func contents() async throws -> (library: LibraryContents, problems: [String])
    /// Adds the folder or replaces the one with its ID.
    func save(_ folder: LibraryFolder) async throws
    /// Only the folder itself. The caller deals with what it held.
    func deleteForever(_ folder: FolderID) async throws
    /// `pages` must not be empty.
    func create(_ notebook: NotebookInfo, pages: [PageDocument]) async throws
    /// Title, cover, place and flags. Pages are untouched.
    func save(_ notebook: NotebookInfo) async throws
    /// Copies all pages, also those of an open notebook with their newest changes. Deleted pages stay behind.
    func duplicate(_ id: NotebookID, as copy: NotebookInfo) async throws
    func deleteForever(_ notebook: NotebookID) async throws
    /// Opening a notebook twice returns the same session.
    func open(_ id: NotebookID) async throws -> any NotebookSession
}

/// Reads and writes the pages of one open notebook.
/// Calls that change something return at once. They are carried out one by one, in the order they were made.
public protocol NotebookSession: AnyObject, Sendable {
    /// The newest one, saved or still on its way to the disk.
    var outline: NotebookOutline { get }

    /// Includes every change made through this session so far. May take a few milliseconds on the calling thread.
    func page(_ id: PageID) throws -> PageDocument

    /// Logs one change to a page. `page` is the page after `edit`.
    func record(_ edit: PageEdit, page: PageDocument)
    /// Adds a page, or replaces its whole content.
    func write(_ page: PageDocument)
    /// Forgets the content of pages that are no longer in the outline.
    func erase(_ pages: [PageID])
    func save(_ outline: NotebookOutline)

    /// Returns once everything so far is on disk. Throws the first error since the last call.
    func flush() async throws
}
