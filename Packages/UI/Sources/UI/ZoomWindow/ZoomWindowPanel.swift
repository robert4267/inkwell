import CoreContracts
import SwiftUI

/// Docked magnifier for writing small.
struct ZoomWindowPanel: View {
    let model: EditorModel
    /// Height of the canvas it covers.
    let available: CGFloat
    /// How much of its bottom the keyboard or the home indicator covers.
    let clearance: CGFloat
    @State private var canvas: ZoomWindowView?
    @State private var hasFailed = false
    @State private var session: Int?
    /// Height on screen without the clearance.
    @State private var shownHeight: CGFloat = 0

    /// What decides where the lines are. A new page starts at the top again.
    private struct PageKey: Equatable {
        let id: PageID
        let size: CGSize
        let paper: Paper
    }

    private var state: ZoomWindowState { model.zoomWindow }

    var body: some View {
        ZoomWindowDock(height: state.panelHeight, clearance: clearance, available: available) {
            VStack(spacing: 0) {
                ZoomWindowHeader(model: model, shownHeight: shownHeight)
                Divider()
                ZStack { writingArea }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .motion(Motion.quick, value: canvas == nil)
            }
            .onGeometryChange(for: CGFloat.self) { @Sendable in $0.size.height } action: { shownHeight = $0 }
            .padding(.bottom, clearance)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
            .onGeometryChange(for: CGFloat.self) { @Sendable in $0.size.height } action: { state.coveredHeight = $0 }
        }
        .onChange(of: PageKey(id: model.page.id, size: model.page.size, paper: model.page.paper)) {
            state.showPage()
        }
        .task { await open() }
        .onDisappear(perform: close)
    }

    @ViewBuilder private var writingArea: some View {
        if let canvas {
            ZoomWindowCanvas(view: canvas, tool: model.tools.active, options: model.inputOptions)
                .overlay { ZoomWindowMarks(model: model) }
                .clipped()
                .transition(.opacity)
        } else if hasFailed {
            ContentUnavailableView("Zoom window unavailable", systemImage: "exclamationmark.triangle",
                                   description: Text("There is not enough graphics memory right now."))
        } else {
            Color(uiColor: .secondarySystemBackground)
        }
    }

    private func open() async {
        guard canvas == nil else { return }
        let session = state.open(in: model)
        self.session = session
        // The main canvas lets go of its memory before the second one takes any.
        await model.renderer.setMemoryLimit(ZoomWindowView.mainMemoryLimit)
        guard !Task.isCancelled, state.isCurrent(session) else { return }
        do {
            canvas = try ZoomWindowView(model: model)
        } catch {
            hasFailed = true
            model.renderer.enqueueMemoryLimit(ZoomWindowView.fullMemoryLimit)
        }
    }

    private func close() {
        canvas?.close()
        canvas = nil
        if let session { state.close(session) }
        let model = model
        Task {
            // Gives the second renderer time to finish its last frame and go away.
            try? await Task.sleep(for: .milliseconds(300))
            if !model.showsZoomWindow { model.renderer.enqueueMemoryLimit(ZoomWindowView.fullMemoryLimit) }
        }
    }
}

/// As wide as the canvas, and never so high that the page disappears behind it.
struct ZoomWindowDock: Layout {
    static let minimumHeight: CGFloat = 160
    static let largestShare: CGFloat = 0.6

    let height: CGFloat
    let clearance: CGFloat
    /// Not taken from the proposal: SwiftUI proposes the resulting size again, which would shrink it twice.
    let available: CGFloat

    static func height(wanted: CGFloat, clearance: CGFloat, available: CGFloat) -> CGFloat {
        let free = max(0, available - clearance)
        let highest = max(free * largestShare, min(minimumHeight, free))
        return min(max(wanted, minimumHeight), highest) + clearance
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let space = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: height + clearance))
        return CGSize(width: space.width,
                      height: Self.height(wanted: height, clearance: clearance, available: available))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews { subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
    }
}

private struct ZoomLevelButton: View {
    let window: ZoomWindowState
    let level: CGFloat

    /// SwiftUI may make this view off the main thread.
    nonisolated init(window: ZoomWindowState, level: CGFloat) {
        self.window = window
        self.level = level
    }

    var body: some View { Button(ZoomWindowHeader.percent(level)) { window.setZoom(level) } }
}

/// Controls of the window. Dragging the bar changes the window's height.
private struct ZoomWindowHeader: View {
    let model: EditorModel
    let shownHeight: CGFloat
    @State private var dragStart: CGFloat?

    private var state: ZoomWindowState { model.zoomWindow }

    var body: some View {
        HStack(spacing: 0) {
            button("Move left", "chevron.left", enabled: state.geometry.canMoveLeft) { state.moveLeft() }
            button("Move right", "chevron.right", enabled: state.geometry.canMoveRight) { state.moveRight() }
            button("Line up", "arrow.up", enabled: state.geometry.canMoveUp) { state.moveUp() }
            button("New line", "return", enabled: true) { state.newLine() }
            Spacer(minLength: 0)
            zoomMenu
            button("Close zoom window", "xmark", enabled: true) { model.showsZoomWindow = false }
        }
        .padding(.horizontal, 4)
        .padding(.top, 8)
        .overlay(alignment: .top) { grabber }
        .contentShape(Rectangle())
        .gesture(resize)
    }

    private func button(_ title: LocalizedStringKey, _ symbol: String, enabled: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.5))
        .disabled(!enabled)
        .accessibilityLabel(Text(title))
    }

    private var zoomMenu: some View {
        Menu {
            // Below this the window would show more than the width of the page.
            let least = state.geometry.viewSize.width / max(state.geometry.page.size.width, 1)
            let window = state
            ForEach(ZoomWindowGeometry.zoomLevels.filter { $0 >= least }, id: \.self) { @Sendable level in
                ZoomLevelButton(window: window, level: level)
            }
            Divider()
            Toggle("Move on automatically", isOn: Binding(get: { state.autoAdvances },
                                                           set: { state.setAutoAdvance($0) }))
        } label: {
            Text(Self.percent(state.geometry.zoom))
                .font(.system(size: 15, weight: .medium).monospacedDigit())
                .foregroundStyle(Color.primary)
                .frame(width: 60, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Zoom level and options"))
        .accessibilityValue(Text(Self.percent(state.geometry.zoom)))
    }

    fileprivate static func percent(_ zoom: CGFloat) -> String { "\(Int((zoom * 100).rounded()))%" }

    private var grabber: some View {
        Capsule()
            .fill(Color.secondary.opacity(0.5))
            .frame(width: 36, height: 5)
            .padding(.top, 5)
            .accessibilityElement()
            .accessibilityLabel(Text("Height of the zoom window"))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: state.panelHeight = shownHeight + 40
                case .decrement: state.panelHeight = max(shownHeight - 40, ZoomWindowDock.minimumHeight)
                @unknown default: break
                }
            }
    }

    private var resize: some Gesture {
        // Global, because the bar moves along with the finger.
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { drag in
                let start = dragStart ?? shownHeight
                dragStart = start
                state.panelHeight = start - drag.translation.height
            }
            .onEnded { _ in
                dragStart = nil
                state.panelHeight = shownHeight
            }
    }
}

/// Drawn over the writing area. Takes no touches itself.
private struct ZoomWindowMarks: View {
    let model: EditorModel
    @AppStorage(RulerUnit.storageKey) private var unit = RulerUnit.centimetre

    private var state: ZoomWindowState { model.zoomWindow }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if state.autoAdvances { zone }
            if let ruler = model.ruler {
                RulerDrawing(ruler: ruler, transform: state.shown, unit: unit)
            }
            FingerDragArea(surface: ZoomWindowView.self,
                           contains: { isOnHandle($0) }, onDrag: dragZone)
        }
        .overlay(alignment: .top) {
            ZStack { endOfPage }.motion(Motion.quick, value: state.isAtEndOfPage)
        }
        .allowsHitTesting(false)
    }

    /// A finger that writes needs the whole height, so then only the handle itself can be dragged.
    private func isOnHandle(_ point: CGPoint) -> Bool {
        state.autoAdvances && abs(point.x - state.zoneEdge) <= 22
            && (!model.tools.fingerDraws || abs(point.y - state.geometry.viewSize.height / 2) <= 30)
    }

    private var zone: some View {
        let edge = state.zoneEdge
        return Rectangle()
            .fill(Color.blue.opacity(0.14))
            .overlay(alignment: .leading) { Rectangle().fill(Color.blue.opacity(0.45)).frame(width: 1.5) }
            .overlay(alignment: .leading) {
                Capsule().fill(Color.blue).frame(width: 6, height: 36).offset(x: -3)
            }
            .frame(width: max(0, state.geometry.viewSize.width - edge))
            .offset(x: edge)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var endOfPage: some View {
        if state.isAtEndOfPage {
            Text("End of page")
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .padding(.top, 10)
                .transition(.opacity)
        }
    }

    private func dragZone(_ drag: FingerDrag) {
        switch drag {
        case .began: state.beginZoneDrag()
        case .moved(let delta, _, _): state.dragZone(by: delta.dx)
        case .ended: state.endZoneDrag()
        }
    }
}
