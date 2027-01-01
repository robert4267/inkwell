import CoreContracts
import DocumentStore
import InkEngine
import Observation
import UIKit

/// Where the page sits on screen. Separate from `EditorModel` because it changes on every
/// frame of a pinch, and only overlays should follow it.
@MainActor
@Observable
final class CanvasCamera {
    fileprivate(set) var transform = PageTransform.identity
    /// 1 means the page is as wide as the view.
    fileprivate(set) var zoomReadout: CGFloat = 1
}

/// Fast-changing traces drawn by overlays.
@MainActor
@Observable
final class CanvasTrace {
    /// Lasso being drawn, page space.
    fileprivate(set) var lasso: [CGPoint] = []
    /// Newest laser positions, page space, one array per touch. The laser overlay lets them fade.
    fileprivate(set) var laser: [CGPoint] = []
    fileprivate(set) var laserPhase = InputPhase.ended
    /// Item being dragged out with the shape, text or note tool.
    fileprivate(set) var draft: PageItem?
    fileprivate(set) var hover: HoverPreview?
}

/// Joins the open notebook, the tools, input, undo and drawing. One per window.
@MainActor
@Observable
final class EditorModel {
    let workspace: Workspace
    private(set) var document: EditorDocument
    /// The page on screen.
    private(set) var page: PageDocument
    private(set) var tools = ToolState()
    private(set) var canUndo = false
    private(set) var canRedo = false

    private(set) var selection: PageSelection?
    /// How far the selection has been dragged, scaled or rotated since it was made or last committed.
    private(set) var selectionTransform = CGAffineTransform.identity
    private(set) var isTransformingSelection = false
    /// Item whose text is being typed.
    private(set) var editingItem: ItemID?

    var ruler: RulerEdge? { didSet { syncInput() } }
    var showsZoomWindow = false
    var showsTimer = false
    /// Goes on while its panel is closed.
    @ObservationIgnored let timer = PageTimer()
    var showsPagePanel = false
    var showsPerformance = false
    var showsGhostOverlay = false
    /// View-space centre of the squeeze palette.
    var palette: CGPoint?
    /// While the pencil or a finger is doing a tool's work.
    private(set) var isDrawing = false
    /// Page-space point of the menu that a held finger opens.
    var pageMenu: CGPoint?
    /// A link the user tapped, for the interface to open.
    var openedURL: URL?

    @ObservationIgnored let camera = CanvasCamera()
    @ObservationIgnored let trace = CanvasTrace()
    @ObservationIgnored let zoomWindow = ZoomWindowState()
    @ObservationIgnored let media = MediaSession()
    /// Bottom of the canvas covered by the keyboard while typing on the page.
    var keyboardInset: CGFloat = 0
    @ObservationIgnored let counters = PerformanceCounters()
    @ObservationIgnored let mailbox = LiveInkMailbox()
    @ObservationIgnored let shaper = StrokeShaper()
    @ObservationIgnored let backdrop = BackdropRenderer()
    @ObservationIgnored let renderer: InkRenderer
    @ObservationIgnored let input: InputCoordinator
    @ObservationIgnored let viewport = ViewportController()
    @ObservationIgnored let recognizer = ShapeRecognizer()

    @ObservationIgnored private var surfaces: [Surface] = []
    @ObservationIgnored private var index = FlatStrokeIndex(strokes: [])
    @ObservationIgnored private var undoStack = UndoStack()
    @ObservationIgnored private let strokeEraser: StrokeEraser
    @ObservationIgnored private let lasso = LassoTool()
    @ObservationIgnored private let scribbles = ScribbleDetector()
    @ObservationIgnored private let loops = LoopDetector()
    @ObservationIgnored private var pendingLoop: (content: EncircledContent, time: TimeInterval)?
    /// Strokes replaced by a clean shape. Late pencil corrections must not bring the old ones back.
    @ObservationIgnored private var tidied: Set<StrokeID> = []
    @ObservationIgnored private var dragStart: CGPoint?
    @ObservationIgnored private let thumbnailer: InkThumbnailer

    /// Another view of the same page, such as the zoom window.
    private struct Surface {
        let renderer: InkRenderer
        weak var view: InkMetalView?
    }

    @ObservationIgnored private let defaults: UserDefaults?
    private static let toolsKey = "editor.tools"

    /// Leaves the editor for the library.
    @ObservationIgnored var goHome: (() -> Void)?
    /// The user closed the only tab.
    @ObservationIgnored var closeLast: (() -> Void)?
    /// A tab was opened, closed or chosen.
    @ObservationIgnored var tabsChanged: (() -> Void)?

    /// Remembers the tool settings in `defaults`, when given. Without a document it starts with a temporary one.
    init(document first: EditorDocument? = nil, defaults: UserDefaults? = nil) throws {
        self.defaults = defaults
        workspace = Workspace(first ?? .temporary(title: "Notebook 1"))
        if let data = defaults?.data(forKey: Self.toolsKey),
           let saved = try? JSONDecoder().decode(ToolState.self, from: data) {
            tools = saved
        }
        let document = workspace.active
        self.document = document
        page = document.content(of: document.pages[document.currentIndex])
        renderer = try InkRenderer(shaper: shaper, mailbox: mailbox, counters: counters, backdrop: backdrop)
        thumbnailer = InkThumbnailer(shaper: shaper, backdrop: backdrop)
        input = InputCoordinator(mailbox: mailbox, counters: counters)
        strokeEraser = StrokeEraser(shaper: shaper)
        input.delegate = self
        input.recognizer = recognizer
        input.takesRest = { [weak self] in self?.takeLoop(at: $0, landed: $1) ?? false }
        viewport.delegate = self
        syncInput()
        showCurrentPage()
    }

    // MARK: Tape

    var hasTape: Bool { page.strokes.contains { $0.style.tool == .tape } }
    func revealAllTape() { perform(TapeEditor.revealAll(in: page)) }
    func hideAllTape() { perform(TapeEditor.hideAll(in: page)) }
    func removeAllTape() { perform(TapeEditor.removeAll(in: page)) }

    // MARK: Surfaces

    /// Adds a view that shows the same page and live ink. It gets the current page at once.
    func add(renderer: InkRenderer, view: InkMetalView) {
        surfaces.removeAll { $0.view == nil || $0.renderer === renderer }
        surfaces.append(Surface(renderer: renderer, view: view))
        renderer.enqueuePage(page, change: .reload)
    }

    func remove(renderer: InkRenderer) { surfaces.removeAll { $0.renderer === renderer } }

    private func everyRenderer(_ action: (InkRenderer) -> Void) {
        action(renderer)
        for surface in surfaces where surface.renderer !== renderer { action(surface.renderer) }
    }

    private func needsFrame() { for surface in surfaces { surface.view?.setNeedsInkFrame() } }

    // MARK: Tools

    func send(_ action: ToolAction) {
        let before = tools.kind
        tools.reduce(action)
        saveTools()
        if tools.isReadOnly { pageMenu = nil }
        if tools.kind != before || tools.isReadOnly {
            finishEditing()
            // Elements can keep what was selected as a sticker.
            if ![.lasso, .elements].contains(tools.kind) || tools.isReadOnly { clearSelection() }
        }
        syncInput()
    }

    /// For the plain switches of `ToolState`, such as draw and hold.
    func setOption(_ option: WritableKeyPath<ToolState, Bool>, _ value: Bool) {
        tools[keyPath: option] = value
        saveTools()
        syncInput()
    }

    private func saveTools() {
        guard let defaults, let data = try? JSONEncoder().encode(tools) else { return }
        defaults.set(data, forKey: Self.toolsKey)
    }

    private func syncInput() {
        input.tool = tools.active
        input.options = inputOptions
        viewport.offersNewPage = !tools.isReadOnly
    }

    /// Also used by the zoom window's own input.
    var inputOptions: InputOptions {
        var options = InputOptions()
        options.fingerDraws = tools.fingerDraws
        options.drawAndHold = tools.drawAndHold
        options.straightTools = tools.straightTools
        options.ruler = ruler
        return options
    }

    // MARK: Editing

    /// Applies an edit made against the current page and records it for undo.
    func perform(_ edit: PageEdit) {
        guard !edit.isEmpty, !document.unreadable.contains(page.id) else { return }
        apply(edit)
        undoStack.record(edit)
        refreshUndoState()
    }

    private func apply(_ edit: PageEdit) {
        page = page.applying(edit)
        index.apply(edit)
        document.update(page, after: edit)
        // The disk holds unfinished typing as well, which this edit does not know.
        if draftPage != nil {
            draftPage = nil
            document.session.write(page)
        }
        let page = page
        everyRenderer { $0.enqueuePage(page, change: .edited(edit)) }
    }

    /// While someone types, what was typed last goes first.
    func undo() { if media.editor?.undoTyping() != true { step { $0.undo() } } }
    func redo() { if media.editor?.redoTyping() != true { step { $0.redo() } } }

    private func step(_ take: (inout UndoStack) -> [PageEdit]) {
        guard !tools.isReadOnly else { return }
        let fresh = freshItem
        finishEditing()
        clearSelection()
        // Leaving a new empty box is all there is to undo.
        if let fresh, !page.items.contains(where: { $0.id == fresh }) { return }
        applySteps(take(&undoStack))
        refreshUndoState()
    }

    /// All of them or none. Steps made on another state of the page cannot be used, nor can those before them.
    private func applySteps(_ edits: [PageEdit]) {
        var result = page
        for edit in edits {
            guard result.canApply(edit) else {
                undoStack = UndoStack()
                media.problem = MediaSession.undoLost
                return
            }
            result = result.applying(edit)
        }
        edits.forEach(apply)
    }

    private func refreshUndoState() {
        canUndo = undoStack.canUndo
        canRedo = undoStack.canRedo
    }

    /// Several edits become one undo step.
    func group(_ edits: () -> Void) {
        undoStack.beginGroup()
        edits()
        undoStack.endGroup()
        refreshUndoState()
    }

    /// What "Clear page" takes away.
    enum ClearedPart: Sendable { case everything, writing, highlighter }

    func clearPage(_ part: ClearedPart = .everything) {
        clearSelection()
        finishEditing()
        let strokes = page.strokes.enumerated().filter { part != .highlighter || $0.element.style.tool == .highlighter }
        let items = part == .everything ? page.items : []
        perform(PageEdit(
            removals: strokes.map { .init(index: $0.offset, stroke: $0.element) },
            itemRemovals: items.enumerated().map { .init(index: $0, item: $1) }))
    }

    func setPaper(_ paper: Paper) { perform(page.changingPaper(to: paper)) }

    /// New on the page and not in the undo history yet, because the user still types in it.
    @ObservationIgnored private var freshItem: ItemID?

    /// Puts a new item on the page and selects it, or starts typing when it is text.
    func insert(_ item: PageItem, editsText: Bool = false) {
        clearSelection()
        guard editsText else {
            perform(page.appending(item))
            select(items: [item.id])
            return
        }
        guard !document.unreadable.contains(page.id) else { return }
        finishEditing()
        // Becomes an undo step when typing ends, together with its text.
        apply(page.appending(item))
        freshItem = item.id
        beginEditing(item.id)
    }

    /// Changes one item together with its connectors and the ink on a note.
    func replace(_ item: PageItem) {
        perform(ItemEditor.replace(item, in: page))
        if let selection { self.selection = lasso.refreshed(selection, in: page) }
    }

    func item(_ id: ItemID) -> PageItem? { page.items.first { $0.id == id } }

    /// Centre of what is visible, in page space, for things inserted from a menu.
    var visibleCenter: CGPoint {
        let size = viewSize
        let center = camera.transform.toPage(CGPoint(x: size.width / 2, y: size.height / 2))
        return CGPoint(x: min(max(center.x, 0), page.size.width), y: min(max(center.y, 0), page.size.height))
    }

    @ObservationIgnored private(set) var viewSize = CGSize.zero

    func layout(in size: CGSize) {
        viewSize = size
        viewport.layout(in: size)
    }

    // MARK: Text editing

    /// Where the text was tapped to open it, in page space. The caret goes there.
    @ObservationIgnored private(set) var editingPoint: CGPoint?

    /// The editor view shows the item from now on, so the renderer hides it.
    func beginEditing(_ id: ItemID, at point: CGPoint? = nil) {
        guard editingItem != id else { return }
        finishEditing()
        clearSelection()
        editingPoint = point
        editingItem = id
        syncHidden()
    }

    /// Called by the text editor before it goes away. An empty text box is removed.
    func finishEditing(with item: PageItem) {
        guard editingItem == item.id else { return }
        let isFresh = freshItem == item.id
        freshItem = nil
        if isFresh, let index = page.items.firstIndex(where: { $0.id == item.id }) {
            apply(PageEdit(itemRemovals: [.init(index: index, item: page.items[index])]))
        }
        if case .text(let box) = item.content, box.text.allSatisfy(\.isWhitespace) {
            if !isFresh { perform(ItemEditor.delete(item.id, in: page)) }
        } else {
            perform(isFresh ? page.appending(item) : ItemEditor.replace(item, in: page))
        }
        editingItem = nil
        dropDraft()
        syncHidden()
    }

    // MARK: Typing that is not finished

    /// The page as it is on disk while someone types. Nil when that is `page` itself.
    @ObservationIgnored private var draftPage: PageDocument?
    @ObservationIgnored private var newestDraft: PageItem?
    @ObservationIgnored private var draftTimer: Task<Void, Never>?

    /// Saves typed text about once a second, so that a crash does not take it along. It becomes one undo step at the end.
    func keepDraft(_ item: PageItem) {
        newestDraft = item
        guard draftTimer == nil else { return }
        draftTimer = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { keepDraftNow() }
        }
    }

    func keepDraftNow() {
        draftTimer?.cancel()
        draftTimer = nil
        guard let item = newestDraft, item.id == editingItem, !document.unreadable.contains(page.id) else { return }
        newestDraft = nil
        let saved = draftPage ?? page
        let edit = ItemEditor.replace(item, in: saved)
        guard !edit.isEmpty else { return }
        let new = saved.applying(edit)
        draftPage = new
        document.session.record(edit, page: new)
    }

    /// The page counts again. Writes it as a whole, because what is on disk went its own way.
    private func dropDraft() {
        draftTimer?.cancel()
        draftTimer = nil
        newestDraft = nil
        guard draftPage != nil else { return }
        draftPage = nil
        document.session.write(page)
    }

    /// Set by the text editor while it is open. Must call `finishEditing(with:)`.
    @ObservationIgnored var commitEditor: (() -> Void)?

    func finishEditing() {
        guard editingItem != nil else { return }
        commitEditor?()
        // The editor was not on screen yet.
        if let id = editingItem, id == freshItem, let item = page.items.first(where: { $0.id == id }) {
            finishEditing(with: item)
        }
        editingItem = nil
        dropDraft()
        syncHidden()
    }

    /// Items the overlays draw themselves right now.
    private func syncHidden() {
        var hidden: Set<ItemID> = []
        if let editingItem { hidden.insert(editingItem) }
        if isTransformingSelection, let selection {
            hidden.formUnion(selection.items)
            hidden.formUnion(SelectionPreview.followers(of: Set(selection.items), in: page))
        }
        everyRenderer { $0.enqueueHidden(hidden) }
    }

    // MARK: Selection

    func select(items: [ItemID], strokes: [StrokeID] = []) {
        var strokes = strokes
        for id in items {
            for stroke in ItemEditor.strokes(onNote: id, in: page) where !strokes.contains(stroke) {
                strokes.append(stroke)
            }
        }
        let new = lasso.refreshed(PageSelection(strokes: strokes, items: items, bounds: .zero), in: page)
        endTransform()
        selection = new.isEmpty ? nil : new
    }

    func clearSelection() {
        endTransform()
        selection = nil
        if media.cropping != nil { media.cropping = nil }
    }

    /// Shows the selection moved, scaled or rotated, relative to where it was picked up.
    func transformSelection(_ transform: CGAffineTransform) {
        guard let selection else { return }
        selectionTransform = transform
        if !isTransformingSelection {
            isTransformingSelection = true
            syncHidden()
        }
        guard !selection.strokes.isEmpty else { return }
        let ink = FloatingInk(strokes: Set(selection.strokes), transform: transform)
        everyRenderer { $0.enqueueFloating(ink) }
    }

    func commitSelectionTransform() {
        guard let old = selection, isTransformingSelection else { return }
        perform(lasso.transform(old, by: selectionTransform, in: page))
        let new = lasso.refreshed(old, in: page)
        endTransform()
        selection = new
    }

    private func endTransform() {
        selectionTransform = .identity
        guard isTransformingSelection else { return }
        isTransformingSelection = false
        everyRenderer { $0.enqueueFloating(nil) }
        syncHidden()
    }

    func recolorSelection(_ color: InkColor) {
        guard let selection else { return }
        perform(lasso.recolor(selection, to: color, in: page))
    }

    func deleteSelection() {
        guard let old = selection else { return }
        clearSelection()
        perform(lasso.delete(old, in: page))
    }

    func duplicateSelection() {
        guard let old = selection else { return }
        endTransform()
        let copy = lasso.duplicate(old, offset: CGVector(dx: 16, dy: 16), in: page)
        perform(copy.edit)
        selection = lasso.refreshed(copy.selection, in: page)
    }

    func reorderSelection(toFront: Bool) {
        guard let selection else { return }
        perform(lasso.reorder(selection, toFront: toFront, in: page))
    }

    /// False when it lies there already.
    func canReorderSelection(toFront: Bool) -> Bool {
        guard let selection else { return false }
        return !lasso.reorder(selection, toFront: toFront, in: page).isEmpty
    }

    var canPaste: Bool { PageClipboard.shared.page != nil }

    /// The chosen strokes and everything written on the chosen notes, which leaves together with them.
    func inkOf(_ selection: PageSelection) -> Set<StrokeID> {
        Set(selection.strokes).union(selection.items.flatMap { ItemEditor.strokes(onNote: $0, in: page) })
    }

    /// Where the last paste without a place went, and how many there were.
    private static var pastes: (place: CGPoint, count: Int)?

    func copySelection() {
        guard let selection else { return }
        EditorModel.pastes = nil
        let strokes = inkOf(selection), items = Set(selection.items)
        let copied = PageDocument(size: page.size,
                                  items: page.items.filter { items.contains($0.id) },
                                  strokes: page.strokes.filter { strokes.contains($0.id) })
        PageClipboard.shared.keep(copied)
        Task {
            if !(await PageClipboard.shared.sharePicture(of: copied)) { media.problem = MediaSession.copiedHere }
        }
    }

    func cutSelection() {
        copySelection()
        deleteSelection()
    }

    /// Whatever was copied last, here or in another app. In the middle of the view, or around `point`.
    func pasteNewest(at point: CGPoint? = nil) {
        guard !tools.isReadOnly else { return }
        let board = UIPasteboard.general
        if !PageClipboard.shared.isNewest, board.holdsMedia {
            MediaTransfer.insert(board.itemProviders, into: self, at: point)
        } else if canPaste {
            paste(at: point)
        } else {
            media.problem = MediaSession.nothingToPaste
        }
    }

    /// Pastes in the middle of the view, or around `point` in page space.
    func paste(at point: CGPoint? = nil) {
        guard let source = PageClipboard.shared.page else { return }
        let all = lasso.refreshed(PageSelection(strokes: source.strokes.map(\.id), items: source.items.map(\.id),
                                                bounds: .zero), in: source)
        guard !all.isEmpty else { return }
        var target = point ?? visibleCenter
        if point == nil {
            // One exactly on top of another would look as if nothing happened.
            let earlier = EditorModel.pastes.flatMap { $0.place == target ? $0.count : nil } ?? 0
            EditorModel.pastes = (target, earlier + 1)
            target.x += CGFloat(earlier % 10) * 16
            target.y += CGFloat(earlier % 10) * 16
        }
        let offset = CGVector(dx: target.x - all.bounds.midX, dy: target.y - all.bounds.midY)
        // Duplicating inside the source page gives fresh IDs and keeps connectors attached.
        let copy = lasso.duplicate(all, offset: offset, in: source)
        let strokes = copy.edit.insertions.sorted { $0.index < $1.index }.map(\.stroke)
        let items = copy.edit.itemInsertions.sorted { $0.index < $1.index }.map(\.item)
        clearSelection()
        perform(PageEdit(
            insertions: strokes.enumerated().map { .init(index: page.strokes.count + $0, stroke: $1) },
            itemInsertions: items.enumerated().map { .init(index: page.items.count + $0, item: $1) }))
        if tools.kind != .lasso { send(.select(.lasso)) }
        select(items: items.map(\.id), strokes: strokes.map(\.id))
    }

    // MARK: Pages and tabs

    func open(_ document: EditorDocument) {
        workspace.select(document)
        // Last, because the window remembers which one is in front.
        defer { tabsChanged?() }
        guard document !== self.document else { return }
        leavePage()
        self.document = document
        page = document.content(of: document.pages[document.currentIndex])
        arriveAtPage()
        viewport.showPage(size: page.size)
    }

    func close(_ closing: EditorDocument) {
        // A closed tab can still be tapped while it slides away.
        guard workspace.documents.contains(where: { $0 === closing }) else { return }
        if closing === document { finishEditing() }
        guard workspace.documents.count > 1 else {
            // Another window may show the page next, and its undo steps must fit.
            leavePage()
            closeLast?()
            return
        }
        workspace.close(closing)
        if workspace.active !== document { open(workspace.active) }
        tabsChanged?()
    }

    /// Only the tab in front stays.
    func closeOthers() {
        for other in workspace.documents where other !== document { close(other) }
    }

    func goToPage(_ index: Int) {
        guard document.pages.indices.contains(index), document.pages[index].id != page.id else { return }
        switchPage(to: index)
        viewport.showPage(size: page.size)
    }

    /// A new page like the current one unless given. Goes there.
    func addPage(at index: Int? = nil, paper: Paper? = nil, size: CGSize? = nil) {
        let new = PageDocument(size: size ?? page.size, paper: paper ?? page.paper)
        let target = index ?? document.currentIndex + 1
        document.insert([new], at: target)
        if let i = document.index(of: new.id) { goToPage(i) }
    }

    func duplicatePage(_ id: PageID) {
        guard let i = document.index(of: id), let copy = copies(of: [id]).first else { return }
        document.insert([copy], at: i + 1)
        followPage()
        if id == page.id { goToPage(i + 1) }
    }

    /// Copies of whole pages with new IDs, in page order. For another place or another notebook.
    func copies(of ids: Set<PageID>) -> [PageDocument] {
        if ids.contains(page.id) { finishEditing() }
        return document.pages.filter { ids.contains($0.id) }.compactMap { info in
            // Reading the page is what finds out about damage.
            let source = document.content(of: info)
            guard !document.unreadable.contains(info.id) else { return nil }
            let all = PageSelection(strokes: source.strokes.map(\.id), items: source.items.map(\.id), bounds: .zero)
            let copy = lasso.duplicate(all, offset: .zero, in: source).edit
            return PageDocument(size: source.size, paper: source.paper,
                                items: copy.itemInsertions.sorted { $0.index < $1.index }.map(\.item),
                                strokes: copy.insertions.sorted { $0.index < $1.index }.map(\.stroke))
        }
    }

    func deletePage(_ id: PageID) { deletePages([id]) }

    /// They can be recovered. Does nothing when no page would be left.
    func deletePages(_ ids: Set<PageID>) {
        let left = document.pages.indices.filter { !ids.contains(document.pages[$0].id) }
        guard !left.isEmpty else { return }
        if ids.contains(page.id) { goToPage(left.last { $0 < document.currentIndex } ?? left[0]) }
        document.remove(ids)
        followPage()
    }

    func recoverPages(_ ids: Set<PageID>) {
        document.recover(ids)
        followPage()
    }

    /// Turns whole pages a quarter clockwise. Turning on brings them back, so there is no undo step.
    /// The steps before it still work, on the turned page.
    func turnPages(_ ids: Set<PageID>) {
        // Work on the page on screen goes on while other pages are turned.
        if ids.contains(page.id) { leavePage() }
        for info in document.pages where ids.contains(info.id) {
            let content = document.content(of: info)
            guard !document.unreadable.contains(info.id) else { continue }
            var steps = document.history[info.id]
            steps?.turnPage(height: content.size.height)
            document.rewrite(PageTurner.turned(content))
            document.history[info.id] = steps
        }
        guard ids.contains(page.id) else { return }
        page = document.content(of: document.pages[document.currentIndex])
        arriveAtPage()
        viewport.showPage(size: page.size)
    }

    func movePage(_ id: PageID, to target: Int) {
        document.move(id, to: target)
        followPage()
    }

    /// Puts pages where `target` is. False when there is nothing to move.
    func movePages(_ ids: Set<PageID>, onto target: PageID) -> Bool {
        guard document.move(ids, onto: target) else { return false }
        followPage()
        return true
    }

    /// Pages came, went or moved, so the page on screen may have another number.
    private func followPage() { document.currentIndex = document.index(of: page.id) ?? 0 }

    private func switchPage(to index: Int) {
        leavePage()
        document.currentIndex = index
        page = document.content(of: document.pages[index])
        arriveAtPage()
    }

    private func leavePage() {
        finishEditing()
        clearSelection()
        pendingLoop = nil
        tidied = []
        undoStack.endGroup()
        document.history[page.id] = undoStack
    }

    private func arriveAtPage() {
        undoStack = document.history[page.id] ?? UndoStack()
        index = FlatStrokeIndex(strokes: page.strokes)
        refreshUndoState()
        let page = page
        everyRenderer { $0.enqueuePage(page, change: .reload) }
        document.prepareNeighbours()
    }

    private func showCurrentPage() {
        arriveAtPage()
        viewport.showPage(size: page.size)
    }

    /// Picture of a page of the open notebook, kept until the page changes.
    func thumbnail(of id: PageID, maxPixels: Int) async -> UIImage? {
        let document = document
        // Taken before reading, so that a change meanwhile leads to a new picture.
        let revision = document.revisions[id] ?? 0
        if let known = document.pictures.image(of: id, revision: revision, pixels: maxPixels) { return known }
        guard let page = await document.contentInBackground(of: id),
              let image = await thumbnail(of: page, maxPixels: maxPixels) else { return nil }
        document.pictures.keep(image, of: id, revision: revision, pixels: maxPixels)
        return image
    }

    func thumbnail(of page: PageDocument, maxPixels: Int) async -> UIImage? {
        guard let shot = try? await thumbnailer.thumbnail(of: page, maxPixelSize: maxPixels),
              let picture = shot.makeImage() else { return nil }
        return UIImage(cgImage: picture)
    }
}

// MARK: - Input

extension EditorModel: InkInputDelegate {
    /// Runs for every pencil event, so observers only hear about real changes.
    private func setDrawing(_ value: Bool) {
        if isDrawing != value { isDrawing = value }
        if value, pageMenu != nil { pageMenu = nil }
    }

    func inkInput(didUpdate stroke: LiveStroke) {
        setDrawing(true)
        if palette != nil { palette = nil }
        needsFrame()
    }

    /// The tape under a mere tap with the tape tool, which turns it over instead of adding a dot.
    private func tapeTapped(by stroke: Stroke) -> StrokeID? {
        guard let start = stroke.points.first?.location,
              stroke.points.allSatisfy({ hypot($0.location.x - start.x, $0.location.y - start.y) <= 4 / camera.transform.zoom })
        else { return nil }
        return PageHitTester(page: page, index: index).stroke(at: start, tolerance: 0, tools: [.tape])
    }

    func inkInput(didFinish stroke: Stroke) {
        setDrawing(false)
        // Beside the page nothing would be seen of it.
        guard stroke.bounds?.intersects(CGRect(origin: .zero, size: page.size)) == true else {
            mailbox.clear(stroke.id)
            needsFrame()
            return
        }
        if isHeldDot(stroke), takeLoop(at: stroke.points[0].location, landed: stroke.points[0].timestamp) {
            mailbox.clear(stroke.id)
            needsFrame()
            return
        }
        if stroke.style.tool == .tape, let tape = tapeTapped(by: stroke) {
            mailbox.clear(stroke.id)
            toggleTape(tape)
            needsFrame()
            return
        }
        var stroke = stroke
        if tools.isShapePen, ruler == nil, let shape = recognizer.recognize(stroke.points) {
            stroke = Stroke(id: stroke.id, style: ShapeRecognizer.style(for: stroke.style),
                            points: recognizer.points(for: shape, like: stroke.points))
            tidied.insert(stroke.id)
        }
        let isWriting = !stroke.style.tool.rendersUnderInk && stroke.style.tool != .tape
        if isWriting, !tools.isShapePen, tools.scribbleToErase {
            let strokes = scribbles.targets(of: stroke, in: page, index: index)
            let items = scribbles.itemTargets(of: stroke, in: page)
            if !strokes.isEmpty || !items.isEmpty {
                mailbox.clear(stroke.id)
                if let editingItem, items.contains(editingItem) { finishEditing() }
                clearSelection()
                perform(lasso.delete(PageSelection(strokes: strokes, items: items, bounds: .zero), in: page))
                needsFrame()
                return
            }
        }
        perform(page.appending(stroke))
        pendingLoop = nil
        if isWriting, tools.circleToLasso,
           let content = loops.encircled(by: stroke, in: page, settings: tools.lasso) {
            pendingLoop = (content, ProcessInfo.processInfo.systemUptime)
        }
    }

    func inkInputDidCancel(_ id: StrokeID) {
        setDrawing(false)
        needsFrame()
    }

    func inkInput(didRevise stroke: Stroke) {
        guard !tidied.contains(stroke.id) else { return }
        undoStack.replaceStroke(stroke)
        guard let i = page.strokes.lastIndex(where: { $0.id == stroke.id }) else { return }
        apply(PageEdit(removals: [.init(index: i, stroke: page.strokes[i])],
                       insertions: [.init(index: i, stroke: stroke)]))
    }

    func inkInput(didErase path: [CGPoint], phase: InputPhase) {
        setDrawing(phase == .began || phase == .moved)
        guard case .eraser(let settings) = tools.active else {
            // Another tool was chosen meanwhile. What comes next is not part of this step.
            if phase == .ended || phase == .cancelled {
                undoStack.endGroup()
                refreshUndoState()
            }
            return
        }
        if phase == .cancelled {
            // It was the start of a gesture with two fingers, not an erasing.
            applySteps(undoStack.cancelGroup())
            refreshUndoState()
            return
        }
        if palette != nil { palette = nil }
        if phase == .began { undoStack.beginGroup() }
        if !path.isEmpty {
            perform(strokeEraser.erase(page, index: index, along: path, settings: settings))
        }
        if phase == .ended {
            undoStack.endGroup()
            refreshUndoState()
            send(.finishedErasing)
        }
    }

    func inkInput(didHover preview: HoverPreview?) { trace.hover = preview }

    func inkInput(didRequest command: InkCommand) {
        switch command {
        case .undo: undo()
        case .redo: redo()
        case .toggleEraser: if !tools.isReadOnly { send(.toggleEraser) }
        case .showPalette(let point):
            Motion.perform(Motion.quick) {
                palette = palette == nil
                    ? point ?? CGPoint(x: viewSize.width / 2, y: viewSize.height / 2) : nil
            }
        case .showPageMenu(let point):
            guard editingItem == nil, palette == nil, !tools.isReadOnly else { return }
            pageMenu = point
        case .togglePerformanceHUD: showsPerformance.toggle()
        case .toggleGhostOverlay: showsGhostOverlay.toggle()
        }
    }

    func inkInput(didTrace path: [CGPoint], phase: InputPhase) {
        setDrawing(phase == .began || phase == .moved)
        if palette != nil { palette = nil }
        switch tools.active {
        case .lasso(let settings): traceLasso(path, phase: phase, settings: settings)
        case .laser:
            trace.laser = path
            trace.laserPhase = phase
        case .pointer: traceDraft(path, phase: phase)
        case .ink, .eraser, .readOnly: break
        }
        guard phase == .ended || phase == .cancelled else { return }
        // Another tool may have been chosen on the way, and then nobody else clears what the first one drew.
        if !trace.lasso.isEmpty { trace.lasso = [] }
        if trace.draft != nil { trace.draft = nil }
        dragStart = nil
        if tools.active != .laser { trace.laserPhase = .ended }
    }

    private func traceLasso(_ path: [CGPoint], phase: InputPhase, settings: LassoSettings) {
        if phase == .began {
            clearSelection()
            trace.lasso = []
        }
        trace.lasso += path
        guard phase == .ended || phase == .cancelled else { return }
        let whole = trace.lasso
        trace.lasso = []
        guard phase == .ended else { return }
        let found = lasso.select(in: page, index: index, path: whole, settings: settings)
        if !found.isEmpty { select(items: found.items, strokes: found.strokes) }
    }

    private func traceDraft(_ path: [CGPoint], phase: InputPhase) {
        if phase == .began {
            finishEditing()
            clearSelection()
            dragStart = path.first
        }
        if let start = dragStart, let end = path.last { trace.draft = draft(from: start, to: end) }
        guard phase == .ended || phase == .cancelled else { return }
        let finished = trace.draft, start = dragStart, end = path.last ?? start
        trace.draft = nil
        dragStart = nil
        // Shorter is a slip of the hand. The draft itself does not tell, because it is never tiny.
        if phase == .ended, let finished, let start, let end, max(abs(end.x - start.x), abs(end.y - start.y)) >= 8 {
            insert(finished, editsText: tools.kind == .text || tools.kind == .stickyNote)
        }
    }

    /// Nil for tools that place nothing by dragging.
    private func draft(from start: CGPoint, to end: CGPoint) -> PageItem? {
        let id = trace.draft?.id ?? ItemID()
        let box = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                         width: abs(end.x - start.x), height: abs(end.y - start.y))
        switch tools.kind {
        case .shapes:
            let shape = shapeItem()
            guard shape.isConnector else { return PageItem(id: id, frame: box, content: .shape(shape)) }
            let reach = 14 / camera.transform.zoom
            let from = ItemEditor.nearestAnchor(to: start, in: page, within: reach)
            var to = ItemEditor.nearestAnchor(to: end, in: page, within: reach)
            // Both ends in one place would make a line nobody can see.
            if let from, let there = to, from.point == there.point { to = nil }
            return ItemEditor.connector(PageItem(id: id, frame: box, content: .shape(shape)),
                                        from: from?.point ?? start, to: to?.point ?? end,
                                        startItem: from?.item, endItem: to?.item)
        case .text:
            let height = TextLayout.height(of: "", style: tools.text, width: max(box.width, 40))
            return PageItem(id: id, frame: CGRect(x: box.minX, y: box.minY, width: max(box.width, 40),
                                                  height: max(box.height, height)),
                            content: .text(TextBox(text: "", style: tools.text)))
        case .stickyNote:
            // Small enough to be a slip of the hand, too small to write on.
            let size = CGSize(width: max(box.width, 60), height: max(box.height, 60))
            return PageItem(id: id, frame: onPage(CGRect(origin: box.origin, size: size)),
                            content: .stickyNote(StickyNote(color: tools.noteColor)))
        case .lasso, .pen, .eraser, .elements, .image, .laser: return nil
        }
    }

    /// Moved so that nothing hangs over the edge of the page.
    private func onPage(_ frame: CGRect) -> CGRect {
        CGRect(x: max(0, min(frame.minX, page.size.width - frame.width)),
               y: max(0, min(frame.minY, page.size.height - frame.height)), width: frame.width, height: frame.height)
    }

    private func shapeItem() -> ShapeItem {
        let settings = tools.shape
        return ShapeItem(kind: settings.kind, color: settings.color, width: settings.width,
                         pattern: settings.pattern, fill: settings.fill)
    }

    func inkInput(didTapAt point: CGPoint) {
        if pageMenu != nil {
            pageMenu = nil
            return
        }
        if palette != nil {
            palette = nil
            return
        }
        if takeLoop(at: point, landed: ProcessInfo.processInfo.systemUptime) { return }
        let tolerance = 10 / camera.transform.zoom
        let tester = PageHitTester(page: page, index: index)
        // Writing on top of the tape does not hold it down.
        if let id = tester.stroke(at: point, tolerance: 0, tools: [.tape]) {
            toggleTape(id)
            return
        }
        let hit = tester.topmost(at: point, tolerance: tolerance)
        if case .stroke(let id)? = hit, page.strokes.contains(where: { $0.id == id && $0.style.tool == .tape }) {
            toggleTape(id)
            return
        }
        if tools.isReadOnly {
            if let link = tester.link(at: point, tolerance: tolerance) { follow(link) }
            return
        }
        let wasEditing = editingItem != nil
        let item = tester.item(at: point, tolerance: tolerance)
        finishEditing()
        // The lasso has to be able to select what it taps.
        if tools.kind != .lasso, let item, tick(item, at: point) { return }
        // The first tap beside a text box only ends typing.
        if wasEditing, item == nil { return }
        switch tools.active {
        case .pointer: tapPointer(item, at: point)
        case .lasso: if let item { select(items: [item]) } else { clearSelection() }
        case .ink, .eraser, .laser, .readOnly: break
        }
    }

    /// Ticks the checkbox at `point`, or clears it. False when there is none.
    private func tick(_ id: ItemID, at point: CGPoint) -> Bool {
        guard let item = item(id), let box = item.textBox,
              let start = TextLayout.checkbox(at: point, of: item, reach: 10 / camera.transform.zoom),
              let edit = TextLists.tick(in: box.text, at: start) else { return false }
        let new = item.withTextBox(box.applying([edit]))
        if case .text = item.content {
            replace(new.fittingText(minimumHeight: item.chosenHeight))
        } else {
            replace(new)
        }
        return true
    }

    private func tapPointer(_ id: ItemID?, at point: CGPoint) {
        if let id, let item = item(id) {
            switch (tools.kind, item.content) {
            case (.text, .text), (.stickyNote, .stickyNote): beginEditing(id, at: point)
            // A second tap on a selected shape types into it.
            case (.shapes, .shape(let shape)) where selection?.items == [id] && !shape.isConnector:
                beginEditing(id, at: point)
            default: select(items: [id])
            }
            return
        }
        if selection != nil {
            clearSelection()
            return
        }
        switch tools.kind {
        case .text:
            let width = max(120, min(260, page.size.width - point.x - 12))
            let height = TextLayout.height(of: "", style: tools.text, width: width)
            insert(PageItem(frame: CGRect(x: max(0, min(point.x, page.size.width - width - 12)),
                                          y: max(0, min(point.y - height / 2, page.size.height - height)),
                                          width: width, height: height),
                            content: .text(TextBox(text: "", style: tools.text))), editsText: true)
        case .stickyNote:
            insert(PageItem(frame: onPage(CGRect(x: point.x - 70, y: point.y - 70, width: 140, height: 140)),
                            content: .stickyNote(StickyNote(color: tools.noteColor))), editsText: true)
        case .shapes:
            insert(PageItem(frame: onPage(CGRect(x: point.x - 50, y: point.y - 35, width: 100, height: 70)),
                            content: .shape(shapeItem())))
        case .lasso, .pen, .eraser, .elements, .image, .laser: break
        }
    }

    /// Resting the pencil inside a fresh loop selects its content. A quick dot stays ink, such as the one on an i.
    private func isHeldDot(_ stroke: Stroke) -> Bool {
        guard let first = stroke.points.first, let last = stroke.points.last,
              last.timestamp - first.timestamp >= 0.3 else { return false }
        let slop = 4 / camera.transform.zoom
        return stroke.points.allSatisfy {
            hypot($0.location.x - first.location.x, $0.location.y - first.location.y) <= slop
        }
    }

    /// Resting or tapping inside a loop that was just drawn, or on its line, turns it into a selection.
    private func takeLoop(at point: CGPoint, landed: TimeInterval) -> Bool {
        guard let (content, time) = pendingLoop else { return false }
        pendingLoop = nil
        guard landed - time <= LoopDetector.tapWindow, content.contains(point, orWithin: 12 / camera.transform.zoom),
              let i = page.strokes.firstIndex(where: { $0.id == content.loop }) else { return false }
        perform(PageEdit(removals: [.init(index: i, stroke: page.strokes[i])]))
        send(.select(.lasso))
        select(items: content.selection.items, strokes: content.selection.strokes)
        return true
    }

    /// The link of what lies at `point`, in page space.
    func link(at point: CGPoint) -> ItemLink? {
        PageHitTester(page: page, index: index).link(at: point, tolerance: 10 / camera.transform.zoom)
    }

    func follow(_ link: ItemLink) {
        switch link {
        case .url(let url): openedURL = url
        case .page(let id):
            if let i = document.index(of: id) { goToPage(i) } else { media.problem = MediaSession.deadLink }
        }
    }
}

// MARK: - Viewport

extension EditorModel: ViewportDelegate {
    func viewport(_ viewport: ViewportController, didChange transform: PageTransform) {
        camera.transform = transform
        camera.zoomReadout = viewport.zoomReadout
        input.transform = transform
        renderer.enqueueTransform(transform)
    }

    private func neighbour(_ turn: PageTurn) -> PageInfo? {
        let i = document.currentIndex + (turn == .next ? 1 : -1)
        return document.pages.indices.contains(i) ? document.pages[i] : nil
    }

    func viewport(_ viewport: ViewportController, neighbourAt turn: PageTurn) -> NeighbourPage? {
        neighbour(turn).map { NeighbourPage(size: $0.size, paper: $0.background.uiColor) }
    }

    func viewport(_ viewport: ViewportController, pictureOf turn: PageTurn, scale: CGFloat) async -> UIImage? {
        guard let info = neighbour(turn), let page = await document.contentInBackground(of: info.id) else { return nil }
        let pixels = Int(max(page.size.width, page.size.height) * scale)
        return await thumbnail(of: page, maxPixels: min(pixels, 3000))
    }

    func viewport(_ viewport: ViewportController, didTurn turn: PageTurn) {
        let i = document.currentIndex + (turn == .next ? 1 : -1)
        if document.pages.indices.contains(i) { switchPage(to: i) }
    }

    func viewportCanvasIsReady(_ viewport: ViewportController) async { await renderer.screenIsComplete() }

    func viewportDidRequestPage(_ viewport: ViewportController) {
        guard !tools.isReadOnly else { return }
        document.insert([PageDocument(size: page.size, paper: page.paper)], at: document.pages.count)
    }
}

extension UIPasteboard {
    /// Pictures, text or a PDF.
    var holdsMedia: Bool { hasImages || hasStrings || contains(pasteboardTypes: ["com.adobe.pdf"]) }
}

extension InkColor {
    var uiColor: UIColor {
        UIColor(red: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }
}
