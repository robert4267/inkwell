import CoreContracts
import InkEngine
import SwiftUI

/// Shows a prepared `ZoomWindowView` and keeps its input in step with the tools.
struct ZoomWindowCanvas: UIViewRepresentable {
    let view: ZoomWindowView
    let tool: ActiveTool
    let options: InputOptions

    func makeUIView(context: Context) -> ZoomWindowView { view }

    func updateUIView(_ view: ZoomWindowView, context: Context) {
        view.input.tool = tool
        view.input.options = options
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ZoomWindowView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 120))
    }
}

/// The writing area of the zoom window: a second view of the page with its own renderer and input.
/// Input is passed on to the editor. This view only listens for where writing ends.
final class ZoomWindowView: UIView {
    /// Together at most 64 MB.
    static let memoryLimit = 20 << 20
    static let mainMemoryLimit = 44 << 20
    static let fullMemoryLimit = 64 << 20

    /// How the picture gets to a new place.
    enum Move {
        case jump
        /// Goes along with a finger. A glide that is under way goes on.
        case follow
        case glide
    }

    /// Quicker than the main canvas, because writing goes on right away.
    private static let glideFrequency: CGFloat = 26

    let input: InputCoordinator
    private let model: EditorModel
    private let renderer: InkRenderer
    private let ink: InkMetalView
    private var writing: StrokeID?

    private var target = PageTransform.identity
    private var shown = PageTransform.identity
    private var glide: CameraGlide?
    private var link: CADisplayLink?
    /// When the current frame will be shown. Nil until the link has ticked.
    private var frameTime: TimeInterval?

    /// Lower the main renderer's memory limit first.
    init(model: EditorModel) throws {
        self.model = model
        // Its own counters, so the performance display keeps showing the main canvas.
        renderer = try InkRenderer(shaper: model.shaper, mailbox: model.mailbox,
                                   counters: PerformanceCounters(), backdrop: model.backdrop,
                                   memoryLimit: ZoomWindowView.memoryLimit)
        ink = InkMetalView(renderer: renderer)
        input = InputCoordinator(mailbox: model.mailbox, counters: model.counters)
        super.init(frame: .zero)
        clipsToBounds = true
        isMultipleTouchEnabled = true
        ink.isMultipleTouchEnabled = true
        addSubview(ink)
        input.attach(to: ink)
        input.recognizer = model.recognizer
        input.delegate = self
        input.companion = model.input
        model.input.companion = input
        model.add(renderer: renderer, view: ink)
        model.zoomWindow.connect(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    func close() {
        finishGlide()
        input.delegate = nil
        input.companion = nil
        // Another window may have taken its place already.
        if model.input.companion === input { model.input.companion = nil }
        if let writing {
            model.mailbox.clear(writing)
            model.inkInputDidCancel(writing)
        }
        model.remove(renderer: renderer)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard ink.frame != bounds else { return }
        ink.frame = bounds
        model.zoomWindow.layout(in: bounds.size)
    }

    // MARK: Moving

    /// Input uses the new place at once. Only the picture glides there.
    func show(_ transform: PageTransform, move: Move) {
        target = transform
        input.transform = transform
        switch move {
        case .jump: finishGlide()
        case .follow: if glide == nil { draw(target) }
        case .glide: startGlide()
        }
    }

    private func startGlide() {
        guard window != nil, !UIAccessibility.isReduceMotionEnabled else {
            finishGlide()
            return
        }
        glide = CameraGlide(from: shown, to: target, at: frameTime ?? CACurrentMediaTime(), after: glide,
                            frequency: Self.glideFrequency)
        guard link == nil else { return }
        let new = CADisplayLink(target: self, selector: #selector(step(_:)))
        new.add(to: .main, forMode: .common)
        link = new
    }

    func finishGlide() {
        link?.invalidate()
        link = nil
        frameTime = nil
        glide = nil
        draw(target)
    }

    @objc private func step(_ link: CADisplayLink) {
        let time = link.targetTimestamp
        frameTime = time
        guard let glide, !glide.isAtRest(at: time) else {
            finishGlide()
            return
        }
        draw(glide.applied(to: target, at: time))
    }

    private func draw(_ transform: PageTransform) {
        guard transform != shown else { return }
        shown = transform
        renderer.enqueueTransform(transform)
        model.zoomWindow.pictureMoved(to: transform, in: self)
    }
}

extension ZoomWindowView: InkInputDelegate {
    func inkInput(didUpdate stroke: LiveStroke) {
        if writing == nil {
            writing = stroke.id
            model.zoomWindow.pencilBegan(writes: true)
        }
        model.inkInput(didUpdate: stroke)
    }

    func inkInput(didFinish stroke: Stroke) {
        writing = nil
        model.inkInput(didFinish: stroke)
        // A scribble that erased something is not on the page and moves nothing.
        let isKept = model.page.strokes.last?.id == stroke.id
        model.zoomWindow.pencilEnded(inkEnd: isKept ? stroke.points.map { CGFloat($0.x) }.max() : nil)
    }

    func inkInputDidCancel(_ id: StrokeID) {
        writing = nil
        model.inkInputDidCancel(id)
        model.zoomWindow.pencilEnded()
    }

    func inkInput(didRevise stroke: Stroke) { model.inkInput(didRevise: stroke) }

    func inkInput(didErase path: [CGPoint], phase: InputPhase) {
        model.inkInput(didErase: path, phase: phase)
        follow(phase)
    }

    func inkInput(didTrace path: [CGPoint], phase: InputPhase) {
        model.inkInput(didTrace: path, phase: phase)
        follow(phase)
    }

    private func follow(_ phase: InputPhase) {
        switch phase {
        case .began: model.zoomWindow.pencilBegan(writes: false)
        case .moved: break
        case .ended, .cancelled: model.zoomWindow.pencilEnded()
        }
    }

    func inkInput(didHover preview: HoverPreview?) { model.inkInput(didHover: preview) }
    func inkInput(didTapAt point: CGPoint) { model.inkInput(didTapAt: point) }

    func inkInput(didRequest command: InkCommand) {
        // The palette opens in the coordinates of the main canvas.
        if case .showPalette(let point?) = command, let window, let canvas = Self.canvas(in: window) {
            model.inkInput(didRequest: .showPalette(at: convert(point, to: canvas)))
        } else {
            model.inkInput(didRequest: command)
        }
    }

    private static func canvas(in view: UIView) -> CanvasHostView? {
        if let canvas = view as? CanvasHostView { return canvas }
        for child in view.subviews {
            if let found = canvas(in: child) { return found }
        }
        return nil
    }
}
