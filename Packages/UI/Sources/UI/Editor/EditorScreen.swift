import CoreContracts
import SwiftUI

/// The editor: chrome on top, the page below, and the overlays that follow the page.
struct EditorScreen: View {
    @Bindable var model: EditorModel
    let version: String
    @State private var zoomWindowHeight: CGFloat = 0
    @State private var size = CGSize.zero
    /// Room the canvas leaves for the docked page panel. Changes in one step, because it resizes the Metal view.
    @State private var canvasInset: CGFloat = 0
    /// Whether the page has moved aside for the panel. This is the animated part, see `dock`.
    @State private var isPageAside = false
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            EditorBars(model: model, version: version)
            canvas
                // The first two cancel out for the middle of the canvas, so the page stays put when the inset changes.
                .offset(x: -canvasInset / 2)
                .padding(.leading, canvasInset)
                .transaction(value: canvasInset) { @Sendable in $0.animation = nil }
                .offset(x: isPageAside ? FloatingLayout.panelWidth / 2 : 0)
                .overlay {
                    ZoomWindowLayer(model: model, available: size.height, height: $zoomWindowHeight)
                        .padding(.leading, canvasInset)
                }
                .overlay { PageNumberPill(model: model, covered: bottomInset).padding(.leading, canvasInset) }
                .overlay { FloatingChrome(model: model) }
                .onGeometryChange(for: CGSize.self) { @Sendable in $0.size } action: { size = $0 }
                .ignoresSafeArea(edges: .bottom)
        }
        .background(.background)
        .onChange(of: isPanelDocked) { _, isDocked in dock(isDocked) }
        .onChange(of: model.openedURL) { _, url in
            guard let url else { return }
            model.openedURL = nil
            openURL(url)
        }
        .modifier(PaperScheme(model: model))
    }

    private var isPanelDocked: Bool {
        model.showsPagePanel && size.width >= FloatingLayout.dockingWidth
    }

    /// Slides the page to its new middle while the canvas keeps its size. The canvas is resized once, while the
    /// panel covers the strip that comes or goes: after opening, and before closing.
    private func dock(_ isDocked: Bool) {
        if reduceMotion {
            canvasInset = isDocked ? FloatingLayout.panelWidth : 0
            isPageAside = isDocked
        } else if isDocked {
            withAnimation(Motion.panel) {
                isPageAside = true
            } completion: {
                // The panel may have been closed again on the way.
                if isPanelDocked { canvasInset = FloatingLayout.panelWidth }
            }
        } else {
            canvasInset = 0
            withAnimation(Motion.panel) { isPageAside = false }
        }
    }

    private var bottomInset: CGFloat {
        max(model.showsZoomWindow ? zoomWindowHeight : 0, model.keyboardInset)
    }

    private var canvas: some View {
        CanvasView(model: model, showsPerformance: model.showsPerformance, bottomInset: bottomInset)
            .modifier(MediaDropTarget(model: model))
            .overlay { CanvasOverlays(model: model) }
            .overlay { RulerOverlay(model: model) }
            .overlay { ZoomFrameLayer(model: model) }
            .overlay { DamagedPageNote(model: model) }
            #if DEBUG
            .onGeometryChange(for: CGRect.self) { @Sendable in $0.frame(in: .global) } action: { TapPlace.shared.canvas = $0 }
            #endif
            .clipped()
    }
}

/// Apart from `EditorScreen`, because the page changes with every stroke.
private struct PaperScheme: ViewModifier {
    let model: EditorModel
    @Environment(AppWindow.self) private var window: AppWindow?

    /// The library follows the iPad's own appearance.
    private var scheme: ColorScheme? {
        window?.showsLibrary == true ? nil : model.page.paper.isDark ? .dark : .light
    }

    func body(content: Content) -> some View {
        content.preferredColorScheme(scheme)
    }
}

// The layers below stay in place while their content comes and goes, so that what is on its way out
// takes no more touches. Each animates only its own appearance.

private struct ZoomFrameLayer: View {
    let model: EditorModel

    var body: some View {
        ZStack {
            if model.showsZoomWindow { ZoomWindowFrame(model: model).transition(.opacity) }
        }
        .allowsHitTesting(model.showsZoomWindow)
        .motion(Motion.quick, value: model.showsZoomWindow)
    }
}

private struct ZoomWindowLayer: View {
    let model: EditorModel
    let available: CGFloat
    @Binding var height: CGFloat
    @State private var clearance: CGFloat = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            // Keeps the layer as large as the canvas, so the panel leaves from where it was.
            Color.clear
                .background { BottomClearance { clearance = $0 } }
                .allowsHitTesting(false)
            if model.showsZoomWindow {
                ZoomWindowPanel(model: model, available: available, clearance: clearance)
                    .onGeometryChange(for: CGFloat.self) { @Sendable in $0.size.height } action: { height = $0 }
                    .slides(from: .bottom)
            }
        }
        .allowsHitTesting(model.showsZoomWindow)
        .motion(Motion.panel, value: model.showsZoomWindow)
    }
}

/// Says why nothing can be written on a page whose file is damaged.
private struct DamagedPageNote: View {
    let model: EditorModel

    var body: some View {
        if model.document.unreadable.contains(model.page.id) {
            Text("This page could not be read. Its file was left alone, and nothing can be written here.")
                .foregroundStyle(ChromeColor.ink)
                .multilineTextAlignment(.center)
                .padding(20)
                .frame(maxWidth: 360)
                .background(.regularMaterial, in: .rect(cornerRadius: 16))
                .padding(24)
                .allowsHitTesting(false)
        }
    }
}
