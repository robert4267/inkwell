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

    init(library: LibraryModel) { self.library = library }

    /// Asks for the passcode first when the notebook is locked.
    func open(_ id: NotebookID) async {
        guard await library.unlock(id), let document = await library.document(for: id) else { return }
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
        remember()
        isArriving = true
        arrival = .now
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            isArriving = false
        }
        Task { await library.flush() }
    }

    /// Back to the notebook that was on screen.
    func returnToEditor() {
        // The way back lies where "+" was, so a late second tap would undo the first.
        if let arrival, arrival.duration(to: .now) < .milliseconds(800) { return }
        guard editor != nil else { return }
        Motion.perform(Motion.standard) { showsLibrary = false }
        remember()
    }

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
