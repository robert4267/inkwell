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
    @ObservationIgnored private var thumbnails: [PageID: (page: PageDocument, pixels: Int, image: UIImage)] = [:]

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
        if tools.kind != before || tools.isReadOnly {
            finishEditing()
            if tools.kind != .lasso { clearSelection() }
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
        let page = page
        everyRenderer { $0.enqueuePage(page, change: .edited(edit)) }
    }

    func undo() { step { $0.undo() } }
    func redo() { step { $0.redo() } }

    private func step(_ take: (inout UndoStack) -> [PageEdit]) {
        finishEditing()
        clearSelection()
        take(&undoStack).forEach(apply)
        refreshUndoState()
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

    func clearPage() {
        clearSelection()
        finishEditing()
        perform(PageEdit(
            removals: page.strokes.enumerated().map { .init(index: $0, stroke: $1) },
            itemRemovals: page.items.enumerated().map { .init(index: $0, item: $1) }))
    }

    func setPaper(_ paper: Paper) { perform(page.changingPaper(to: paper)) }

    /// Puts a new item on the page and selects it, or starts typing when it is text.
    func insert(_ item: PageItem, editsText: Bool = false) {
        clearSelection()
        perform(page.appending(item))
        if editsText { beginEditing(item.id) } else { select(items: [item.id]) }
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

    /// The editor view shows the item from now on, so the renderer hides it.
    func beginEditing(_ id: ItemID) {
        guard editingItem != id else { return }
        finishEditing()
        clearSelection()
        editingItem = id
        syncHidden()
    }

    /// Called by the text editor before it goes away. An empty text box is removed.
    func finishEditing(with item: PageItem) {
        guard editingItem == item.id else { return }
        if case .text(let box) = item.content, box.text.isEmpty {
            perform(ItemEditor.delete(item.id, in: page))
        } else {
            perform(ItemEditor.replace(item, in: page))
        }
        editingItem = nil
        syncHidden()
    }

    /// Set by the text editor while it is open. Must call `finishEditing(with:)`.
    @ObservationIgnored var commitEditor: (() -> Void)?

    func finishEditing() {
        guard editingItem != nil else { return }
        commitEditor?()
        editingItem = nil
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

    /// Shared by all windows of the app.
    private static var clipboard: PageDocument?
    /// Tells whether something was copied in another app since.
    private static var clipboardCount = 0
    var canPaste: Bool { EditorModel.clipboard != nil }

    func copySelection() {
        guard let selection else { return }
        EditorModel.clipboardCount = UIPasteboard.general.changeCount
        let strokes = Set(selection.strokes), items = Set(selection.items)
        EditorModel.clipboard = PageDocument(size: page.size,
                                             items: page.items.filter { items.contains($0.id) },
                                             strokes: page.strokes.filter { strokes.contains($0.id) })
    }

    func cutSelection() {
        copySelection()
        deleteSelection()
    }

    /// Whatever was copied last, here or in another app. In the middle of the view, or around `point`.
    func pasteNewest(at point: CGPoint? = nil) {
        let board = UIPasteboard.general
        let isNewer = canPaste ? board.changeCount != EditorModel.clipboardCount : true
        if isNewer, board.hasImages || board.hasStrings {
            MediaTransfer.insert(board.itemProviders, into: self, at: point)
        } else {
            paste(at: point)
        }
    }

    /// Pastes in the middle of the view, or around `point` in page space.
    func paste(at point: CGPoint? = nil) {
        guard let source = EditorModel.clipboard else { return }
        let all = lasso.refreshed(PageSelection(strokes: source.strokes.map(\.id), items: source.items.map(\.id),
                                                bounds: .zero), in: source)
        guard !all.isEmpty else { return }
        let target = point ?? visibleCenter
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
        tabsChanged?()
        guard document !== self.document else { return }
        leavePage()
        self.document = document
        page = document.content(of: document.pages[document.currentIndex])
        arriveAtPage()
        viewport.showPage(size: page.size)
    }

    func close(_ closing: EditorDocument) {
        if closing === document { finishEditing() }
        guard workspace.documents.count > 1 else {
            closeLast?()
            return
        }
        workspace.close(closing)
        if workspace.active !== document { open(workspace.active) }
        tabsChanged?()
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
        finishEditing()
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
    func turnPages(_ ids: Set<PageID>) {
        leavePage()
        for info in document.pages where ids.contains(info.id) {
            let content = document.content(of: info)
            if !document.unreadable.contains(info.id) { document.rewrite(PageTurner.turned(content)) }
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

    /// Picture of a page of the open notebook.
    func thumbnail(of id: PageID, maxPixels: Int) async -> UIImage? {
        guard let page = await document.contentInBackground(of: id) else { return nil }
        return await thumbnail(of: page, maxPixels: maxPixels)
    }

    /// Picture of a page, cached until the page changes.
    func thumbnail(of page: PageDocument, maxPixels: Int) async -> UIImage? {
        if let cached = thumbnails[page.id], cached.pixels >= maxPixels, cached.page == page { return cached.image }
        guard let shot = try? await thumbnailer.thumbnail(of: page, maxPixelSize: maxPixels),
              let picture = shot.makeImage() else { return nil }
        let image = UIImage(cgImage: picture)
        if thumbnails.count > 60 { thumbnails.removeAll() }
        // Page-turn pictures are large, so only small ones are kept.
        if maxPixels <= 600 { thumbnails[page.id] = (page, maxPixels, image) }
        return image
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

    func inkInput(didFinish stroke: Stroke) {
        setDrawing(false)
        if isHeldDot(stroke), takeLoop(at: stroke.points[0].location) {
            mailbox.clear(stroke.id)
            needsFrame()
            return
        }
        var stroke = stroke
        if tools.isShapePen, let shape = recognizer.recognize(stroke.points) {
            stroke = Stroke(id: stroke.id, style: ShapeRecognizer.style(for: stroke.style),
                            points: recognizer.points(for: shape, like: stroke.points))
            tidied.insert(stroke.id)
        }
        let isWriting = !stroke.style.tool.rendersUnderInk && stroke.style.tool != .tape
        if isWriting, !tools.isShapePen, tools.scribbleToErase {
            let targets = Set(scribbles.targets(of: stroke, in: page, index: index))
            if !targets.isEmpty {
                mailbox.clear(stroke.id)
                perform(PageEdit(removals: page.strokes.enumerated()
                    .filter { targets.contains($1.id) }.map { .init(index: $0, stroke: $1) }))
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
        guard case .eraser(let settings) = tools.active else { return }
        if palette != nil { palette = nil }
        if phase == .began { undoStack.beginGroup() }
        if !path.isEmpty {
            perform(strokeEraser.erase(page, index: index, along: path, settings: settings))
        }
        if phase == .ended || phase == .cancelled {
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
        case .toggleEraser: send(.toggleEraser)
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
        switch tools.active {
        case .lasso(let settings): traceLasso(path, phase: phase, settings: settings)
        case .laser:
            trace.laser = path
            trace.laserPhase = phase
        case .pointer: traceDraft(path, phase: phase)
        case .ink, .eraser, .readOnly: break
        }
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
        let finished = trace.draft
        trace.draft = nil
        dragStart = nil
        if phase == .ended, let finished, max(finished.frame.width, finished.frame.height) >= 8 {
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
            let to = ItemEditor.nearestAnchor(to: end, in: page, within: reach)
            return ItemEditor.connector(PageItem(id: id, frame: box, content: .shape(shape)),
                                        from: from?.point ?? start, to: to?.point ?? end,
                                        startItem: from?.item, endItem: to?.item)
        case .text:
            let height = TextLayout.height(of: "", style: tools.text, width: max(box.width, 40))
            return PageItem(id: id, frame: CGRect(x: box.minX, y: box.minY, width: max(box.width, 40),
                                                  height: max(box.height, height)),
                            content: .text(TextBox(text: "", style: tools.text)))
        case .stickyNote:
            return PageItem(id: id, frame: box, content: .stickyNote(StickyNote(color: tools.noteColor)))
        case .lasso, .pen, .eraser, .elements, .image, .laser: return nil
        }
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
        if takeLoop(at: point) { return }
        let tolerance = 10 / camera.transform.zoom
        let tester = PageHitTester(page: page, index: index)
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
        // The first tap beside a text box only ends typing.
        if wasEditing, item == nil { return }
        switch tools.active {
        case .pointer: tapPointer(item, at: point)
        case .lasso: if let item { select(items: [item]) } else { clearSelection() }
        case .ink, .eraser, .laser, .readOnly: break
        }
    }

    private func tapPointer(_ id: ItemID?, at point: CGPoint) {
        if let id, let item = item(id) {
            switch (tools.kind, item.content) {
            case (.text, .text), (.stickyNote, .stickyNote): beginEditing(id)
            // A second tap on a selected shape types into it.
            case (.shapes, .shape(let shape)) where selection?.items == [id] && !shape.isConnector:
                beginEditing(id)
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
            insert(PageItem(frame: CGRect(x: point.x, y: point.y - height / 2, width: width, height: height),
                            content: .text(TextBox(text: "", style: tools.text))), editsText: true)
        case .stickyNote:
            insert(PageItem(frame: CGRect(x: point.x - 70, y: point.y - 70, width: 140, height: 140),
                            content: .stickyNote(StickyNote(color: tools.noteColor))), editsText: true)
        case .shapes:
            insert(PageItem(frame: CGRect(x: point.x - 50, y: point.y - 35, width: 100, height: 70),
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

    /// A tap inside a loop that was just drawn turns it into a selection.
    private func takeLoop(at point: CGPoint) -> Bool {
        guard let (content, time) = pendingLoop else { return false }
        pendingLoop = nil
        guard ProcessInfo.processInfo.systemUptime - time <= LoopDetector.tapWindow, content.contains(point),
              let i = page.strokes.firstIndex(where: { $0.id == content.loop }) else { return false }
        perform(PageEdit(removals: [.init(index: i, stroke: page.strokes[i])]))
        send(.select(.lasso))
        select(items: content.selection.items, strokes: content.selection.strokes)
        return true
    }

    private func follow(_ link: ItemLink) {
        switch link {
        case .url(let url): openedURL = url
        case .page(let id): if let i = document.index(of: id) { goToPage(i) }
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
        document.insert([PageDocument(size: page.size, paper: page.paper)], at: document.pages.count)
    }
}

extension InkColor {
    var uiColor: UIColor {
        UIColor(red: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }
}
