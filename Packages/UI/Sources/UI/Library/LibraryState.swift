import CoreContracts
import DocumentStore
import Foundation
import Observation
import UIKit

/// A short message at the bottom, with at most one thing to do about it.
struct LibraryToast: Identifiable {
    struct Action {
        let title: String
        let run: @MainActor () -> Void
    }

    let id = UUID()
    let text: String
    let action: Action?
}

/// Where someone is in the library of one window, and what the buttons there do.
@MainActor
@Observable
final class LibraryState {
    enum Tab: String, CaseIterable, Identifiable {
        case documents = "Documents", search = "Search", favorites = "Favourites", trash = "Trash", settings = "Settings"
        var id: String { rawValue }
    }

    enum Sheet: Hashable, Identifiable {
        case newNotebook
        case newFolder
        case look(FolderID)
        case cover(NotebookID)
        case move(LibraryPicks)
        /// What could not be read from a file.
        case notes(title: String, [String])
        var id: Self { self }
    }

    enum Question: Equatable {
        case lock(NotebookID)
        case noPasscode
        case delete(LibraryPicks, name: String)
        case emptyTrash
    }

    /// What a file is picked for.
    enum FilePurpose {
        case anything, backup, goodNotes, outsideFolder
    }

    private enum Key {
        static let sort = "library.sort"
        static let isList = "library.isList"
        static let hidesSidebar = "library.hidesSidebar"
        static let lockExplained = "library.lockExplained"
    }

    let library: LibraryModel
    @ObservationIgnored private weak var window: AppWindow?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private(set) var isOpening = false

    private(set) var tab = Tab.documents
    private var folder: FolderID?
    /// Nil outside of select mode.
    var selection: LibraryPicks?
    var query = ""
    var sort: LibrarySort { didSet { defaults.set(sort.rawValue, forKey: Key.sort) } }
    var isList: Bool { didSet { defaults.set(isList, forKey: Key.isList) } }
    /// Beside the content, in a wide window.
    var hidesSidebar: Bool { didSet { defaults.set(hidesSidebar, forKey: Key.hidesSidebar) } }
    /// Over the content, in a narrow window.
    var isSidebarOpen = false

    var sheet: Sheet?
    var question: Question?
    var renamed: LibraryEntry?
    var newName = ""
    var toast: LibraryToast?
    /// What is taking a while.
    private(set) var busy: String?

    var isPickingFile = false
    private(set) var filePurpose = FilePurpose.anything
    var isPickingPhoto = false
    var isTakingPhoto = false
    /// A finished backup that waits for a place to be saved to.
    private(set) var finishedBackup: URL?
    var isSavingBackup = false
    private(set) var backup: BackupStatus?

    init(window: AppWindow, defaults: UserDefaults = .standard) {
        self.window = window
        self.defaults = defaults
        library = window.library
        sort = defaults.string(forKey: Key.sort).flatMap(LibrarySort.init(rawValue:)) ?? .edited
        isList = defaults.bool(forKey: Key.isList)
        hidesSidebar = defaults.bool(forKey: Key.hidesSidebar)
    }

    private static let known = NSMapTable<AppWindow, LibraryState>.weakToStrongObjects()

    /// The same for as long as the window lives, so that the library is where it was after a notebook was open.
    static func of(_ window: AppWindow) -> LibraryState {
        if let state = known.object(forKey: window) { return state }
        let state = LibraryState(window: window)
        known.setObject(state, forKey: window)
        return state
    }

    // MARK: Looking around

    /// The folder on screen. Nil is the top level, also when the folder has gone since.
    var place: FolderID? { folder.flatMap { library.folder($0) != nil && !library.isInTrash($0) ? $0 : nil } }

    private var placeForNew: FolderID? { tab == .documents ? place : nil }

    var entries: [LibraryEntry] {
        switch tab {
        case .documents:
            sort.entries(of: LibraryContents(folders: library.folders(in: place), notebooks: library.notebooks(in: place)))
        case .search: sort.entries(of: library.search(query))
        case .favorites: sort.entries(of: LibraryContents(notebooks: library.favorites))
        case .trash:
            // What was just thrown away comes first.
            sort.entries(of: library.trash).sorted { ($0.trashed ?? .distantPast) > ($1.trashed ?? .distantPast) }
        case .settings: []
        }
    }

    func show(_ tab: Tab) {
        self.tab = tab
        folder = nil
        selection = nil
        isSidebarOpen = false
    }

    func show(_ folder: FolderID?) {
        show(.documents)
        self.folder = folder
    }

    @ObservationIgnored private var arrived = ContinuousClock.now - .seconds(1)

    /// Opens it, or ticks it in select mode.
    func choose(_ entry: LibraryEntry) {
        if selection != nil {
            selection?.toggle(entry.id)
            return
        }
        // The second of two quick taps would open whatever lies there now.
        guard ContinuousClock.now - arrived > .milliseconds(350) else { return }
        switch entry {
        case .folder(let folder):
            arrived = .now
            Motion.perform(Motion.quick) { show(folder.id) }
        case .notebook(let notebook): open(notebook.id)
        }
    }

    func open(_ id: NotebookID) {
        guard !isOpening else { return }
        isOpening = true
        // An undo must not take away something that is being written in.
        toast = nil
        Task {
            await window?.open(id)
            isOpening = false
        }
    }

    func say(_ text: String, _ action: LibraryToast.Action? = nil) {
        toast = LibraryToast(text: text, action: action)
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    private func undo(_ run: @escaping @MainActor () -> Void) -> LibraryToast.Action {
        LibraryToast.Action(title: "Undo", run: run)
    }

    // MARK: New

    func createNotebook(title: String, cover: CoverDesign?, page: PageDocument) {
        guard !isOpening else { return }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // Ready to write in, as in GoodNotes.
        open(library.createNotebook(title: name.isEmpty ? "Untitled notebook" : name, cover: cover,
                                    in: placeForNew, pages: [page]))
    }

    func createQuickNote() {
        guard !isOpening else { return }
        open(library.createNotebook(title: LibraryWords.quickNote(), cover: nil, in: placeForNew,
                                    pages: [EditorDocument.firstPage]))
    }

    func createFolder(name: String, look: FolderLook) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        library.createFolder(name: name.isEmpty ? "New folder" : name, look: look, in: placeForNew)
        toast = nil
    }

    func add(_ set: FolderSet) {
        let place = placeForNew, library = library
        // The newest folder comes first, so the set is made from its end.
        let new = set.folders.reversed().map { library.createFolder(name: $0.name, look: $0.look, in: place) }
        say("\(new.count) folders added", undo {
            let empty = new.filter { library.folders(in: $0).isEmpty && library.notebooks(in: $0).isEmpty }
            library.deleteForever(folders: Set(empty), notebooks: [])
        })
    }

    /// A notebook whose first page holds the picture. Nil is a picture that could not be read.
    func createNotebook(with picture: PageAsset?) {
        guard let picture, let page = PicturePage.make(picture) else {
            library.problem = "This picture could not be read."
            return
        }
        open(library.createNotebook(title: "Picture \(LibraryWords.date(Date()))", cover: nil, in: placeForNew,
                                    pages: [page]))
    }

    // MARK: Changing

    func askForName(of entry: LibraryEntry) {
        newName = entry.name
        renamed = entry
    }

    func rename(_ entry: LibraryEntry) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        switch entry {
        case .folder(let folder): library.change(folder.id) { $0.name = name }
        case .notebook(let notebook): library.change(notebook.id) { $0.title = name }
        }
    }

    /// Marks all of them, or none when all are marked already.
    func toggleFavorite(_ ids: Set<NotebookID>) {
        let isOn = !ids.allSatisfy { library.notebook($0)?.isFavorite ?? true }
        for id in ids { library.change(id) { $0.isFavorite = isOn } }
        selection = nil
    }

    /// False when nothing moved, for example a folder dropped on itself.
    @discardableResult
    func move(_ picks: LibraryPicks, to target: FolderID?) -> Bool {
        let library = library
        let folders = picks.folders.compactMap { library.folder($0) }
        let notebooks = picks.notebooks.compactMap { library.notebook($0) }
        library.move(folders: picks.folders, notebooks: picks.notebooks, to: target)
        let movedFolders = folders.filter { library.folder($0.id)?.parent != $0.parent }
        let movedNotebooks = notebooks.filter { library.notebook($0.id)?.folder != $0.folder }
        guard !movedFolders.isEmpty || !movedNotebooks.isEmpty else { return false }
        selection = nil
        say("Moved", undo {
            for old in movedFolders { library.move(folders: [old.id], notebooks: [], to: old.parent) }
            for old in movedNotebooks { library.move(folders: [], notebooks: [old.id], to: old.folder) }
        })
        return true
    }

    func duplicate(_ ids: Set<NotebookID>) async {
        guard await allows(LibraryPicks(notebooks: ids)) else { return }
        let library = library
        let before = Set(library.contents.notebooks.map(\.id))
        for id in ids { library.duplicate(id) }
        let copies = Set(library.contents.notebooks.map(\.id)).subtracting(before)
        guard !copies.isEmpty else { return }
        selection = nil
        say("Duplicated", undo { library.deleteForever(folders: [], notebooks: copies) })
    }

    // MARK: Trash

    func trash(_ picks: LibraryPicks) async {
        guard !picks.isEmpty, await allows(picks) else { return }
        let library = library
        library.moveToTrash(folders: picks.folders, notebooks: picks.notebooks)
        selection = nil
        say(picks.count == 1 ? "Moved to trash" : "\(picks.count) moved to trash", undo {
            library.restore(folders: picks.folders, notebooks: picks.notebooks)
        })
    }

    func restore(_ picks: LibraryPicks) {
        library.restore(folders: picks.folders, notebooks: picks.notebooks)
        say("Restored")
    }

    func deleteForever(_ picks: LibraryPicks) async {
        guard await allows(picks) else { return }
        library.deleteForever(folders: picks.folders, notebooks: picks.notebooks)
        toast = nil
    }

    func emptyTrash() async {
        let trash = library.trash
        await deleteForever(LibraryPicks(folders: Set(trash.folders.map(\.id)), notebooks: Set(trash.notebooks.map(\.id))))
    }

    // MARK: Lock

    /// Asks for the passcode once when something in `picks` is locked, also inside a folder.
    private func allows(_ picks: LibraryPicks) async -> Bool {
        let folders = picks.folders.reduce(into: Set<FolderID>()) { $0.formUnion(library.tree(below: $1)) }
        let locked = library.contents.notebooks.first {
            $0.isLocked && (picks.notebooks.contains($0.id) || $0.folder.map(folders.contains) ?? false)
        }
        guard let locked else { return true }
        return await library.unlock(locked.id, reason: "Go on with the locked notebook \u{201C}\(locked.title)\u{201D}")
    }

    func toggleLock(_ id: NotebookID) async {
        if library.notebook(id)?.isLocked == true {
            guard await library.unlock(id, reason: "Remove the lock") else { return }
            library.change(id) { $0.isLocked = false }
            say("Lock removed")
        } else if !LibraryModel.canLock {
            question = .noPasscode
        } else if !defaults.bool(forKey: Key.lockExplained) {
            question = .lock(id)
        } else {
            lock(id)
        }
    }

    func lock(_ id: NotebookID) {
        defaults.set(true, forKey: Key.lockExplained)
        library.change(id) { $0.isLocked = true }
        // It asks again when it is opened next time.
        library.closeTab(id)
        say("Locked. The cover stays visible, the pages do not.")
    }

    // MARK: Files

    func pickFile(for purpose: FilePurpose) {
        filePurpose = purpose
        isPickingFile = true
    }

    func take(_ result: Result<URL, any Error>) async {
        switch result {
        case .failure(let error): library.problem = "The file could not be opened. \(error.localizedDescription)"
        case .success(let url):
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            await take(url)
        }
    }

    private func take(_ url: URL) async {
        let kind = url.pathExtension.lowercased()
        switch filePurpose {
        case .outsideFolder: await useOutsideFolder(url)
        case .goodNotes: await importGoodNotes(url)
        case .backup: await restoreBackup(url)
        case .anything:
            if kind == "goodnotes" {
                await importGoodNotes(url)
            } else if kind == "inkwellbackup" {
                await restoreBackup(url)
            } else if kind == "pdf" {
                library.problem = "PDF files cannot be added yet. They come with the PDF part of Inkwell."
            } else {
                library.problem = "Inkwell can import its own backup files and GoodNotes files. This is neither."
            }
        }
    }

    private func importGoodNotes(_ url: URL) async {
        guard busy == nil else { return }
        busy = "Reading the GoodNotes file\u{2026}"
        defer { busy = nil }
        let place = placeForNew
        do {
            let found = try await GoodNotesImporter.read(url)
            if found.pages.isEmpty {
                library.problem = "No pages could be read from this file. \(found.notes.joined(separator: " "))"
                return
            }
            let title = found.title.isEmpty ? url.deletingPathExtension().lastPathComponent : found.title
            let id = library.createNotebook(title: title, cover: nil, in: place, pages: found.pages)
            say("\u{201C}\(title)\u{201D} was added", LibraryToast.Action(title: "Open") { [weak self] in self?.open(id) })
            if !found.notes.isEmpty { sheet = .notes(title: "What could not be read", found.notes) }
        } catch {
            library.problem = "This GoodNotes file could not be read. \(error.localizedDescription)"
        }
    }

    // MARK: Backup

    func refreshBackup() async { backup = await LibraryBackup.shared.status() }

    func makeBackup() async {
        guard busy == nil else { return }
        busy = "Making the backup\u{2026}"
        defer { busy = nil }
        await library.flush()
        do {
            finishedBackup = try await LibraryBackup.shared.makeBackup()
            isSavingBackup = true
        } catch {
            library.problem = "The backup could not be made. \(error.localizedDescription)"
        }
    }

    /// Nil when saving was cancelled.
    func backupWasSaved(_ result: Result<URL, any Error>?) {
        switch result {
        case .success?: say("Backup saved")
        case .failure(let error)?: library.problem = "The backup could not be saved. \(error.localizedDescription)"
        case nil: break
        }
        // Gone already when it was moved to its new place.
        if let finishedBackup { try? FileManager.default.removeItem(at: finishedBackup) }
        finishedBackup = nil
    }

    func setDailyBackup(_ isOn: Bool) async {
        await LibraryBackup.shared.setOn(isOn)
        await refreshBackup()
    }

    /// Nil stops the extra copies.
    func useOutsideFolder(_ url: URL?) async {
        do {
            try await LibraryBackup.shared.setOutsideFolder(url)
            say(url == nil ? "No more copies in the other folder"
                : backup?.isOn == false ? "Turn on the daily backup to keep copies there"
                : "The next daily backup also goes to this folder")
        } catch {
            library.problem = "This folder cannot be used. \(error.localizedDescription)"
        }
        await refreshBackup()
    }

    private func restoreBackup(_ url: URL) async {
        guard busy == nil else { return }
        busy = "Adding the notebooks from the backup\u{2026}"
        defer { busy = nil }
        await library.flush()
        do {
            let report = try await LibraryBackup.shared.restore(from: url)
            if let stickers = report.stickers { StickerLibrary.shared.merge(stickers) }
            await library.load()
            let notebooks = LibraryWords.count(report.notebooks, "notebook", "notebooks")
            let folders = LibraryWords.count(report.folders, "folder", "folders")
            say(report.notebooks + report.folders == 0 ? "Everything in this backup is here already, perhaps in the trash"
                : "Added \(notebooks) and \(folders)")
            if !report.problems.isEmpty { sheet = .notes(title: "What could not be restored", report.problems) }
        } catch {
            // Some of it may be here already.
            await library.load()
            library.problem = "The backup could not be restored completely. \(error.localizedDescription)"
        }
    }
}

enum PicturePage {
    private static let margin: CGFloat = 36

    /// An A4 page, upright or on its side like the picture, with the picture as large as fits. Nil when unreadable.
    static func make(_ picture: PageAsset) -> PageDocument? {
        guard let natural = BackdropRenderer.naturalSize(of: picture), natural.width > 0, natural.height > 0
        else { return nil }
        let size = PageSize.a4.size(landscape: natural.width > natural.height)
        let scale = min((size.width - margin * 2) / natural.width, (size.height - margin * 2) / natural.height)
        let width = natural.width * scale, height = natural.height * scale
        let frame = CGRect(x: (size.width - width) / 2, y: margin, width: width, height: height)
        return PageDocument(size: size, items: [PageItem(frame: frame, content: .image(ImageItem(asset: picture)))])
    }
}
