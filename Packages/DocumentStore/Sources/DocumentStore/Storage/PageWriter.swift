import CoreContracts
import Foundation

/// Carries out the work of one open notebook, in order. Lives inside the task of its session.
///
/// A change goes to the end of the page's log, which is quick. From time to time the page is written as a whole
/// and the log goes away. A page that could not be saved stays in memory, and `flush` tries again.
final class PageWriter {
    /// While writing. A log longer than its page file is not worth keeping.
    private static let longestLog = 1 << 20
    /// When there is a pause.
    private static let longestRestingLog = 1 << 18

    private struct Files {
        let revision: UInt64
        let pageBytes: Int
        var logBytes = 0
        var isLogOnDisk = true
        /// The content of the files. Only since the last flush.
        var page: PageDocument?
    }

    private let folder: NotebookFolder
    private let core: SessionCore
    private let hook: SaveHook?
    /// Pages changed in this session.
    private var files: [PageID: Files] = [:]
    /// The generation that is on disk.
    private var saved: [PageID: Int] = [:]
    private var failed: Set<PageID> = []
    private var failedOutline: NotebookOutline?
    private var firstError: (any Error)?

    init(folder: NotebookFolder, core: SessionCore, hook: SaveHook?) {
        self.folder = folder
        self.core = core
        self.hook = hook
    }

    /// Does everything that waits.
    func run() {
        while true {
            let batch = core.takeWork()
            guard !batch.isEmpty else { return }
            for (i, work) in batch.enumerated() {
                if case .barrier(let done) = work {
                    done(core.isDiscarded ? nil : flush())
                    continue
                }
                guard !core.isDiscarded else { continue }
                switch work {
                case .record(let edit, let page, let generation):
                    attempt(page.id, generation) { try log(edit, page) }
                case .write(let page, let generation):
                    attempt(page.id, generation) { try save(page) }
                case .erase(let pages, let generation):
                    for id in pages { attempt(id, generation) { try remove(id) } }
                    try? folder.removeUnusedAssets()
                case .outline(let outline):
                    // Several in a row happen while pages are turned.
                    if i + 1 < batch.count, case .outline = batch[i + 1] { continue }
                    save(outline)
                case .barrier:
                    break
                }
            }
        }
    }

    /// The session is gone. Leaves whole page files behind, so that the next start is quick.
    func close() {
        run()
        guard !core.isDiscarded else { return }
        _ = flush()
        for (id, state) in files where state.logBytes > 0 && !failed.contains(id) {
            // The log stays when this fails. It is complete.
            guard let loaded = try? folder.load(id), !loaded.isLogDamaged else { continue }
            try? save(loaded.page)
        }
    }

    // MARK: Steps

    private func attempt(_ id: PageID, _ generation: Int, _ step: () throws -> Void) {
        // A retry may have saved newer content already. After a failure the log would have a gap.
        guard generation > saved[id] ?? 0, !failed.contains(id) else { return }
        do {
            try step()
            saved[id] = generation
            core.release(id, generation)
        } catch {
            failed.insert(id)
            firstError = firstError ?? error
        }
    }

    private func log(_ edit: PageEdit, _ page: PageDocument) throws {
        guard !edit.isEmpty else { return }
        guard var state = files[page.id] ?? folder.continuable(page.id).map({
            Files(revision: $0.revision, pageBytes: $0.size)
        }) else { return try save(page) }
        for asset in PageCodec.assets(addedBy: edit) { try folder.store(asset) }
        let record = try PageCodec.encode(edit)
        // When a whole page does not fit on the disk any more, a short record still may.
        if state.logBytes + record.count > max(Self.longestLog, state.pageBytes), (try? save(page)) != nil { return }

        let isNew = state.logBytes == 0
        let bytes = isNew ? PageCodec.logStart(revision: state.revision) + record : record
        try SafeFile.append(Data(bytes), to: folder.logFile(page.id), startingAnew: isNew)
        hook?(.logged)
        state.logBytes += bytes.count
        state.isLogOnDisk = false
        state.page = page
        files[page.id] = state
    }

    private func save(_ page: PageDocument) throws {
        if files[page.id] == nil { try folder.setAsideDamage(page.id) }
        let new = try folder.save(page, hook: hook)
        files[page.id] = Files(revision: new.revision, pageBytes: new.size)
        // One that stays is ignored, because it names another revision.
        try? SafeFile.remove(folder.logFile(page.id))
        hook?(.logRemoved)
    }

    private func remove(_ id: PageID) throws {
        files[id] = nil
        try folder.removePage(id)
    }

    private func save(_ outline: NotebookOutline) {
        failedOutline = outline
        // The saved outline must not name a page that is nowhere.
        guard !outline.pages.contains(where: { failed.contains($0.id) && !SafeFile.exists(folder.pageFile($0.id)) }) else {
            return
        }
        do {
            try folder.write(outline)
            failedOutline = nil
        } catch {
            firstError = firstError ?? error
        }
    }

    /// Nil once everything so far is on disk.
    private func flush() -> (any Error)? {
        for id in Array(failed) {
            guard let held = core.held(id) else { continue }
            failed.remove(id)
            attempt(id, held.generation) {
                if let page = held.page { try save(page) } else { try remove(id) }
            }
        }
        if let outline = failedOutline { save(outline) }
        for id in Array(files.keys) where !failed.contains(id) { settle(id) }

        let error = firstError
        firstError = nil
        return failed.isEmpty && failedOutline == nil ? nil : error ?? StorageError.cannotWrite
    }

    /// Makes sure that a log survives a power cut, or writes the page as a whole when the log has grown.
    private func settle(_ id: PageID) {
        guard let state = files[id], state.logBytes > 0, let page = state.page else { return }
        // Its files may only change while it is held.
        let generation = core.hold(page)
        if state.logBytes >= min(state.pageBytes / 2, Self.longestRestingLog), (try? save(page)) != nil {
            if let generation { core.release(id, generation) }
            return
        }
        do {
            if !state.isLogOnDisk {
                try SafeFile.sync(folder.logFile(id))
                SafeFile.syncFolder(folder.pages)
            }
            files[id]?.isLogOnDisk = true
            files[id]?.page = nil
            if let generation { core.release(id, generation) }
        } catch {
            // The page is held, so the next flush can write it as a whole.
            failed.insert(id)
            firstError = firstError ?? error
        }
    }
}
