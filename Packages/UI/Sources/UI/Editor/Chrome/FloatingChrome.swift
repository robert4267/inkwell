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
                if model.showsPagePanel {
                    PagePanel(model: model, isDocked: layout.isPanelDocked)
                        .frame(width: FloatingLayout.panelWidth, height: geometry.size.height)
                }
                if let point = model.palette {
                    // The canvas starts to the right of a docked panel.
                    let inset = layout.isPanelDocked ? FloatingLayout.panelWidth : 0
                    let center = PaletteLayout.center(for: CGPoint(x: point.x + inset, y: point.y), in: geometry.size)
                    SqueezePalette(model: model)
                        .offset(x: center.x - PaletteLayout.radius, y: center.y - PaletteLayout.radius)
                }
                if model.showsGhostOverlay {
                    GhostOverlay(model: model, canvas: geometry.frame(in: .global))
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
    }

    @ViewBuilder
    private func pills(_ layout: FloatingLayout) -> some View {
        let showsOptions = !model.tools.isReadOnly
        let options = layout.options(contentWidth: optionsWidth, place: settings.pillPlace)
        UndoPill(model: model)
            .offset(x: layout.undo.minX, y: layout.undo.minY)
        if model.showsTimer {
            FloatingTimer(model: model, layout: layout, home: layout.timer(avoiding: showsOptions ? options : nil))
        }
        if showsOptions {
            OptionPill(model: model, layout: layout, frame: options, contentWidth: $optionsWidth)
        }
    }
}

private struct UndoPill: View {
    let model: EditorModel

    var body: some View {
        HStack(spacing: 0) {
            Button { model.undo() } label: { PillIcon(icon: .undo) }
                .disabled(!model.canUndo)
                .accessibilityLabel("Undo")
            Button { model.redo() } label: { PillIcon(icon: .redo) }
                .disabled(!model.canRedo)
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
        ScrollView(.horizontal) {
            ToolOptions(model: model)
                .padding(4)
                .fixedSize(horizontal: true, vertical: false)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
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
            ForEach(Array(zip(kinds, PaletteLayout.offsets(count: kinds.count, radius: PaletteLayout.outerRadius))),
                    id: \.0) { kind, offset in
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
            Button { model.palette = nil } label: { PillIcon(icon: .close) }
                .accessibilityLabel("Close")
        }
        .buttonStyle(ChromeButtonStyle())
        .frame(width: PaletteLayout.radius * 2, height: PaletteLayout.radius * 2)
    }

    private func pick(_ action: ToolAction) {
        model.send(action)
        model.palette = nil
    }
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
