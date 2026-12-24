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
        ForEach(library.collections) { collectionButton($0) }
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

    private func collectionButton(_ collection: StickerCollection) -> some View {
        let id = collection.id
        return Button { open = id } label: { MediaTextLabel(text: collection.name, isOn: open == id) }
            .buttonStyle(.plain)
            .popover(isPresented: Binding(get: { open == id }, set: { if !$0, open == id { open = nil } })) {
                StickerPicker(model: model, id: id) { open = nil }
                    .presentationCompactAdaptation(.popover)
            }
    }
}

private struct StickerPicker: View {
    let model: EditorModel
    let id: UUID
    let close: () -> Void
    @State private var isRenaming = false
    @State private var isDeleting = false
    @State private var isUnreadable = false
    @State private var name = ""
    @State private var picksPhotos = false
    @State private var picksFiles = false

    private var library: StickerLibrary { model.media.stickers }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if isUnreadable { warning("A picture could not be read.") }
            if library.saveFailed { warning("The last change could not be saved.") }
            grid
        }
        .padding(16)
        .frame(width: 320, height: 340, alignment: .top)
        .modifier(PictureSources(picksPhotos: $picksPhotos, picksFiles: $picksFiles,
                                 largestSide: ImageImport.stickerSide) { add($0) })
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
            isUnreadable = true
            return
        }
        isUnreadable = false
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
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 8)], spacing: 8) {
                    ForEach(Array(stickers.enumerated()), id: \.element.id) { index, sticker in
                        cell(sticker, number: index + 1)
                    }
                }
            }
        }
    }

    private func cell(_ sticker: Sticker, number: Int) -> some View {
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
            Button("Delete", systemImage: "trash", role: .destructive) { library.remove(sticker.id, from: id) }
        }
        .accessibilityLabel("Sticker \(number)")
    }
}

/// A small picture of items and ink, fitted into its frame.
struct PictureThumbnail: View {
    let picture: ItemPicture

    var body: some View {
        GeometryReader { space in
            PictureBoardHost(picture: picture, camera: Self.camera(for: picture.extent, in: space.size))
        }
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

private struct PictureBoardHost: UIViewRepresentable {
    let picture: ItemPicture
    let camera: PageTransform

    func makeUIView(context: Context) -> PictureBoard { PictureBoard(frame: .zero) }
    func updateUIView(_ view: PictureBoard, context: Context) { view.show(picture, camera: camera) }
}
