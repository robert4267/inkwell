import CoreContracts
import SwiftUI

/// Selection handles, text editing, lasso and laser traces, hover ring.
///
/// Views that take touches exist only while there is a selection, a text being typed or a crop,
/// so plain writing never has anything above the canvas that could catch it.
struct CanvasOverlays: View {
    let model: EditorModel

    var body: some View {
        ZStack {
            PictureLayer(model: model)
            LassoTrail(model: model)
            LaserTrail(model: model)
            HoverRing(model: model)
            SelectionLayer(model: model)
            TextEditingLayer(model: model)
            SelectionMenuLayer(model: model)
            PageMenuLayer(model: model)
            CropLayer(model: model)
        }
        .modifier(MediaMessages(model: model))
    }
}

/// Says what went wrong with an import, and shares pictures. Both wait until a picker or menu has closed,
/// because iPadOS would not show them before.
private struct MediaMessages: ViewModifier {
    let model: EditorModel
    @State private var anchor = WindowAnchor()
    @State private var isShown = false
    /// Stays while the message fades out.
    @State private var text = ""
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content
            .background { WindowReader(anchor: anchor) }
            .task(id: model.media.problem) {
                guard let problem = model.media.problem else { return }
                await anchor.waitUntilFree()
                guard !Task.isCancelled else { return }
                text = problem
                isShown = true
            }
            .onChange(of: isShown) { _, isOpen in
                // A newer one is waiting for its turn.
                if !isOpen, model.media.problem == text { model.media.problem = nil }
            }
            .alert(MediaSession.title(of: text), isPresented: $isShown) {
                if text == MediaSession.noCamera {
                    Button("Not now", role: .cancel) {}
                    Button("Open Settings") {
                        if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
                    }
                } else {
                    Button("OK", role: .cancel) {}
                }
            } message: {
                Text(text)
            }
            .task(id: model.media.sharing?.id) {
                guard let picture = model.media.sharing else { return }
                await anchor.waitUntilFree()
                guard !Task.isCancelled else { return }
                model.media.sharing = nil
                anchor.share(picture) { model.media.problem = MediaSession.cannotShare }
            }
    }
}
