import CoreContracts
import CoreGraphics
import Foundation
import LocalAuthentication
import Observation

/// The library as the interface sees it. Shared by all windows. Changes show at once and are saved right after.
@MainActor
@Observable
final class LibraryModel {
    let store: any LibraryStoring
    private(set) var contents = LibraryContents()
    private(set) var isLoaded = false
    /// Something the user should know, such as a full disk. Shown as an alert.
    var problem: String?

    /// Notebooks open in any window.
    @ObservationIgnored private var documents: [NotebookID: EditorDocument] = [:]
    /// Asks whichever window shows the notebook to close its tab.
    @ObservationIgnored private var owners: [NotebookID: () -> Void] = [:]
    @ObservationIgnored private var saving: Task<Void, Never>?
    /// How many saves were asked for.
    @ObservationIgnored private var changes = 0
    @ObservationIgnored private var lateFlush: Task<Void, Never>?

    init(store: any LibraryStoring) { self.store = store }

    func load() async {
        do {
            await saving?.value
            var asked = changes
            var (library, problems) = try await store.contents()
            // Something was added or changed during the read, so read again.
            while asked != changes {
                await saving?.value
                asked = changes
                (library, problems) = try await store.contents()
            }
            contents = library
            if !problems.isEmpty {
                problem = "These notebooks could not be read and were left alone: \(problems.joined(separator: ", "))."
            }
        } catch {
            problem = "The library could not be opened. \(error.localizedDescription)"
        }
        isLoaded = true
    }

    // MARK: Looking around

    func folder(_ id: FolderID) -> LibraryFolder? { contents.folders.first { $0.id == id } }
    func notebook(_ id: NotebookID) -> NotebookInfo? { contents.notebooks.first { $0.id == id } }

    func folders(in parent: FolderID?) -> [LibraryFolder] {
        contents.folders.filter { $0.parent == parent && $0.trashed == nil }
    }

    func notebooks(in folder: FolderID?) -> [NotebookInfo] {
        contents.notebooks.filter { $0.folder == folder && $0.trashed == nil }
    }

    /// The folder and those around it, outermost first.
    func path(to folder: FolderID?) -> [LibraryFolder] {
        var path: [LibraryFolder] = [], next = folder
        while let id = next, let folder = self.folder(id), !path.contains(where: { $0.id == id }) {
            path.insert(folder, at: 0)
            next = folder.parent
        }
        return path
    }

    /// Also true for something inside a folder that is in the trash.
    func isInTrash(_ folder: FolderID?) -> Bool { path(to: folder).contains { $0.trashed != nil } }

    /// Notebooks that are not in the trash in any way.
    var reachable: [NotebookInfo] { contents.notebooks.filter { $0.trashed == nil && !isInTrash($0.folder) } }
    var reachableFolders: [LibraryFolder] { contents.folders.filter { !isInTrash($0.id) } }
    var favorites: [NotebookInfo] { reachable.filter(\.isFavorite) }

    /// What the user put in the trash. The content of a trashed folder is not listed by itself.
    var trash: LibraryContents {
        LibraryContents(folders: contents.folders.filter { $0.trashed != nil },
                        notebooks: contents.notebooks.filter { $0.trashed != nil })
    }

    func search(_ text: String) -> LibraryContents {
        let words = text.split(separator: " ")
        func matches(_ name: String) -> Bool {
            !words.isEmpty && words.allSatisfy { name.localizedStandardContains($0) }
        }
        return LibraryContents(folders: reachableFolders.filter { matches($0.name) },
                               notebooks: reachable.filter { matches($0.title) })
    }

    /// The folder and everything below it.
    func tree(below folder: FolderID) -> Set<FolderID> {
        var found: Set<FolderID> = [folder], open = [folder]
        while let next = open.popLast() {
            for child in contents.folders where child.parent == next && found.insert(child.id).inserted {
                open.append(child.id)
            }
        }
        return found
    }

    // MARK: Changing

    @discardableResult
    func createNotebook(title: String, cover: CoverDesign?, in folder: FolderID?, pages: [PageDocument]) -> NotebookID {
        let info = NotebookInfo(title: title, cover: cover, folder: folder)
        contents.notebooks.append(info)
        save { try await $0.create(info, pages: pages) }
        return info.id
    }

    @discardableResult
    func createFolder(name: String, look: FolderLook, in parent: FolderID?) -> FolderID {
        let folder = LibraryFolder(name: name, look: look, parent: parent)
        contents.folders.append(folder)
        save { try await $0.save(folder) }
        return folder.id
    }

    func change(_ id: NotebookID, _ edit: (inout NotebookInfo) -> Void) {
        guard let i = contents.notebooks.firstIndex(where: { $0.id == id }) else { return }
        let old = contents.notebooks[i]
        var info = old
        edit(&info)
        guard info != old else { return }
        contents.notebooks[i] = info
        if let document = documents[id], document.title != info.title { document.title = info.title }
        save { [info] in try await $0.save(info) }
    }

    func change(_ id: FolderID, _ edit: (inout LibraryFolder) -> Void) {
        guard let i = contents.folders.firstIndex(where: { $0.id == id }) else { return }
        let old = contents.folders[i]
        var folder = old
        edit(&folder)
        guard folder != old else { return }
        contents.folders[i] = folder
        save { [folder] in try await $0.save(folder) }
    }

    /// A folder never goes into itself or into something it holds.
    func move(folders: Set<FolderID>, notebooks: Set<NotebookID>, to target: FolderID?) {
        for id in folders where target.map({ !tree(below: id).contains($0) }) ?? true { change(id) { $0.parent = target } }
        for id in notebooks { change(id) { $0.folder = target } }
    }

    func moveToTrash(folders: Set<FolderID>, notebooks: Set<NotebookID>) {
        let now = Date()
        for id in folders { change(id) { $0.trashed = now } }
        for id in notebooks { change(id) { $0.trashed = now } }
        closeUnreachable()
    }

    /// Something whose folder is gone or still in the trash comes back at the top level.
    func restore(folders: Set<FolderID>, notebooks: Set<NotebookID>) {
        for id in folders {
            change(id) { $0.trashed = nil }
            if let parent = folder(id)?.parent, folder(parent) == nil || isInTrash(parent) { change(id) { $0.parent = nil } }
        }
        for id in notebooks {
            change(id) { $0.trashed = nil }
            if let parent = notebook(id)?.folder, folder(parent) == nil || isInTrash(parent) { change(id) { $0.folder = nil } }
        }
    }

    /// Cannot be undone. A folder takes everything in it along.
    func deleteForever(folders: Set<FolderID>, notebooks: Set<NotebookID>) {
        let allFolders = folders.reduce(into: Set<FolderID>()) { $0.formUnion(tree(below: $1)) }
        let allNotebooks = notebooks.union(contents.notebooks.filter { $0.folder.map(allFolders.contains) ?? false }.map(\.id))
        for id in allNotebooks { owners[id]?() }
        contents.notebooks.removeAll { allNotebooks.contains($0.id) }
        contents.folders.removeAll { allFolders.contains($0.id) }
        save { store in
            for id in allNotebooks { try await store.deleteForever(id) }
            for id in allFolders { try await store.deleteForever(id) }
        }
    }

    func duplicate(_ id: NotebookID) {
        guard let source = notebook(id) else { return }
        let copy = NotebookInfo(title: "\(source.title) copy", cover: source.cover, folder: source.folder,
                                isLocked: source.isLocked)
        contents.notebooks.append(copy)
        save { try await $0.duplicate(id, as: copy) }
    }

    /// Adds pages at the end of another notebook, open or not. True once they are on disk.
    func append(_ pages: [PageDocument], to id: NotebookID) async -> Bool {
        guard !pages.isEmpty, let document = await document(for: id) else { return false }
        document.insert(pages, at: document.pages.count)
        do {
            try await document.session.flush()
            return true
        } catch {
            problem = "The pages could not be saved. \(error.localizedDescription)"
            return false
        }
    }

    /// Saves run one after another, in the order they were asked for.
    private func save(_ work: @escaping @Sendable (any LibraryStoring) async throws -> Void) {
        let store = store, before = saving
        changes += 1
        saving = Task {
            await before?.value
            do {
                try await work(store)
            } catch {
                problem = "A change could not be saved. \(error.localizedDescription)"
            }
        }
    }

    // MARK: Open notebooks

    /// Nil when it cannot be opened, which is reported.
    func document(for id: NotebookID) async -> EditorDocument? {
        if let open = documents[id] { return open }
        await saving?.value
        guard let info = notebook(id) else { return nil }
        do {
            let session = try await store.open(id)
            // Someone else may have opened it while this waited.
            if let open = documents[id] { return open }
            let document = EditorDocument(id: id, title: info.title, session: session)
            document.didRename = { [weak self] title in self?.change(id) { $0.title = title } }
            document.didChange = { [weak self] in self?.noteChange(in: id) }
            documents[id] = document
            return document
        } catch {
            problem = "\u{201C}\(info.title)\u{201D} could not be opened. \(error.localizedDescription)"
            return nil
        }
    }

    /// A notebook is open in one window at a time. The window that had it closes its tab.
    func claim(_ document: EditorDocument, closing: @escaping () -> Void) {
        let id = document.id
        let former = owners.updateValue(closing, forKey: id)
        former?()
        owners[id] = closing
        documents[id] = document
    }

    func release(_ id: NotebookID) { owners[id] = nil }

    private func closeUnreachable() {
        let kept = Set(reachable.map(\.id))
        for (id, close) in owners where !kept.contains(id) { close() }
    }

    /// Strokes are on their way to the disk already. This keeps the date and finds out about errors.
    private func noteChange(in id: NotebookID) {
        if let edited = notebook(id)?.edited, Date().timeIntervalSince(edited) > 30 { change(id) { $0.edited = Date() } }
        lateFlush?.cancel()
        lateFlush = Task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { await flush() }
        }
    }

    /// Returns once everything is on disk.
    func flush() async {
        await saving?.value
        var unsaved: Set<NotebookID> = []
        for (id, document) in Array(documents) {
            do {
                try await document.session.flush()
            } catch {
                unsaved.insert(id)
                problem = "\u{201C}\(document.title)\u{201D} could not be saved. \(error.localizedDescription)"
            }
        }
        // What is not on disk stays in memory for the next try.
        for id in Array(documents.keys) where owners[id] == nil && !unsaved.contains(id) { documents[id] = nil }
    }

    // MARK: Lock

    /// True at once for a notebook that is not locked. The reason is shown with the question.
    func unlock(_ id: NotebookID, reason: String? = nil) async -> Bool {
        guard let info = notebook(id), info.isLocked else { return true }
        return await Self.authenticate(reason: reason ?? "Open \u{201C}\(info.title)\u{201D}")
    }

    /// Touch ID, Face ID or the passcode of the iPad. Without a passcode there is nothing to ask for.
    nonisolated static func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return true }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }

    static var canLock: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }
}
