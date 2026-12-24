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
        .modifier(MediaProblemAlert(model: model))
    }
}

/// Says what went wrong with an import.
private struct MediaProblemAlert: ViewModifier {
    let model: EditorModel

    func body(content: Content) -> some View {
        content.alert(model.media.problem == MediaSession.deadLink ? "No page to open" : "Could not add this", isPresented: Binding(
            get: { model.media.problem != nil },
            set: { if !$0 { model.media.problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.media.problem ?? "")
            }
    }
}
