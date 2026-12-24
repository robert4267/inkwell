import CoreContracts
import Foundation
import Synchronization

/// One open notebook on disk. Changes are kept in memory until `PageWriter` has written them,
/// which it does in order, in a task of its own. The task ends once the session is no longer used.
final class StoredSession: NotebookSession {
    let core: SessionCore
    /// Finished when the notebook is closed and its files are at rest.
    let worker: Task<Void, Never>
    private let folder: NotebookFolder
    private let wake: AsyncStream<Void>.Continuation

    init(folder: NotebookFolder, outline: NotebookOutline, hook: SaveHook?) {
        let core = SessionCore(outline: outline)
        let (signals, wake) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        self.folder = folder
        self.core = core
        self.wake = wake
        worker = Task.detached(priority: .userInitiated) {
            let writer = PageWriter(folder: folder, core: core, hook: hook)
            for await _ in signals { writer.run() }
            writer.close()
        }
    }

    deinit { wake.finish() }

    /// The newest one, also before it is on disk.
    var outline: NotebookOutline { core.outline }

    func page(_ id: PageID) throws -> PageDocument {
        while true {
            let before = core.look(at: id)
            if let held = before.held {
                guard let page = held.page else { throw StorageError.missingPage }
                return page
            }
            let result = Result { try folder.load(id).page }
            // Files of a page change only while it is held in memory. If that began meanwhile, look again.
            if core.look(at: id).change == before.change { return try result.get() }
        }
    }

    func record(_ edit: PageEdit, page: PageDocument) {
        core.change(page, edit: edit)
        wake.yield()
    }

    func write(_ page: PageDocument) {
        core.change(page, edit: nil)
        wake.yield()
    }

    func erase(_ pages: [PageID]) {
        core.erase(pages)
        wake.yield()
    }

    func save(_ outline: NotebookOutline) {
        core.change(outline)
        wake.yield()
    }

    func flush() async throws { try await whenSaved {} }

    /// Runs `work` once everything so far is on disk, and before anything that comes later.
    func whenSaved<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, any Error>) in
            core.add { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(with: Result { try work() })
                }
            }
            wake.yield()
        }
    }
}

/// What a session and its writer share: the newest content that is not on disk yet, and the work to do.
final class SessionCore: Sendable {
    enum Work: Sendable {
        case record(PageEdit, PageDocument, generation: Int)
        case write(PageDocument, generation: Int)
        case erase([PageID], generation: Int)
        case outline(NotebookOutline)
        /// Called with nil once everything before it is on disk.
        case barrier(@Sendable ((any Error)?) -> Void)
    }

    struct Held: Sendable {
        /// Nil for an erased page.
        let page: PageDocument?
        let generation: Int
    }

    private struct State {
        var outline: NotebookOutline
        var held: [PageID: Held] = [:]
        /// The newest generation of each page, also after it was let go.
        var changes: [PageID: Int] = [:]
        var clock = 0
        var work: [Work] = []
        var isDiscarded = false

        mutating func hold(_ id: PageID, _ page: PageDocument?) -> Int {
            clock += 1
            held[id] = Held(page: page, generation: clock)
            changes[id] = clock
            return clock
        }
    }

    private let state: Mutex<State>

    init(outline: NotebookOutline) { state = Mutex(State(outline: outline)) }

    // MARK: For the session

    var outline: NotebookOutline { state.withLock { $0.outline } }

    func look(at id: PageID) -> (held: Held?, change: Int?) { state.withLock { ($0.held[id], $0.changes[id]) } }

    func change(_ page: PageDocument, edit: PageEdit?) {
        state.withLock { state in
            guard !state.isDiscarded else { return }
            let generation = state.hold(page.id, page)
            if let edit {
                state.work.append(.record(edit, page, generation: generation))
            } else {
                state.work.append(.write(page, generation: generation))
            }
        }
    }

    func erase(_ pages: [PageID]) {
        state.withLock { state in
            guard !state.isDiscarded, !pages.isEmpty else { return }
            var generation = 0
            for id in pages { generation = state.hold(id, nil) }
            state.work.append(.erase(pages, generation: generation))
        }
    }

    func change(_ outline: NotebookOutline) {
        state.withLock { state in
            state.outline = outline
            if !state.isDiscarded { state.work.append(.outline(outline)) }
        }
    }

    func add(barrier: @escaping @Sendable ((any Error)?) -> Void) {
        state.withLock { $0.work.append(.barrier(barrier)) }
    }

    /// The notebook is being deleted. Nothing is written any more.
    func discard() { state.withLock { $0.isDiscarded = true } }

    // MARK: For the writer

    var isDiscarded: Bool { state.withLock { $0.isDiscarded } }

    func takeWork() -> [Work] {
        state.withLock { state in
            let work = state.work
            state.work = []
            return work
        }
    }

    func held(_ id: PageID) -> Held? { state.withLock { $0.held[id] } }

    /// Holds a page that was let go, so that its files may change. Nil when newer content is held.
    func hold(_ page: PageDocument) -> Int? {
        state.withLock { state in state.held[page.id] == nil ? state.hold(page.id, page) : nil }
    }

    /// Lets go of a page that is on disk, unless there is newer content.
    func release(_ id: PageID, _ generation: Int) {
        // Freed outside the lock, because a full page takes a while.
        let freed: Held? = state.withLock { state in
            guard let held = state.held[id], held.generation <= generation else { return nil }
            state.held[id] = nil
            return held
        }
        withExtendedLifetime(freed) {}
    }
}
