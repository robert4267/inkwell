import CoreContracts
import InkEngine
import Observation
import UIKit

/// Owns the page and connects input, erasers, undo and the renderer.
@MainActor
@Observable
final class CanvasModel {
    private(set) var tool: ActiveTool
    private(set) var ink: InkStyle
    private(set) var eraser = EraserSettings()
    private(set) var paper = PaperColor.white
    private(set) var canUndo = false
    private(set) var canRedo = false
    private(set) var hover: HoverPreview?
    private(set) var transform = PageTransform.identity
    var showsPerformance = false
    var palette: CGPoint?
    var zoom: CGFloat = 1 { didSet { layout(in: viewSize) } }

    @ObservationIgnored let renderer: InkRenderer
    @ObservationIgnored let input: InputCoordinator
    @ObservationIgnored let counters = PerformanceCounters()
    @ObservationIgnored weak var metalView: InkMetalView?

    @ObservationIgnored private var page = PageDocument(size: CGSize(width: 595, height: 842))
    @ObservationIgnored private var index = FlatStrokeIndex(strokes: [])
    @ObservationIgnored private var undoStack = UndoStack()
    @ObservationIgnored private let strokeEraser: StrokeEraser
    @ObservationIgnored private var viewSize = CGSize.zero
    @ObservationIgnored private let updates: AsyncStream<Update>.Continuation

    private enum Update: Sendable {
        case page(PageDocument, PageChange)
        case transform(PageTransform)
    }

    init() throws {
        let shaper = StrokeShaper()
        let mailbox = LiveInkMailbox()
        let ink = InkStyle(tool: .fountainPen, color: .black, width: 1.6)
        self.ink = ink
        tool = .ink(ink)
        renderer = try InkRenderer(shaper: shaper, mailbox: mailbox, counters: counters)
        input = InputCoordinator(mailbox: mailbox, counters: counters)
        strokeEraser = StrokeEraser(shaper: shaper)

        // One consumer keeps page updates in order.
        let (stream, continuation) = AsyncStream.makeStream(of: Update.self)
        updates = continuation
        let renderer = renderer
        Task {
            for await update in stream {
                switch update {
                case .page(let page, let change): await renderer.setPage(page, change: change)
                case .transform(let transform): await renderer.setTransform(transform)
                }
                renderer.requestFrame()
            }
        }
        input.tool = tool
        input.delegate = self
        updates.yield(.page(page, .reload))
    }

    deinit { updates.finish() }

    // MARK: Tools

    var isErasing: Bool {
        if case .eraser = tool { return true }
        return false
    }

    func select(_ style: InkStyle) {
        ink = style
        setTool(.ink(style))
    }

    func select(_ settings: EraserSettings) {
        eraser = settings
        setTool(.eraser(settings))
    }

    func toggleEraser() { setTool(isErasing ? .ink(ink) : .eraser(eraser)) }

    private func setTool(_ new: ActiveTool) {
        tool = new
        input.tool = new
    }

    func togglePaper() {
        paper = paper == .dark ? .white : .dark
        page = PageDocument(id: page.id, size: page.size, paper: paper, strokes: page.strokes)
        updates.yield(.page(page, .reload))
        // Keep the default pen visible on the new paper.
        let light = InkColor(red: 1, green: 1, blue: 1)
        if paper == .dark, ink.color == .black { recolor(light) }
        if paper != .dark, ink.color == light { recolor(.black) }
    }

    private func recolor(_ color: InkColor) {
        ink = ink.with(color: color)
        if !isErasing { setTool(.ink(ink)) }
    }

    // MARK: Page

    func layout(in size: CGSize) {
        viewSize = size
        guard size.width > 0, size.height > 0 else { return }
        let fit = min(size.width / page.size.width, size.height / page.size.height)
        let scale = fit * zoom
        transform = PageTransform(zoom: scale, origin: CGPoint(
            x: (size.width - page.size.width * scale) / 2,
            y: (size.height - page.size.height * scale) / 2))
        input.transform = transform
        updates.yield(.transform(transform))
    }

    private func apply(_ edit: PageEdit) {
        page = page.applying(edit)
        index.apply(edit)
        updates.yield(.page(page, .edited(edit)))
        metalView?.setNeedsInkFrame()
    }

    private func perform(_ edit: PageEdit) {
        guard !edit.isEmpty else { return }
        apply(edit)
        undoStack.record(edit)
        refreshUndoState()
    }

    func undo() {
        undoStack.undo().forEach(apply)
        refreshUndoState()
    }

    func redo() {
        undoStack.redo().forEach(apply)
        refreshUndoState()
    }

    func clearPage() {
        perform(PageEdit(removals: page.strokes.enumerated().map { .init(index: $0, stroke: $1) }))
    }

    private func refreshUndoState() {
        canUndo = undoStack.canUndo
        canRedo = undoStack.canRedo
    }
}

extension CanvasModel: InkInputDelegate {
    func inkInput(didUpdate stroke: LiveStroke) {
        if palette != nil { palette = nil }
        metalView?.setNeedsInkFrame()
    }

    func inkInput(didFinish stroke: Stroke) { perform(page.appending(stroke)) }

    func inkInputDidCancel(_ id: StrokeID) { metalView?.setNeedsInkFrame() }

    func inkInput(didRevise stroke: Stroke) {
        undoStack.replaceStroke(stroke)
        guard let i = page.strokes.lastIndex(where: { $0.id == stroke.id }) else { return }
        apply(PageEdit(removals: [.init(index: i, stroke: page.strokes[i])],
                       insertions: [.init(index: i, stroke: stroke)]))
    }

    func inkInput(didErase path: [CGPoint], phase: InputPhase) {
        guard case .eraser(let settings) = tool else { return }
        if phase == .began { undoStack.beginGroup() }
        if !path.isEmpty {
            perform(strokeEraser.erase(page, index: index, along: path, settings: settings))
        }
        if phase == .ended || phase == .cancelled {
            undoStack.endGroup()
            refreshUndoState()
            if settings.autoDeselect { setTool(.ink(ink)) }
        }
    }

    func inkInput(didHover preview: HoverPreview?) { hover = preview }

    func inkInput(didRequest command: InkCommand) {
        switch command {
        case .undo: undo()
        case .redo: redo()
        case .toggleEraser: toggleEraser()
        case .showPalette(let point):
            palette = palette == nil
                ? point ?? CGPoint(x: viewSize.width / 2, y: viewSize.height / 2) : nil
        case .togglePerformanceHUD: showsPerformance.toggle()
        }
    }
}

extension InkStyle {
    /// Copies with a few settings changed.
    func with(tool: InkTool? = nil, color: InkColor? = nil, width: Float? = nil) -> InkStyle {
        InkStyle(tool: tool ?? self.tool, color: color ?? self.color, width: width ?? self.width,
                 pattern: pattern, tipSharpness: tipSharpness,
                 pressureSensitivity: pressureSensitivity, tipFlatness: tipFlatness,
                 stabilization: stabilization, reactsToRoll: reactsToRoll,
                 adjustsWidthBySpeed: adjustsWidthBySpeed)
    }
}
