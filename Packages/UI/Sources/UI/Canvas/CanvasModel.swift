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
    /// The last colour and thickness of each tool that is not in hand.
    @ObservationIgnored private var saved: [InkTool: InkStyle] = [
        .highlighter: InkStyle(tool: .highlighter, color: Palette.yellow, width: 14),
    ]
    @ObservationIgnored private var viewSize = CGSize.zero

    init() throws {
        let shaper = StrokeShaper()
        let mailbox = LiveInkMailbox()
        let ink = InkStyle(tool: .fountainPen, color: .black, width: 1.6)
        self.ink = ink
        tool = .ink(ink)
        renderer = try InkRenderer(shaper: shaper, mailbox: mailbox, counters: counters)
        input = InputCoordinator(mailbox: mailbox, counters: counters)
        strokeEraser = StrokeEraser(shaper: shaper)

        input.tool = tool
        input.delegate = self
        renderer.enqueuePage(page, change: .reload)
    }

    // MARK: Tools

    var isErasing: Bool {
        if case .eraser = tool { return true }
        return false
    }

    func select(_ style: InkStyle) {
        ink = style
        setTool(.ink(style))
    }

    func select(_ item: Palette.Tool) {
        saved[ink.tool] = ink
        select(saved[item.tool] ?? InkStyle(tool: item.tool, color: paper.defaultInk, width: item.width))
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
        let old = paper.defaultInk
        paper = paper == .dark ? .white : .dark
        page = PageDocument(id: page.id, size: page.size, paper: paper, strokes: page.strokes)
        renderer.enqueuePage(page, change: .reload)
        // Keep default-coloured pens visible on the new paper.
        let new = paper.defaultInk
        saved = saved.mapValues { $0.color == old ? $0.with(color: new) : $0 }
        guard ink.color == old else { return }
        ink = ink.with(color: new)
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
        renderer.enqueueTransform(transform)
    }

    private func apply(_ edit: PageEdit) {
        page = page.applying(edit)
        index.apply(edit)
        renderer.enqueuePage(page, change: .edited(edit))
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
        if palette != nil { palette = nil }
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
    func with(color: InkColor? = nil, width: Float? = nil) -> InkStyle {
        InkStyle(tool: tool, color: color ?? self.color, width: width ?? self.width,
                 pattern: pattern, tipSharpness: tipSharpness,
                 pressureSensitivity: pressureSensitivity, tipFlatness: tipFlatness,
                 stabilization: stabilization, reactsToRoll: reactsToRoll,
                 adjustsWidthBySpeed: adjustsWidthBySpeed)
    }
}

extension PaperColor {
    var defaultInk: InkColor { self == .dark ? Palette.white : .black }
}
