import CoreContracts
import CoreGraphics
import SwiftUI

/// Keeps the menu next to the selection. Only this small view follows the camera. The menu fades
/// where it is and comes back where the selection lands, and never slides across the page.
struct SelectionMenuLayer: View {
    let model: EditorModel

    var body: some View {
        let model = self.model
        // SwiftUI may call this closure off the main thread, so it only makes a view.
        GeometryReader { @Sendable space in SelectionMenuSpace(model: model, canvas: space.size) }
            .onChange(of: model.selection?.items) { model.media.hidesMenu = false }
            .onChange(of: model.selection?.strokes) { model.media.hidesMenu = false }
    }
}

private struct SelectionMenuSpace: View {
    let model: EditorModel
    let canvas: CGSize

    nonisolated init(model: EditorModel, canvas: CGSize) {
        self.model = model
        self.canvas = canvas
    }

    var body: some View { PlacedSelectionMenu(model: model, canvas: canvas) }
}

private struct PlacedSelectionMenu: View {
    let model: EditorModel
    let canvas: CGSize
    @State private var size = CGSize(width: 320, height: 52)

    var body: some View {
        ZStack {
            if let selection = model.selection, isVisible,
               let quad = SelectionFrame(selection, in: model.page)?
                   .quad(moved: .identity, camera: model.camera.transform) {
                SelectionMenu(model: model)
                    .fixedSize()
                    .onGeometryChange(for: CGSize.self) { @Sendable in $0.size } action: { size = $0 }
                    .position(MenuPlacement.center(for: size, near: quad.bounds, in: canvas))
                    .id(MenuKey(selection))
                    .transition(.quietFade)
            }
        }
        .frame(width: canvas.width, height: canvas.height)
    }

    private var isVisible: Bool {
        !model.isTransformingSelection && !model.media.hidesMenu && model.media.cropping == nil
    }
}

/// Tells one selection from the next. Cheap, because it is compared in every frame of a pinch.
private struct MenuKey: Hashable {
    let item: ItemID?
    let stroke: StrokeID?
    let itemCount: Int

    init(_ selection: PageSelection) {
        item = selection.items.first
        // Folding a note changes the ink that counts as selected, but not what is selected.
        stroke = selection.items.isEmpty ? selection.strokes.first : nil
        itemCount = selection.items.count
    }
}

enum MenuPlacement {
    /// Taken by the option pill.
    /// Below the tool options, which can take a second row.
    static let top: CGFloat = 132
    static let cropBarTop: CGFloat = 72
    private static let gap: CGFloat = 16
    private static let edge: CGFloat = 8

    /// Above the selection, else below it, else at the top of the canvas.
    static func center(for size: CGSize, near target: CGRect, in canvas: CGSize) -> CGPoint {
        let half = CGSize(width: size.width / 2, height: size.height / 2)
        let left = half.width + edge, right = canvas.width - half.width - edge
        let x = left > right ? canvas.width / 2 : min(max(target.midX, left), right)
        let above = target.minY - gap - half.height
        let below = target.maxY + gap + half.height
        let lowest = canvas.height - half.height - edge - 20
        let y: CGFloat
        if above - half.height >= top, above <= lowest {
            y = above
        } else if below <= lowest, below - half.height >= top {
            y = below
        } else {
            y = min(top + half.height, max(lowest, half.height))
        }
        return CGPoint(x: x, y: y)
    }
}

private struct CollectionButton: View {
    let name: String
    let id: UUID
    let add: @MainActor (UUID) -> Void

    nonisolated init(name: String, id: UUID, add: @escaping @MainActor (UUID) -> Void) {
        self.name = name
        self.id = id
        self.add = add
    }

    var body: some View { Button(name) { add(id) } }
}

struct SelectionMenu: View {
    let model: EditorModel
    @State private var linksItem = false

    var body: some View {
        HStack(spacing: 0) {
            if let item = model.singleItem { itemButtons(item) }
            button("Cut", "scissors") { model.cutSelection() }
            button("Copy", "doc.on.doc") { model.copySelection() }
            button("Duplicate", "plus.square.on.square") { model.duplicateSelection() }
            if canRecolor {
                MediaColorButton(label: "Colour", color: currentColor, isInk: true) { color in
                    if let color { model.recolorSelection(color) }
                }
            }
            button("Delete", "trash", role: .destructive) { model.deleteSelection() }
            more
        }
        .padding(4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.2), radius: 7, y: 2)
        .popover(isPresented: $linksItem) { LinkEditor(model: model) }
    }

    @ViewBuilder
    private func itemButtons(_ item: PageItem) -> some View {
        if item.holdsText {
            button("Edit text", "character.cursor.ibeam") { model.editText(of: item) }
        }
        switch item.content {
        case .image:
            button("Crop", "crop") { model.media.cropping = item.id }
        case .stickyNote(let note):
            button(note.isCollapsed ? "Open note" : "Collapse note",
                   note.isCollapsed ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left") {
                model.toggleCollapsed(item)
            }
        case .shape(let shape):
            if shape.isConnector { connectorMenu(shape, item) }
        case .text:
            EmptyView()
        }
    }

    private func connectorMenu(_ shape: ShapeItem, _ item: PageItem) -> some View {
        Menu {
            Picker("Line style", selection: Binding(
                get: { shape.kind }, set: { model.setConnectorKind($0, of: item) })) {
                    ForEach([ShapeItem.Kind.line, .arrow, .curvedArrow], id: \.self) { @Sendable kind in
                        Label(kind.name, systemImage: kind.symbol).tag(kind)
                    }
                }
        } label: {
            MediaIcon(symbol: shape.kind.symbol)
        }
        .accessibilityLabel("Line style")
    }

    private var more: some View {
        Menu {
            Button("Bring to front", systemImage: "square.3.layers.3d.top.filled") { model.reorderSelection(toFront: true) }
                .disabled(!model.canReorderSelection(toFront: true))
            Button("Send to back", systemImage: "square.3.layers.3d.bottom.filled") { model.reorderSelection(toFront: false) }
                .disabled(!model.canReorderSelection(toFront: false))
            if let link = model.singleItem?.textBox?.link {
                Button("Open link", systemImage: "arrow.up.forward.square") { model.follow(link) }
            }
            if model.singleItem?.holdsText == true {
                Button("Link", systemImage: "link") { linksItem = true }
            }
            if case .image? = model.singleItem?.content {
                Button("Share image", systemImage: "square.and.arrow.up") { model.shareImage() }
            } else {
                Button("Take screenshot", systemImage: "camera.viewfinder") { model.takeScreenshot() }
            }
            Menu("Add to elements", systemImage: "star") {
                let add: @MainActor (UUID) -> Void = { addToElements($0) }
                ForEach(model.media.stickers.collections) { @Sendable collection in
                    CollectionButton(name: collection.name, id: collection.id, add: add)
                }
                Button("New collection", systemImage: "plus") {
                    addToElements(model.media.stickers.addCollection(named: "My stickers"))
                }
            }
        } label: {
            MediaIcon(symbol: "ellipsis")
        }
        .accessibilityLabel("More for selection")
    }

    private func addToElements(_ collection: UUID) {
        if let sticker = model.selectionAsSticker { model.media.stickers.add(sticker, to: collection) }
    }

    private func button(_ label: String, _ symbol: String, role: ButtonRole? = nil,
                        action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) { MediaIcon(symbol: symbol) }
            .buttonStyle(.plain)
            .foregroundStyle(role == .destructive ? Color.red : Color.primary)
            .accessibilityLabel(label)
    }

    /// Pictures have no colour to change.
    private var canRecolor: Bool {
        guard let selection = model.selection else { return false }
        if !selection.strokes.isEmpty { return true }
        return model.selectedItems.contains { item in
            if case .image = item.content { return false }
            return true
        }
    }

    private var currentColor: InkColor? {
        for item in model.selectedItems {
            switch item.content {
            case .shape(let shape): return shape.color
            case .text, .stickyNote: return item.textBox?.style.color
            case .image: continue
            }
        }
        guard let id = model.selection?.strokes.first else { return nil }
        return model.page.strokes.first { $0.id == id }?.style.color
    }
}
