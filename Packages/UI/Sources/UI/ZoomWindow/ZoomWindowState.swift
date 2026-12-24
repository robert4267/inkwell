import Accessibility
import CoreContracts
import InkEngine
import SwiftUI

/// Position of the zoom window, shared by the docked panel and the frame on the page.
/// Kept by the editor, so reopening the window on the same page finds the same place.
@MainActor
@Observable
final class ZoomWindowState {
    /// After the pencil lifts there is this much time to dot an i before the window moves on.
    private static let advanceDelay: Duration = .milliseconds(300)
    private static let autoAdvanceKey = "zoomWindow.autoAdvance"

    private(set) var geometry = ZoomWindowGeometry()
    /// What the window shows at this moment. On its way to `geometry` while the picture glides.
    private(set) var shown = PageTransform.identity
    /// The last move was refused because the page ends here.
    private(set) var isAtEndOfPage = false
    /// Wanted height of the panel without the space for the keyboard.
    var panelHeight: CGFloat = 270
    /// Whether writing in the blue zone moves the window on. Remembered between launches.
    private(set) var autoAdvances: Bool
    /// Height of the canvas covered by the panel.
    @ObservationIgnored var coveredHeight: CGFloat = 0

    @ObservationIgnored private let defaults: UserDefaults
    /// Counts openings. A panel that is still sliding out must not disturb the one that replaced it.
    @ObservationIgnored private var session = 0
    @ObservationIgnored private weak var model: EditorModel?
    @ObservationIgnored private weak var view: ZoomWindowView?
    @ObservationIgnored private var pageID: PageID?
    /// The pencil is at work in the window, which must not move now.
    @ObservationIgnored private var isBusy = false
    /// How far to the right writing has come since it entered the advance zone. Page space.
    @ObservationIgnored private var reached: CGFloat?
    @ObservationIgnored private var advanceTask: Task<Void, Never>?
    @ObservationIgnored private var revealTask: Task<Void, Never>?
    /// Where the frame would be without line snapping, while it is dragged.
    @ObservationIgnored private var frameDrag: (rect: CGRect, resizes: Bool)?
    @ObservationIgnored private var zoneDrag: CGFloat?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        autoAdvances = defaults.object(forKey: Self.autoAdvanceKey) as? Bool ?? true
    }

    /// Returns the session, which `close` wants back.
    func open(in model: EditorModel) -> Int {
        session += 1
        self.model = model
        view = nil
        isBusy = false
        showPage()
        return session
    }

    func isCurrent(_ session: Int) -> Bool { session == self.session }

    func connect(_ view: ZoomWindowView) {
        self.view = view
        isBusy = false
        view.show(geometry.transform, move: .jump)
        shown = geometry.transform
    }

    /// The magnified part as the window shows it at this moment, in page space.
    var shownRect: CGRect {
        CGRect(x: -shown.origin.x / shown.zoom, y: -shown.origin.y / shown.zoom,
               width: geometry.viewSize.width / shown.zoom, height: geometry.viewSize.height / shown.zoom)
    }

    func pictureMoved(to transform: PageTransform, in view: ZoomWindowView) {
        if view === self.view { shown = transform }
    }

    func close(_ session: Int) {
        guard isCurrent(session) else { return }
        forgetWriting()
        revealTask?.cancel()
        view = nil
        isBusy = false
        coveredHeight = 0
    }

    // MARK: Page and size

    /// Call when the page or its paper changed.
    func showPage() {
        guard let model else { return }
        let page = model.page
        let isOther = page.id != pageID
        pageID = page.id
        forgetWriting()
        update(.jump) {
            $0.show(ZoomWindowPage(page, drawing: model.backdrop), restarts: isOther)
        }
        revealSoon()
    }

    func layout(in size: CGSize) {
        update(.jump) { $0.resize(to: size) }
        revealSoon()
    }

    // MARK: Controls

    func moveLeft() { step { $0.moveLeft() } }
    func moveRight() { step { $0.moveRight() } }
    func moveUp() { step { $0.moveUp() } }
    func setZoom(_ zoom: CGFloat) { step { $0.setZoom(zoom) } }

    func newLine() {
        var isStuck = false
        step { isStuck = !$0.newLine() }
        if isStuck { reportEndOfPage() }
    }

    func setAutoAdvance(_ isOn: Bool) {
        autoAdvances = isOn
        defaults.set(isOn, forKey: Self.autoAdvanceKey)
        forgetWriting()
    }

    private func step(_ change: (inout ZoomWindowGeometry) -> Void) {
        guard !isBusy else { return }
        forgetWriting()
        update(.glide, change)
        reveal()
    }

    private func update(_ move: ZoomWindowView.Move, _ change: (inout ZoomWindowGeometry) -> Void) {
        var new = geometry
        change(&new)
        if isAtEndOfPage { isAtEndOfPage = false }
        guard new != geometry else { return }
        // A dragged frame snaps from line to line.
        let snaps = move == .follow && new.line != geometry.line
        geometry = new
        if let view {
            view.show(new.transform, move: snaps ? .glide : move)
        } else {
            shown = new.transform
        }
    }

    private func reportEndOfPage() {
        isAtEndOfPage = true
        AccessibilityNotification.Announcement("End of page").post()
    }

    // MARK: Dragging the frame and the zone

    func beginFrameDrag(resizes: Bool) {
        forgetWriting()
        frameDrag = (geometry.rect, resizes)
    }

    /// `delta` is in page space.
    func dragFrame(by delta: CGVector) {
        guard !isBusy, var drag = frameDrag else { return }
        if drag.resizes {
            drag.rect.size.width += delta.dx
            update(.follow) { $0.setWidth(drag.rect.width) }
        } else {
            drag.rect.origin.x += delta.dx
            drag.rect.origin.y += delta.dy
            update(.follow) { $0.move(to: drag.rect.origin) }
        }
        frameDrag = drag
    }

    func endFrameDrag() { frameDrag = nil }

    /// View x of the zone's edge inside the writing area.
    var zoneEdge: CGFloat { (geometry.zoneStart - geometry.left) * geometry.zoom }

    func beginZoneDrag() { zoneDrag = zoneEdge }

    func dragZone(by dx: CGFloat) {
        guard !isBusy, geometry.isReady, let start = zoneDrag else { return }
        zoneDrag = start + dx
        update(.follow) { $0.setZone(1 - (start + dx) / $0.viewSize.width) }
    }

    func endZoneDrag() { zoneDrag = nil }

    // MARK: Writing

    /// A stroke, erasure or trace started in the window.
    func pencilBegan(writes: Bool) {
        isBusy = true
        advanceTask?.cancel()
        if isAtEndOfPage { isAtEndOfPage = false }
        if !writes { reached = nil }
        view?.finishGlide()
    }

    /// `inkEnd` is the right end of a new stroke in page space. Nil when nothing was written.
    func pencilEnded(inkEnd: CGFloat? = nil) {
        isBusy = false
        guard autoAdvances else { return }
        if let inkEnd, reached != nil || inkEnd >= geometry.zoneStart {
            reached = max(reached ?? inkEnd, inkEnd)
        }
        guard reached != nil else { return }
        advanceTask?.cancel()
        advanceTask = Task { [weak self] in
            try? await Task.sleep(for: Self.advanceDelay)
            guard !Task.isCancelled else { return }
            self?.advance()
        }
    }

    private func advance() {
        guard !isBusy, let inkEnd = reached else { return }
        reached = nil
        var step = ZoomWindowGeometry.Step.moved
        update(.glide) { step = $0.advance(past: inkEnd) }
        if step == .endOfPage { reportEndOfPage() } else { reveal() }
    }

    private func forgetWriting() {
        reached = nil
        advanceTask?.cancel()
    }

    // MARK: Main canvas

    /// Waits until the canvas knows how much of it the panel covers.
    private func revealSoon() {
        revealTask?.cancel()
        revealTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            self?.reveal()
        }
    }

    /// Only called when the window itself moved, so scrolling elsewhere by hand is left alone.
    private func reveal() {
        guard let model, geometry.isReady, view != nil else { return }
        let part = geometry.rect.intersection(CGRect(origin: .zero, size: model.page.size))
        guard !part.isEmpty else { return }
        let visible = CGRect(x: 0, y: 0, width: model.viewSize.width,
                             height: max(0, model.viewSize.height - coveredHeight))
        guard !visible.insetBy(dx: -1, dy: -1).contains(model.viewport.transform.toView(part)) else { return }
        model.viewport.reveal(part)
    }
}
