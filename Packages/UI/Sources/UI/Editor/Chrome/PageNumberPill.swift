import CoreContracts
import SwiftUI

/// Says for a moment which page this is, after a page turn or when pages come or go.
struct PageNumberPill: View {
    private struct Place: Equatable {
        let document: NotebookID
        let index: Int
        let count: Int
    }

    let model: EditorModel
    /// Bottom of the canvas covered by the zoom window or the keyboard.
    let covered: CGFloat
    @State private var isShown = false
    /// Counts the changes, so that each one starts the time again.
    @State private var changes = 0

    var body: some View {
        let place = Place(document: model.document.id, index: model.document.currentIndex,
                          count: model.document.pages.count)
        Text("\(place.index + 1) / \(place.count)")
            .font(.system(size: 15, weight: .medium).monospacedDigit())
            .foregroundStyle(ChromeColor.ink)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(.regularMaterial, in: .capsule)
            .opacity(isShown ? 1 : 0)
            .motion(Motion.standard, value: isShown)
            // Goes at once when the pencil lands, without a fade under the stroke.
            .opacity(model.isDrawing ? 0 : 1)
            // Without the zoom window it stays clear of the home indicator.
            .padding(.bottom, covered > 0 ? covered + 12 : 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: place) { old, new in
                guard old.document == new.document, !model.isDrawing else { return }
                isShown = true
                changes += 1
            }
            .onChange(of: model.isDrawing) { _, isDrawing in if isDrawing { isShown = false } }
            .task(id: changes) {
                guard isShown else { return }
                try? await Task.sleep(for: .seconds(1.5))
                if !Task.isCancelled { isShown = false }
            }
    }
}
