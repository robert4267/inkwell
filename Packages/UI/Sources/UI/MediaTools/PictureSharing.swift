import CoreContracts
import CoreGraphics
import DocumentStore
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A picture on its way to another app.
struct SharedPicture: Identifiable, Sendable {
    let id = UUID()
    /// In a folder of its own.
    let file: URL
    /// What it shows, in the space of the canvas.
    let place: CGRect

    /// The picture as it was added. Cropped or turned ones, and PDFs, are drawn as they look on the page.
    static func file(of item: PageItem) -> URL? {
        guard case .image(let image) = item.content else { return nil }
        if image.asset.kind == .image, image.crop.isEmpty, item.rotation == 0,
           let source = CGImageSourceCreateWithData(image.asset.data as CFData, nil),
           let name = CGImageSourceGetType(source), let type = UTType(name as String) {
            return write(image.asset.data, type: type, name: "Picture")
        }
        // As sharp as the picture itself.
        let width = image.asset.kind == .image ? BackdropRenderer.naturalSize(of: image.asset)?.width ?? 0 : 0
        let sharpness = item.frame.width > 0 ? max(3, width / item.frame.width) : 3
        return PageClipboard.png(of: ItemPicture(items: [item]), sharpness: sharpness)
            .flatMap { write($0, type: .png, name: "Picture") }
    }

    static func write(_ data: Data, type: UTType, name: String) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Shared").appending(path: UUID().uuidString)
        let file = folder.appending(path: name).appendingPathExtension(for: type)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file)
            return file
        } catch {
            return nil
        }
    }
}

extension EditorModel {
    /// Opens the share sheet for the selected picture.
    func shareImage() {
        guard let item = singleItem, case .image = item.content else { return }
        share { SharedPicture.file(of: item) }
    }

    /// Opens the share sheet for a picture of what is selected, on the colour of the paper.
    func takeScreenshot() {
        guard let selection else { return }
        let items = Set(selection.items), strokes = inkOf(selection)
        let picture = ItemPicture(items: page.items.filter { items.contains($0.id) },
                                  strokes: page.strokes.filter { strokes.contains($0.id) }, paper: page.paper)
        share {
            PageClipboard.png(of: picture, showsPaper: true)
                .flatMap { SharedPicture.write($0, type: .png, name: "Screenshot") }
        }
    }

    private func share(_ make: @escaping @Sendable () -> URL?) {
        // A second tap while the first picture is drawn.
        guard let selection, !media.isPreparingShare else { return }
        let place = selection.bounds.applying(camera.transform.affine)
        media.isPreparingShare = true
        Task {
            let file = await Task.detached(priority: .userInitiated) { make() }.value
            media.isPreparingShare = false
            if let file {
                media.sharing = SharedPicture(file: file, place: place)
            } else {
                media.problem = MediaSession.cannotShare
            }
        }
    }
}
