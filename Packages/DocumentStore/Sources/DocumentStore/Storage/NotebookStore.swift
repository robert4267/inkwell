import CoreContracts
import Foundation

/// What `NotebookStore.merge(from:)` added.
public struct MergeReport: Sendable, Equatable {
    public var notebooks: Int
    public var folders: Int
    /// Titles of notebooks that could not be read.
    public var problems: [String]
    /// The file with the user's stickers, when the backup holds one.
    public var stickers: Data?

    public init(notebooks: Int = 0, folders: Int = 0, problems: [String] = []) {
        self.notebooks = notebooks
        self.folders = folders
        self.problems = problems
    }
}

/// The library on disk. See `LibraryFiles` and `NotebookFolder` for what lies where.
///
/// While a notebook is open, its pages and outline belong to the task of its session. Everything else that needs
/// these files goes through `settled`, so nobody ever sees them half changed.
public actor NotebookStore: LibraryStoring {
    private struct Open {
        weak var session: StoredSession?
        let worker: Task<Void, Never>
    }

    private static let unnamed = "a notebook whose name cannot be read"

    private let files: LibraryFiles
    private let hook: SaveHook?
    private var sessions: [NotebookID: Open] = [:]
    private var isPrepared = false
    /// Notebooks whose list of pages had to be made anew.
    private var rebuilt: Set<NotebookID> = []

    /// Does not touch the disk. Errors show on first use.
    public init(root: URL) {
        files = LibraryFiles(root: root)
        hook = nil
    }

    /// For tests.
    init(root: URL, hook: @escaping SaveHook) {
        files = LibraryFiles(root: root)
        self.hook = hook
    }

    public static var defaultRoot: URL {
        URL.applicationSupportDirectory.appending(path: "Library", directoryHint: .isDirectory)
    }

    private func prepare() throws {
        guard !isPrepared else { return }
        try files.prepare()
        isPrepared = true
    }

    /// Runs `work` when the files of the notebook hold everything that was changed, and nobody is changing them.
    private func settled<T: Sendable>(_ id: NotebookID,
                                      _ work: @escaping @Sendable () throws -> T) async throws -> T {
        if let session = await openSession(id) { return try await session.whenSaved(work) }
        return try work()
    }

    /// Nil when the notebook is closed, and its files are at rest until the next `await`.
    private func openSession(_ id: NotebookID) async -> StoredSession? {
        while let open = sessions[id] {
            if let session = open.session { return session }
            await open.worker.value
            if sessions[id]?.worker == open.worker { sessions[id] = nil }
        }
        return nil
    }

    // MARK: Library

    public func contents() async throws -> (library: LibraryContents, problems: [String]) {
        try prepare()
        let index = LibraryIndex(file: files.index)
        let known = index.entries()
        var changed: [String: LibraryIndex.Entry] = [:]
        var problems: [String] = []

        /// Nil when there is no such file.
        func read<T>(_ name: String, _ file: URL, _ decode: (Data) throws -> T) throws -> T? {
            guard let stamp = LibraryIndex.stamp(of: file) else { return nil }
            if let entry = known[name], entry.stamp == stamp, let value = try? decode(entry.content) { return value }
            guard let content = try SafeFile.read(file).map({ Data($0) }) else { return nil }
            let value = try decode(content)
            changed[name] = LibraryIndex.Entry(stamp: stamp, content: content)
            return value
        }

        var folders: [LibraryFolder] = []
        do {
            folders = try read("folders", files.folders, LibraryFiles.folders(in:)) ?? []
        } catch {
            problems.append("the list of folders")
        }
        folders = Self.untangled(folders)
        let folderIDs = Set(folders.map(\.id))

        var notebooks: [NotebookInfo] = []
        var names: Set<String> = ["folders"]
        for id in try files.notebooks() {
            let name = id.rawValue.uuidString, folder = files.notebook(id)
            names.insert(name)
            var info = try? read(name, folder.info) { try LibraryFiles.info(in: $0, of: id) }
            // Without its list of pages a notebook still opens, as long as there are pages.
            guard info != nil, SafeFile.exists(folder.outline) || (try? folder.pageIDs())?.isEmpty == false else {
                let title = info?.title ?? known[name].flatMap { try? LibraryFiles.info(in: $0.content, of: id).title }
                problems.append(title ?? Self.unnamed)
                continue
            }
            // Something in a folder that is not there would never be seen again.
            if let place = info?.folder, !folderIDs.contains(place) { info?.folder = nil }
            if let info { notebooks.append(info) }
        }
        index.update(changed: changed, removed: known.keys.filter { !names.contains($0) })
        notebooks.sort { $0.created < $1.created }
        return (LibraryContents(folders: folders, notebooks: notebooks), problems)
    }

    /// Moves folders to the top level when their parent is missing or lies inside of them.
    private static func untangled(_ folders: [LibraryFolder]) -> [LibraryFolder] {
        var parents = Dictionary(folders.map { ($0.id, $0.parent) }, uniquingKeysWith: { first, _ in first })
        return folders.map { folder in
            var result = folder
            var seen: Set<FolderID> = [], next = folder.parent
            while let parent = next, seen.insert(parent).inserted {
                guard parent != folder.id, let above = parents[parent] else {
                    if parent == folder.id || parent == folder.parent {
                        result.parent = nil
                        parents[folder.id] = .some(nil)
                    }
                    break
                }
                next = above
            }
            return result
        }
    }

    public func save(_ folder: LibraryFolder) async throws {
        try prepare()
        try files.changeFolders { all in
            if let i = all.firstIndex(where: { $0.id == folder.id }) { all[i] = folder } else { all.append(folder) }
        }
    }

    public func deleteForever(_ folder: FolderID) async throws {
        try prepare()
        try files.changeFolders { $0.removeAll { $0.id == folder } }
    }

    // MARK: Notebooks

    public func create(_ notebook: NotebookInfo, pages: [PageDocument]) async throws {
        try prepare()
        guard !pages.isEmpty else { throw StorageError.noPages }
        try files.build(notebook.id) { draft in
            try draft.create()
            for page in pages { try draft.save(page, syncsFolder: false) }
            try draft.write(NotebookOutline(pages: pages.map(PageInfo.init)))
            try files.write(notebook, to: draft)
        }
    }

    public func save(_ notebook: NotebookInfo) async throws {
        try prepare()
        let folder = files.notebook(notebook.id)
        guard folder.exists else { throw StorageError.missingNotebook }
        try files.write(notebook, to: folder)
    }

    public func duplicate(_ id: NotebookID, as copy: NotebookInfo) async throws {
        try prepare()
        try await settled(id) { [files] in
            let source = files.notebook(id)
            guard source.exists else { throw StorageError.missingNotebook }
            try files.build(copy.id) { draft in
                try draft.create()
                try source.copyPages(to: draft)
                try files.write(copy, to: draft)
            }
        }
    }

    public func deleteForever(_ notebook: NotebookID) async throws {
        try prepare()
        if let session = await openSession(notebook) {
            session.core.discard()
            try await session.whenSaved { [files] in try files.remove(notebook) }
            if sessions[notebook]?.session === session { sessions[notebook] = nil }
        } else {
            try files.remove(notebook)
        }
    }

    public func open(_ id: NotebookID) async throws -> any NotebookSession {
        try prepare()
        if let session = await openSession(id) { return session }
        let folder = files.notebook(id)
        guard folder.exists else { throw StorageError.missingNotebook }
        var outline: NotebookOutline
        do {
            outline = try folder.readOutline()
        } catch StorageError.damaged {
            outline = try folder.rebuildOutline()
            rebuilt.insert(id)
        }
        if let complete = try? folder.addingLostPages(to: outline), complete != outline {
            outline = complete
            // When this fails, they are found again next time.
            try? folder.write(outline)
        }
        // Only frees space, so the notebook opens without it too.
        try? folder.tidy(outline)
        let session = StoredSession(folder: folder, outline: outline, hook: hook)
        sessions[id] = Open(session: session, worker: session.worker)
        return session
    }

    /// True once after the list of pages of a notebook had to be made anew. The user should know.
    public func takeRebuilt(_ id: NotebookID) -> Bool { rebuilt.remove(id) != nil }

    // MARK: Copies of the whole library

    /// A complete copy, also of notebooks that are open. `directory` must not exist.
    public func snapshot(to directory: URL) async throws {
        try prepare()
        guard !SafeFile.exists(directory) else { throw StorageError.alreadyExists }
        let copy = LibraryFiles(root: directory)
        do {
            try SafeFile.createFolder(directory)
            for id in try files.notebooks() {
                try Task.checkCancellation()
                try await settled(id) { [files] in
                    let source = files.notebook(id)
                    // It may have been deleted since the list was made.
                    guard source.exists else { return }
                    try FileManager.default.copyItem(at: source.url, to: copy.notebook(id).url)
                }
            }
            if SafeFile.exists(files.folders) {
                try FileManager.default.copyItem(at: files.folders, to: copy.folders)
            }
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    /// Adds everything from a snapshot and replaces nothing. A notebook that is here already with other content is
    /// added a second time, with "(backup)" after its title.
    public func merge(from directory: URL) async throws -> MergeReport {
        try prepare()
        let other = LibraryFiles(root: directory)
        var report = MergeReport()
        let incoming: [LibraryFolder]
        do {
            incoming = try other.readFolders()
        } catch StorageError.damaged {
            incoming = []
            report.problems.append("the list of folders")
        }
        if !incoming.isEmpty {
            var added = 0
            try files.changeFolders { all in
                let known = Set(all.map(\.id))
                let new = incoming.filter { !known.contains($0.id) }
                added = new.count
                all += new
            }
            report.folders = added
        }
        let inTrash = Self.foldersInTrash(try files.readFolders())
        for id in try other.notebooks() {
            // Lets a notebook be opened in between.
            await Task.yield()
            try Task.checkCancellation()
            var info = try? other.readInfo(id)
            // Nobody would find it in a folder that was thrown away meanwhile.
            if let folder = info?.folder, inTrash.contains(folder) { info?.folder = nil }
            do {
                guard let info else { throw StorageError.damaged }
                if try await add(info, from: other.notebook(id)) { report.notebooks += 1 }
            } catch StorageError.damaged {
                report.problems.append(info?.title ?? Self.unnamed)
            }
        }
        return report
    }

    /// False when it is here already.
    /// Those in the trash, and those inside them.
    private static func foldersInTrash(_ all: [LibraryFolder]) -> Set<FolderID> {
        var found = Set(all.filter { $0.trashed != nil }.map(\.id)), count = -1
        while found.count != count {
            count = found.count
            for folder in all { if let parent = folder.parent, found.contains(parent) { found.insert(folder.id) } }
        }
        return found
    }

    private func add(_ info: NotebookInfo, from source: NotebookFolder) async throws -> Bool {
        _ = try source.readOutline()
        guard files.notebook(info.id).exists else {
            try copy(source, as: info)
            return true
        }
        let title = "\(info.title) (backup)"
        // The second one is there when the same backup was restored before.
        let namesakes = try files.notebooks().filter { id in
            id != info.id && (try? files.readInfo(id))?.title == title
        }
        for id in [info.id] + namesakes {
            let isHere = try await settled(id) { [files] in (try? files.notebook(id).covers(source)) ?? false }
            if isHere { return false }
        }
        // Locked since the backup was made means that nobody else should read it.
        let isLocked = info.isLocked || (try? files.readInfo(info.id))?.isLocked == true
        try copy(source, as: NotebookInfo(title: title, cover: info.cover, folder: info.folder,
                                          isFavorite: info.isFavorite, isLocked: isLocked, created: info.created,
                                          edited: info.edited, trashed: info.trashed))
        return true
    }

    private func copy(_ source: NotebookFolder, as info: NotebookInfo) throws {
        try files.build(info.id) { draft in
            try FileManager.default.copyItem(at: source.url, to: draft.url)
            // An empty folder may have been left out of an archive.
            try draft.create()
            try files.write(info, to: draft)
        }
    }
}
