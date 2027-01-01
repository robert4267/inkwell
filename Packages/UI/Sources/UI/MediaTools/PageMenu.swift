import CoreContracts
import SwiftUI

/// The menu a held finger opens on the page. It goes away as soon as anything else happens there.
struct PageMenuLayer: View {
    let model: EditorModel

    var body: some View {
        let model = model
        // SwiftUI may call this closure off the main thread, so everything else happens in views of their own.
        GeometryReader { @Sendable space in PageMenuArea(model: model, space: space.size) }
    }
}

private struct PageMenuArea: View {
    let model: EditorModel
    let space: CGSize

    nonisolated init(model: EditorModel, space: CGSize) {
        self.model = model
        self.space = space
    }

    var body: some View { PlacedPageMenu(model: model, space: space) }
}

private struct PlacedPageMenu: View {
    let model: EditorModel
    let space: CGSize
    @State private var size = CGSize(width: 160, height: 52)

    var body: some View {
        if let point = model.pageMenu, !model.tools.isReadOnly {
            let place = CGRect(origin: model.camera.transform.toView(point), size: .zero)
            PageMenu(model: model, point: point)
                .fixedSize()
                .onGeometryChange(for: CGSize.self) { @Sendable in $0.size } action: { size = $0 }
                .position(MenuPlacement.center(for: size, near: place, in: space))
                .id("\(point.x) \(point.y)")
                .transition(.quietFade)
        }
    }
}

private struct PageMenu: View {
    let model: EditorModel
    let point: CGPoint
    @State private var canPaste = false
    /// Of what the finger is on.
    @State private var link: ItemLink?

    var body: some View {
        HStack(spacing: 0) {
            if let link { button("Open link", isEnabled: true) { model.follow(link) } }
            button("Paste", isEnabled: canPaste) { model.pasteNewest(at: point) }
            button("Select all", isEnabled: !model.page.items.isEmpty || !model.page.strokes.isEmpty) { model.selectAll() }
        }
        .padding(4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.2), radius: 7, y: 2)
        // These only ask what kind of thing was copied, which needs no permission.
        .onAppear {
            canPaste = model.canPaste || UIPasteboard.general.holdsMedia
            link = model.link(at: point)
        }
        .onChange(of: model.camera.transform) { close() }
        .onChange(of: model.page) { close() }
        .onChange(of: model.tools.kind) { close() }
        .onChange(of: model.selection) { close() }
    }

    private func button(_ title: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            close()
            action()
        } label: {
            MediaTextLabel(text: title).opacity(isEnabled ? 1 : 0.35)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }

    /// Not when another menu has opened elsewhere since.
    private func close() { if model.pageMenu == point { model.pageMenu = nil } }
}
