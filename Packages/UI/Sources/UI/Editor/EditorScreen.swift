import CoreContracts
import SwiftUI

/// The editor: chrome on top, the page below, and the overlays that follow the page.
struct EditorScreen: View {
    @Bindable var model: EditorModel
    let version: String
    @State private var zoomWindowHeight: CGFloat = 0
    @State private var size = CGSize.zero
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 0) {
            EditorBars(model: model, version: version)
            canvas
                .padding(.leading, isPanelDocked ? FloatingLayout.panelWidth : 0)
                .overlay { FloatingChrome(model: model) }
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                .ignoresSafeArea(edges: .bottom)
        }
        .background(.background)
        .onChange(of: model.openedURL) { _, url in
            guard let url else { return }
            model.openedURL = nil
            openURL(url)
        }
        .preferredColorScheme(model.page.paper.isDark ? .dark : .light)
    }

    private var isPanelDocked: Bool {
        model.showsPagePanel && size.width >= FloatingLayout.dockingWidth
    }

    private var bottomInset: CGFloat {
        max(model.showsZoomWindow ? zoomWindowHeight : 0, model.keyboardInset)
    }

    private var canvas: some View {
        CanvasView(model: model, showsPerformance: model.showsPerformance, bottomInset: bottomInset)
            .modifier(MediaDropTarget(model: model))
            .overlay { CanvasOverlays(model: model) }
            .overlay { RulerOverlay(model: model) }
            .overlay { if model.showsZoomWindow { ZoomWindowFrame(model: model) } }
            .clipped()
            .overlay(alignment: .bottom) {
                if model.showsZoomWindow {
                    ZoomWindowPanel(model: model, available: size.height)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { zoomWindowHeight = $0 }
                }
            }
    }
}
