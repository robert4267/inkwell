import CoreContracts
import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// A folder or a notebook in a list.
enum LibraryEntry: Identifiable, Equatable {
    enum ID: Hashable {
        case folder(FolderID)
        case notebook(NotebookID)
    }

    case folder(LibraryFolder)
    case notebook(NotebookInfo)

    var id: ID {
        switch self {
        case .folder(let folder): .folder(folder.id)
        case .notebook(let notebook): .notebook(notebook.id)
        }
    }

    var name: String {
        switch self {
        case .folder(let folder): folder.name
        case .notebook(let notebook): notebook.title
        }
    }

    var picks: LibraryPicks {
        switch self {
        case .folder(let folder): LibraryPicks(folders: [folder.id])
        case .notebook(let notebook): LibraryPicks(notebooks: [notebook.id])
        }
    }
}

enum LibrarySort: String, CaseIterable, Identifiable {
    case edited, made, name

    var id: String { rawValue }

    var title: String {
        switch self {
        case .edited: "Last edited"
        case .made: "Date made"
        case .name: "Name"
        }
    }

    /// Folders come first. Newest first by date, and by name where dates are the same.
    func entries(of contents: LibraryContents) -> [LibraryEntry] {
        let folders = contents.folders.sorted { inOrder($0.name, $0.created, $1.name, $1.created) }
        let notebooks = contents.notebooks.sorted {
            self == .edited ? inOrder($0.title, $0.edited, $1.title, $1.edited)
                : inOrder($0.title, $0.created, $1.title, $1.created)
        }
        return folders.map(LibraryEntry.folder) + notebooks.map(LibraryEntry.notebook)
    }

    private func inOrder(_ name: String, _ date: Date, _ otherName: String, _ otherDate: Date) -> Bool {
        if self != .name, date != otherDate { return date > otherDate }
        return name.localizedStandardCompare(otherName) == .orderedAscending
    }
}

/// What the library shows of a folder.
enum LibraryFilter: String, CaseIterable, Identifiable {
    case everything = "Everything", folders = "Folders", notebooks = "Notebooks", favorites = "Favourites", locked = "Locked"

    var id: String { rawValue }

    func shows(_ entry: LibraryEntry) -> Bool {
        switch (self, entry) {
        case (.everything, _), (.folders, .folder), (.notebooks, .notebook): true
        case (.favorites, .notebook(let notebook)): notebook.isFavorite
        case (.locked, .notebook(let notebook)): notebook.isLocked
        default: false
        }
    }
}

/// Several folders and notebooks: a selection, or what is being dragged or moved.
struct LibraryPicks: Hashable, Codable, Sendable {
    var folders: Set<FolderID> = []
    var notebooks: Set<NotebookID> = []

    var count: Int { folders.count + notebooks.count }
    var isEmpty: Bool { folders.isEmpty && notebooks.isEmpty }

    func contains(_ id: LibraryEntry.ID) -> Bool {
        switch id {
        case .folder(let folder): folders.contains(folder)
        case .notebook(let notebook): notebooks.contains(notebook)
        }
    }

    mutating func toggle(_ id: LibraryEntry.ID) {
        switch id {
        case .folder(let folder): if folders.remove(folder) == nil { folders.insert(folder) }
        case .notebook(let notebook): if notebooks.remove(notebook) == nil { notebooks.insert(notebook) }
        }
    }

    mutating func add(_ other: LibraryPicks) {
        folders.formUnion(other.folders)
        notebooks.formUnion(other.notebooks)
    }
}

extension LibraryPicks: Transferable {
    // The canvas of an editor beside the library takes plain text, but not this type.
    static var transferRepresentation: some TransferRepresentation { CodableRepresentation(contentType: .json) }
}

/// Dates and numbers as the library writes them.
enum LibraryWords {
    private static let british = Locale(identifier: "en_GB")

    static func date(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: british))
    }

    static func dayAndTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: british))
    }

    static func quickNote(_ date: Date = Date()) -> String {
        "QuickNote \(date.formatted(.dateTime.day().month(.abbreviated).locale(british)))"
    }

    static func count(_ number: Int, _ one: String, _ many: String) -> String { "\(number) \(number == 1 ? one : many)" }
}
