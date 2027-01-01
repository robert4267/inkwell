import CoreContracts
import Foundation
import Observation

/// One window: the library, and the editor once a notebook is open.
@MainActor
@Observable
final class AppWindow {
    /// What to open again after the app was closed.
    struct Memory: Codable, Equatable {
        var tabs: [NotebookID] = []
        var active: NotebookID?
        var showsLibrary = true
    }

    let library: LibraryModel
    private(set) var editor: EditorModel?
    private(set) var showsLibrary = true
    private(set) var memory = Memory()
    /// Just after leaving a notebook. A second tap on the button that led here must not hit what lies there now.
    private(set) var isArriving = false
    @ObservationIgnored private var arrival: ContinuousClock.Instant?
    /// Locked notebooks in the tabs that ask for the passcode again before they show a page.
    private(set) var closedOff: Set<NotebookID> = []
    @ObservationIgnored private var isAsking = false
    /// When the app went to the background.
    @ObservationIgnored private var left: ContinuousClock.Instant?
    @ObservationIgnored private(set) lazy var imports = FileImports(window: self)

    init(library: LibraryModel) { self.library = library }

    /// Asks for the passcode first when the notebook is locked.
    func open(_ id: NotebookID) async {
        guard await library.unlock(id) else { return }
        closedOff.remove(id)
        guard let document = await library.document(for: id) else { return }
        show(document)
    }

    private func show(_ document: EditorDocument) {
        let id = document.id
        if editor?.workspace.documents.contains(where: { $0 === document }) != true {
            library.claim(document, for: self) { [weak self] in self?.closeTab(id) }
        }
        if let editor {
            editor.open(document)
        } else {
            do {
                let new = try EditorModel(document: document, defaults: .standard)
                new.goHome = { [weak self] in self?.goHome() }
                new.closeLast = { [weak self] in self?.closeEditor() }
                new.tabsChanged = { [weak self] in self?.tabsChanged() }
                editor = new
            } catch {
                library.release(id)
                library.problem = "The notebook could not be opened. \(error.localizedDescription)"
                return
            }
        }
        Motion.perform(Motion.standard) { showsLibrary = false }
        tabsChanged()
    }

    func goHome() {
        editor?.finishEditing()
        library.noteLastChanges()
        Motion.perform(Motion.standard) { showsLibrary = true }
        closeOff()
        remember()
        isArriving = true
        arrival = .now
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            isArriving = false
        }
        Task { await library.flush() }
    }

    /// Back to the notebook that was on screen. A locked one asks first.
    func returnToEditor() {
        // The way back lies where "+" was, so a late second tap would undo the first.
        if let arrival, arrival.duration(to: .now) < .milliseconds(450) { return }
        guard editor != nil else { return }
        guard asksAgain else { return showEditor() }
        Task { if await unlockEditor(), editor != nil { showEditor() } }
    }

    private func showEditor() {
        Motion.perform(Motion.standard) { showsLibrary = false }
        remember()
    }

    // MARK: Lock

    /// True when the notebook in front must not show its pages yet.
    var asksAgain: Bool {
        guard let id = editor?.document.id else { return false }
        return closedOff.contains(id) && isLocked(id)
    }

    func cover(isInFront: Bool) -> PageCover {
        guard let editor, !showsLibrary, isLocked(editor.document.id) else { return .none }
        if asksAgain { return .asking }
        return isInFront ? .none : .hidden
    }

    /// Asks for the passcode where that is needed. False when it was refused, or is being asked for already.
    @discardableResult
    func unlockEditor() async -> Bool {
        guard asksAgain, let id = editor?.document.id else { return true }
        guard !isAsking else { return false }
        isAsking = true
        defer { isAsking = false }
        guard await library.unlock(id) else { return false }
        closedOff.remove(id)
        return editor?.document.id == id
    }

    func leaveApp(at time: ContinuousClock.Instant = .now) { if left == nil { left = time } }

    /// After more than a minute somebody else may hold the iPad.
    func returnToApp(at time: ContinuousClock.Instant = .now) {
        guard let left else { return }
        self.left = nil
        guard left.duration(to: time) > .seconds(60) else { return }
        closeOff()
        if asksAgain, !showsLibrary { editor?.finishEditing() }
    }

    private func isLocked(_ id: NotebookID) -> Bool { library.notebook(id)?.isLocked == true }

    private func closeOff() {
        for document in editor?.workspace.documents ?? [] where isLocked(document.id) { closedOff.insert(document.id) }
    }

    // MARK: Tabs

    /// Another window has opened a notebook that was open here.
    func wasTaken(_ title: String) { imports.message = "\u{201C}\(title)\u{201D} is now open in another window." }

    private func closeTab(_ id: NotebookID) {
        guard let editor, let document = editor.workspace.documents.first(where: { $0.id == id }) else { return }
        editor.close(document)
    }

    private func closeEditor() {
        library.noteLastChanges()
        editor?.workspace.documents.forEach { library.release($0.id) }
        Motion.perform(Motion.standard) {
            showsLibrary = true
            editor = nil
        }
        remember()
        Task { await library.flush() }
    }

    private func tabsChanged() {
        let open = Set(editor?.workspace.documents.map(\.id) ?? [])
        for id in memory.tabs where !open.contains(id) { library.release(id) }
        closedOff.formIntersection(open)
        remember()
        Task { await library.flush() }
    }

    private func remember() {
        memory = Memory(tabs: editor?.workspace.documents.map(\.id) ?? [], active: editor?.document.id,
                        showsLibrary: showsLibrary)
    }

    /// Opens the tabs of last time. Locked notebooks stay closed.
    func restore(_ saved: Memory) async {
        guard editor == nil else { return }
        let known = saved.tabs.filter { id in library.reachable.contains { $0.id == id && !$0.isLocked } }
            .filter { !library.isOpen($0, elsewhereThan: self) }
        // In their order, then the one that was in front once more.
        for id in known { if let document = await library.document(for: id) { show(document) } }
        if let id = saved.active, known.contains(id), let document = await library.document(for: id) { show(document) }
        if saved.showsLibrary { goHome() }
    }
}
