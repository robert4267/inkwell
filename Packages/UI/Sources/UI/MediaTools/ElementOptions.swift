import CoreContracts
import SwiftUI

/// The sticker collections as buttons, each opening its stickers.
struct ElementOptions: View {
    let model: EditorModel
    @State private var open: UUID?
    @State private var isNaming = false
    @State private var name = ""

    private var library: StickerLibrary { model.media.stickers }

    var body: some View {
        // Copies, because SwiftUI may run the closure on another thread.
        let model = model, opened = open
        let show: @MainActor (UUID) -> Void = { open = $0 }
        let hide: @MainActor (UUID) -> Void = { if open == $0 { open = nil } }
        ForEach(library.collections) { @Sendable collection in
            CollectionButton(model: model, id: collection.id, name: collection.name,
                             isOpen: opened == collection.id, show: show, hide: hide)
        }
        MediaButton(label: "New collection", symbol: "plus") {
            name = ""
            isNaming = true
        }
        .alert("New collection", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Create") { library.addCollection(named: name) }
        }
    }
}

private struct CollectionButton: View {
    let model: EditorModel
    let id: UUID
    let name: String
    let isOpen: Bool
    let show: @MainActor (UUID) -> Void
    /// Does nothing when another one is open.
    let hide: @MainActor (UUID) -> Void

    nonisolated init(model: EditorModel, id: UUID, name: String, isOpen: Bool,
                     show: @escaping @MainActor (UUID) -> Void, hide: @escaping @MainActor (UUID) -> Void) {
        self.model = model
        self.id = id
        self.name = name
        self.isOpen = isOpen
        self.show = show
        self.hide = hide
    }

    var body: some View {
        Button { show(id) } label: { MediaTextLabel(text: name, isOn: isOpen) }
            .buttonStyle(.plain)
            .popover(isPresented: Binding(get: { isOpen }, set: { if !$0 { hide(id) } })) {
                StickerPicker(model: model, id: id) { hide(id) }
                    .presentationCompactAdaptation(.popover)
            }
    }
}

private struct StickerPicker: View {
    let model: EditorModel
    let id: UUID
    let close: @MainActor () -> Void
    @State private var isRenaming = false
    @State private var isDeleting = false
    /// About the last picture that was added.
    @State private var notice: String?
    @State private var name = ""
    @State private var picksPhotos = false
    @State private var picksFiles = false

    private var library: StickerLibrary { model.media.stickers }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if let notice { warning(notice) }
            if let damage = library.damage { warning(damage) }
            if library.saveFailed { warning("The last change could not be saved.") }
            grid
        }
        .padding(16)
        .frame(width: 320, height: 340, alignment: .top)
        .modifier(PictureSources(picksPhotos: $picksPhotos, picksFiles: $picksFiles,
                                 largestSide: ImageImport.stickerSide) { PictureReceiver(add: { add($0) }) })
        .alert("Rename collection", isPresented: $isRenaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { library.rename(id, to: name) }
        }
        .alert("Delete this collection and its stickers?", isPresented: $isDeleting) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                close()
                library.removeCollection(id)
            }
        }
    }

    private func add(_ asset: PageAsset?) {
        guard let asset, let sticker = Sticker(asset) else {
            notice = "A picture could not be read."
            return
        }
        notice = ImageImport.leavesOutPages(asset) ? "Only the first page of the PDF was added." : nil
        library.add(sticker, to: id)
    }

    private func warning(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.red)
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text(library.collection(id)?.name ?? "").font(.headline).lineLimit(1)
            Spacer()
            addMenu
            Menu {
                Button("Rename", systemImage: "pencil") {
                    name = library.collection(id)?.name ?? ""
                    isRenaming = true
                }
                Button("Delete collection", systemImage: "trash", role: .destructive) { isDeleting = true }
            } label: {
                MediaIcon(symbol: "ellipsis")
            }
            .accessibilityLabel("Collection options")
        }
    }

    private var addMenu: some View {
        Menu {
            Button("From photos", systemImage: "photo.on.rectangle") { picksPhotos = true }
            Button("From files", systemImage: "folder") { picksFiles = true }
            Button("From selection", systemImage: "lasso") {
                if let sticker = model.selectionAsSticker { library.add(sticker, to: id) }
            }
            .disabled(model.selection == nil)
        } label: {
            MediaIcon(symbol: "plus")
        }
        .accessibilityLabel("Add sticker")
    }

    @ViewBuilder
    private var grid: some View {
        let stickers = library.collection(id)?.stickers ?? []
        if stickers.isEmpty {
            ContentUnavailableView("No stickers yet", systemImage: "star",
                                   description: Text("Add a photo, a file or something you selected."))
        } else {
            let model = model, id = id, close = close
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 8)], spacing: 8) {
                    ForEach(Array(stickers.enumerated()), id: \.element.id) { @Sendable index, sticker in
                        StickerCell(model: model, collection: id, sticker: sticker, number: index + 1, close: close)
                    }
                }
            }
        }
    }
}

private struct StickerCell: View {
    let model: EditorModel
    let collection: UUID
    let sticker: Sticker
    let number: Int
    let close: @MainActor () -> Void

    nonisolated init(model: EditorModel, collection: UUID, sticker: Sticker, number: Int,
                     close: @escaping @MainActor () -> Void) {
        self.model = model
        self.collection = collection
        self.sticker = sticker
        self.number = number
        self.close = close
    }

    var body: some View {
        Button {
            model.insert(sticker)
            close()
        } label: {
            PictureThumbnail(picture: sticker.picture)
                .padding(6)
                .frame(height: 72)
                .frame(maxWidth: .infinity)
                // Stickers are drawn for light paper.
                .background(.white, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Delete", systemImage: "trash", role: .destructive) {
                model.media.stickers.remove(sticker.id, from: collection)
            }
        }
        .accessibilityLabel("Sticker \(number)")
    }
}

/// A small picture of items and ink, fitted into its frame.
struct PictureThumbnail: View {
    let picture: ItemPicture

    var body: some View {
        // A copy, because SwiftUI may run the closure on another thread.
        let picture = picture
        GeometryReader { @Sendable space in FittedPicture(picture: picture, size: space.size) }
            .allowsHitTesting(false)
    }

    /// Centred, and at most twice the size on the page.
    static func camera(for extent: CGRect, in size: CGSize) -> PageTransform {
        guard !extent.isNull, extent.width > 0, extent.height > 0, size.width > 0, size.height > 0 else { return .identity }
        let zoom = min(size.width / extent.width, size.height / extent.height, 2)
        return PageTransform(zoom: zoom, origin: CGPoint(x: size.width / 2 - extent.midX * zoom,
                                                         y: size.height / 2 - extent.midY * zoom))
    }
}

private struct FittedPicture: View {
    let picture: ItemPicture
    let size: CGSize

    nonisolated init(picture: ItemPicture, size: CGSize) {
        self.picture = picture
        self.size = size
    }

    var body: some View {
        PictureBoardHost(picture: picture, camera: PictureThumbnail.camera(for: picture.extent, in: size))
    }
}

private struct PictureBoardHost: UIViewRepresentable {
    let picture: ItemPicture
    let camera: PageTransform

    func makeUIView(context: Context) -> PictureBoard { PictureBoard(frame: .zero) }
    func updateUIView(_ view: PictureBoard, context: Context) { view.show(picture, camera: camera) }
}
