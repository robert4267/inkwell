import SwiftUI
import UniformTypeIdentifiers

/// Everything of the chrome that floats over the page: option and undo pills, page panel, squeeze palette.
/// Nothing here may fill the canvas, because touches between the pills belong to the page.
struct FloatingChrome: View {
    let model: EditorModel
    private let settings = ChromeSettings.shared
    @State private var optionsWidth: CGFloat = 300

    var body: some View {
        GeometryReader { geometry in
            let layout = FloatingLayout(size: geometry.size, showsPanel: model.showsPagePanel,
                                        undoOnRight: settings.undoOnRight)
            ZStack(alignment: .topLeading) {
                pills(layout)
                ZStack {
                    if model.showsPagePanel {
                        PagePanel(model: model, isDocked: layout.isPanelDocked)
                            .frame(width: FloatingLayout.panelWidth, height: geometry.size.height)
                            .slides(from: .leading)
                    }
                }
                .allowsHitTesting(model.showsPagePanel)
                // The canvas starts to the right of a docked panel.
                PaletteLayer(model: model, size: geometry.size,
                             inset: layout.isPanelDocked ? FloatingLayout.panelWidth : 0)
                if model.showsGhostOverlay {
                    GhostOverlay(model: model, canvas: geometry.frame(in: .global))
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            // Moves the pills along with the panel.
            .motion(Motion.panel, value: model.showsPagePanel)
        }
    }

    /// The stacks around optional parts stay, so that a part on its way out takes no more touches.
    @ViewBuilder
    private func pills(_ layout: FloatingLayout) -> some View {
        let showsOptions = !model.tools.isReadOnly
        let options = layout.options(contentWidth: optionsWidth, place: settings.pillPlace)
        UndoPill(model: model)
            .offset(x: layout.undo.minX, y: layout.undo.minY)
        ZStack(alignment: .topLeading) {
            if model.showsTimer {
                FloatingTimer(model: model, layout: layout, home: layout.timer(avoiding: showsOptions ? options : nil))
                    .slides(from: settings.undoOnRight ? .trailing : .leading)
            }
        }
        .allowsHitTesting(model.showsTimer)
        .motion(Motion.panel, value: model.showsTimer)
        .motion(Motion.standard, value: showsOptions)
        ZStack(alignment: .topLeading) {
            if showsOptions {
                OptionPill(model: model, layout: layout, frame: options, contentWidth: $optionsWidth)
                    .slides(from: .top)
            }
        }
        .allowsHitTesting(showsOptions)
        .motion(Motion.standard, value: showsOptions)
    }
}

private struct UndoPill: View {
    let model: EditorModel

    var body: some View {
        HStack(spacing: 0) {
            Button { model.undo() } label: { PillIcon(icon: .undo) }
                .disabled(model.tools.isReadOnly || (!model.canUndo && model.editingItem == nil))
                .accessibilityLabel("Undo")
            Button { model.redo() } label: { PillIcon(icon: .redo) }
                .disabled(model.tools.isReadOnly || (!model.canRedo && model.media.typing?.canRedo != true))
                .accessibilityLabel("Redo")
        }
        .buttonStyle(ChromeButtonStyle())
        .padding(4)
        .modifier(PillBackground())
    }
}

/// Options of the active tool. Can be dragged anywhere as long as all of it fits in the window;
/// otherwise the same movement scrolls it.
private struct OptionPill: View {
    let model: EditorModel
    let layout: FloatingLayout
    let frame: CGRect
    @Binding var contentWidth: CGFloat
    @State private var isMeasured = false
    @GestureState private var travel = CGSize.zero

    private var isMovable: Bool { contentWidth <= layout.area.width }

    /// Contents from the other tools may hold sliders, which must win over moving the pill.
    private var mayHoldSliders: Bool {
        switch model.tools.kind {
        case .pen, .eraser, .lasso: false
        case .text, .elements, .shapes, .image, .stickyNote, .laser: true
        }
    }

    var body: some View {
        let shown = moved(by: travel)
        let kind = model.tools.kind
        ScrollView(.horizontal) {
            ZStack(alignment: .leading) {
                ToolOptions(model: model, kind: kind)
                    .padding(4)
                    .fixedSize(horizontal: true, vertical: false)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measured($0, of: kind) }
                    .id(kind)
                    .transition(.crossfade)
            }
            .motion(Motion.standard, value: kind)
        }
        .scrollIndicators(.hidden)
        .scrollDisabled(isMovable)
        .frame(width: shown.width, height: FloatingLayout.pillHeight)
        .clipShape(.rect(cornerRadius: 16))
        .modifier(PillBackground())
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .highPriorityGesture(move, including: isMovable && !mayHoldSliders ? .all : .subviews)
        .gesture(move, including: isMovable && mayHoldSliders ? .all : .subviews)
        .offset(x: shown.minX, y: shown.minY)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(model.tools.kind.chromeTitle) options")
    }

    /// The pill grows or shrinks to the new width, except when it first appears.
    private func measured(_ width: CGFloat, of kind: ToolKind) {
        // The options of the previous tool are still there while they fade out.
        guard kind == model.tools.kind else { return }
        let isFirst = !isMeasured
        isMeasured = true
        guard width != contentWidth else { return }
        if isFirst {
            contentWidth = width
        } else {
            Motion.perform(Motion.standard) { contentWidth = width }
        }
    }

    private var move: some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .global)
            .updating($travel) { value, travel, _ in travel = value.translation }
            .onEnded { ChromeSettings.shared.pillPlace = layout.place(of: moved(by: $0.translation)) }
    }

    private func moved(by travel: CGSize) -> CGRect {
        travel == .zero ? frame : layout.kept(frame.offsetBy(dx: travel.width, dy: travel.height))
    }
}

/// Starts below the undo buttons and can be dragged out of the way.
private struct FloatingTimer: View {
    let model: EditorModel
    let layout: FloatingLayout
    let home: CGRect
    @State private var place: CGPoint?
    @GestureState private var travel = CGSize.zero

    var body: some View {
        let shown = moved(by: travel)
        TimerPanel(model: model) { model.showsTimer = false }
            .gesture(
                DragGesture(minimumDistance: 14, coordinateSpace: .global)
                    .updating($travel) { value, travel, _ in travel = value.translation }
                    .onEnded { place = moved(by: $0.translation).origin })
            .offset(x: shown.minX, y: shown.minY)
    }

    private func moved(by travel: CGSize) -> CGRect {
        let start = CGRect(origin: place ?? home.origin, size: home.size)
        return layout.kept(start.offsetBy(dx: travel.width, dy: travel.height))
    }
}

/// Grows the palette out of the pencil's tip.
private struct PaletteLayer: View {
    let model: EditorModel
    let size: CGSize
    /// Where the canvas starts.
    let inset: CGFloat
    /// The tip when the palette was last open, for the way out.
    @State private var lastTip = CGPoint.zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isOpen = model.palette != nil
        let tip = model.palette.map { inWindow($0) } ?? lastTip
        let center = PaletteLayout.center(for: tip, in: size)
        let side = PaletteLayout.radius * 2
        let opening = reduceMotion ? Motion.reduced : Motion.quick
        ZStack {
            if isOpen {
                SqueezePalette(model: model)
                    .transition(growth(from: UnitPoint(x: (tip.x - center.x) / side + 0.5,
                                                       y: (tip.y - center.y) / side + 0.5)))
            }
        }
        .frame(width: side, height: side)
        .allowsHitTesting(isOpen)
        // Only opening. A choice animates its own closing, and writing beside the palette removes it at once.
        .transaction(value: isOpen) { transaction in
            if isOpen { transaction.animation = opening }
        }
        .offset(x: center.x - PaletteLayout.radius, y: center.y - PaletteLayout.radius)
        .onChange(of: model.palette) { _, point in
            if let point { lastTip = inWindow(point) }
        }
    }

    private func inWindow(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x + inset, y: point.y) }

    private func growth(from anchor: UnitPoint) -> AnyTransition {
        reduceMotion ? .opacity : .scale(scale: 0.5, anchor: anchor).combined(with: .opacity)
    }
}

/// Opens where the pencil was squeezed.
private struct SqueezePalette: View {
    let model: EditorModel

    var body: some View {
        let kinds = ChromeSettings.shared.toolbar.visible
        let colors = model.tools.preset.colors
        ZStack {
            Circle()
                .fill(.regularMaterial)
                .shadow(color: .black.opacity(0.25), radius: 12, y: 3)
                .contentShape(.circle)
                // Keeps the pencil from writing between the buttons.
                .onTapGesture {}
                .accessibilityHidden(true)
            ForEach(Array(zip(kinds, PaletteLayout.toolOffsets(count: kinds.count))), id: \.0) { kind, offset in
                Button { pick(.select(kind)) } label: {
                    PillIcon(icon: kind.chromeIcon, isOn: model.tools.kind == kind)
                }
                .accessibilityLabel(kind.chromeTitle)
                .offset(offset)
            }
            ForEach(Array(zip(colors, PaletteLayout.offsets(count: colors.count, radius: PaletteLayout.innerRadius))),
                    id: \.0) { color, offset in
                Button {
                    model.send(.setPenColor(color))
                    pick(.select(.pen))
                } label: {
                    ColorSwatch(color: model.shownPenColor(color), isOn: model.tools.penStyle.color == color)
                }
                .accessibilityLabel(color.chromeName)
                .offset(offset)
            }
            widths
            Button(action: close) { PillIcon(icon: .close) }
                .accessibilityLabel("Close")
        }
        .buttonStyle(ChromeButtonStyle())
        .frame(width: PaletteLayout.radius * 2, height: PaletteLayout.radius * 2)
    }

    /// The quick thicknesses of the pen in hand.
    private var widths: some View {
        let preset = model.tools.preset
        let selected = preset.widths.firstIndex(of: preset.style.width)
        return ForEach(Array(zip(preset.widths, PaletteLayout.widthOffsets(count: preset.widths.count)).enumerated()),
                       id: \.offset) { slot, entry in
            let (width, offset) = entry
            Button {
                model.send(.setPenWidth(width))
                pick(.select(.pen))
            } label: {
                WidthSample(width: width, tool: model.tools.pen, isOn: slot == selected)
                    .background(ChromeColor.selected.opacity(slot == selected ? 1 : 0), in: .rect(cornerRadius: 10))
            }
            .accessibilityLabel("Thickness \(slot + 1), \(PenWidth.label(PenWidth.millimetres(width)))")
            .accessibilityAddTraits(slot == selected ? .isSelected : [])
            .offset(offset)
        }
    }

    private func pick(_ action: ToolAction) {
        model.send(action)
        close()
    }

    private func close() { Motion.perform(Motion.quick) { model.palette = nil } }
}

/// A reference picture over the whole app, for comparing layouts. Only its button takes touches.
private struct GhostOverlay: View {
    let model: EditorModel
    /// The canvas in window coordinates.
    let canvas: CGRect
    @State private var picture: UIImage?
    @State private var isChoosing = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let picture {
                // Starts at the top of the window, above the bars.
                Image(uiImage: picture)
                    .resizable()
                    .scaledToFit()
                    .frame(width: canvas.maxX + canvas.minX, height: canvas.maxY, alignment: .top)
                    .opacity(0.3)
                    .offset(x: -canvas.minX, y: -canvas.minY)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            controls
                .offset(x: canvas.width - 100 - FloatingLayout.margin,
                        y: canvas.height - FloatingLayout.pillHeight - 28)
        }
        .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            Task { if let new = await Self.load(url) { picture = new } }
        }
    }

    private var controls: some View {
        HStack(spacing: 0) {
            Button { isChoosing = true } label: { PillIcon(icon: .reference) }
                .accessibilityLabel(picture == nil ? "Choose reference picture" : "Change reference picture")
            Button { model.showsGhostOverlay = false } label: { PillIcon(icon: .close) }
                .accessibilityLabel("Remove reference picture")
        }
        .buttonStyle(ChromeButtonStyle())
        .padding(4)
        .modifier(PillBackground())
    }

    private nonisolated static func load(_ url: URL) async -> UIImage? {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        return (try? Data(contentsOf: url)).flatMap { UIImage(data: $0) }
    }
}
