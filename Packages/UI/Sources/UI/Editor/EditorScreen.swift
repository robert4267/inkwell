import CoreContracts
import SwiftUI

/// The editor: chrome on top, the page below, and the overlays that follow the page.
struct EditorScreen: View {
    @Bindable var model: EditorModel
    let version: String
    @State private var zoomWindowHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            EditorBars(model: model, version: version)
            CanvasView(model: model, showsPerformance: model.showsPerformance,
                       bottomInset: model.showsZoomWindow ? zoomWindowHeight : 0)
                .overlay { CanvasOverlays(model: model) }
                .overlay { RulerOverlay(model: model) }
                .clipped()
                .overlay(alignment: .bottom) {
                    if model.showsZoomWindow {
                        ZoomWindowPanel(model: model)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { zoomWindowHeight = $0 }
                    }
                }
                .overlay { FloatingChrome(model: model) }
                .ignoresSafeArea(edges: .bottom)
        }
        .background(.background)
        .preferredColorScheme(model.page.paper.isDark ? .dark : .light)
    }
}
