import CoreContracts
import CoreGraphics
import DocumentStore
import Foundation
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Turns photos and files into page assets of a sensible size.
enum ImageImport {
    /// Pixels on the longer side. Enough for a full page at about 250%.
    static let largestSide = 3072
    static let stickerSide = 1024

    /// Nil when the data is no readable image or PDF. Small upright pictures keep their bytes.
    /// Others become HEIC, or PNG when they are see-through.
    static func asset(from data: Data, largestSide: Int = ImageImport.largestSide) -> PageAsset? {
        if data.prefix(5) == Data("%PDF-".utf8) {
            guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider),
                  document.numberOfPages > 0, !document.isEncrypted || document.isUnlocked else { return nil }
            return PageAsset(kind: .pdf, data: data)
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let isUpright = (info[kCGImagePropertyOrientation] as? Int ?? 1) == 1
        let type = CGImageSourceGetType(source) as String?
        let keeps = [UTType.heic, .png, .jpeg].contains { $0.identifier == type }
        if keeps, isUpright, max(width, height) <= largestSide,
           CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete { return PageAsset(kind: .image, data: data) }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(largestSide, max(width, height)),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let isTransparent = info[kCGImagePropertyHasAlpha] as? Bool ?? false
        // Some devices cannot write HEIC.
        let types: [UTType] = isTransparent ? [.png] : [.heic, .jpeg]
        for type in types {
            if let new = encode(image, as: type) { return PageAsset(kind: .image, data: new) }
        }
        return nil
    }

    static func encode(_ image: CGImage, as type: UTType) -> Data? {
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data as CFMutableData, type.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(file) && data.length > 0 ? data as Data : nil
    }

    /// Only the first page of a PDF becomes a picture.
    static func leavesOutPages(_ asset: PageAsset) -> Bool {
        guard asset.kind == .pdf, let provider = CGDataProvider(data: asset.data as CFData),
              let document = CGPDFDocument(provider) else { return false }
        return document.numberOfPages > 1
    }

    /// Decoding a large photo takes a while, so it runs in the background.
    static func prepare(_ data: Data, largestSide: Int = ImageImport.largestSide) async -> PageAsset? {
        await Task.detached(priority: .userInitiated) { ImageImport.asset(from: data, largestSide: largestSide) }.value
    }

    /// Reads a file from the document picker.
    static func prepare(_ url: URL, largestSide: Int = ImageImport.largestSide) async -> PageAsset? {
        await Task.detached(priority: .userInitiated) { () -> PageAsset? in
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? FileAccess.reading(url, { try Data(contentsOf: $0) }) else { return nil }
            return ImageImport.asset(from: data, largestSide: largestSide)
        }.value
    }

    static func prepare(_ item: PhotosPickerItem, largestSide: Int = ImageImport.largestSide) async -> PageAsset? {
        guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
        return await prepare(data, largestSide: largestSide)
    }

    /// A photo just taken. The file remembers which way up it is, so it takes the same path as the others.
    static func prepare(_ photo: UIImage) async -> PageAsset? {
        await Task.detached(priority: .userInitiated) { () -> PageAsset? in
            photo.jpegData(compressionQuality: 0.95).flatMap { ImageImport.asset(from: $0) }
        }.value
    }

    /// At most 60% of the page in each direction, never enlarged, and kept on the page.
    static func frame(for size: CGSize, around center: CGPoint, on page: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return CGRect(origin: center, size: .zero) }
        let scale = min(1, page.width * 0.6 / size.width, page.height * 0.6 / size.height)
        let width = size.width * scale, height = size.height * scale
        return CGRect(x: min(max(center.x - width / 2, 0), page.width - width),
                      y: min(max(center.y - height / 2, 0), page.height - height),
                      width: width, height: height)
    }
}

/// Pictures and text from other apps, by drop or paste.
@MainActor
enum MediaTransfer {
    static let types: [UTType] = [.image, .pdf, .utf8PlainText]
    /// Starts the text that stands for a page while it is dragged in the page panel.
    static let pagePrefix = "inkwell-page:"

    /// `point` is in page space. Nil uses the middle of the view.
    static func insert(_ providers: [NSItemProvider], into model: EditorModel, at point: CGPoint? = nil) {
        let start = model.newBatch(at: point)
        Task {
            var batch = start
            for provider in providers {
                if let type = [UTType.image, .pdf].first(where: {
                    provider.hasItemConformingToTypeIdentifier($0.identifier)
                }) {
                    if let data = await load(type, from: provider), let asset = await ImageImport.prepare(data) {
                        guard model.stillTakes(batch) else { return }
                        batch.add(model.insert(asset, at: batch.place))
                        model.mentionPagesLeftOut(of: asset)
                    } else {
                        model.media.problem = "This picture could not be read."
                    }
                } else if let data = await load(.utf8PlainText, from: provider),
                          let text = String(data: data, encoding: .utf8) {
                    guard !text.hasPrefix(pagePrefix) else {
                        model.media.problem = MediaSession.pagesStay
                        continue
                    }
                    guard model.stillTakes(batch) else { return }
                    // Without a place of its own, text goes where someone is typing.
                    if point == nil, model.media.editor?.insert(text) == true { continue }
                    batch.add(model.insert(text: text, at: batch.place))
                }
            }
            batch.finish(in: model)
        }
    }

    private static func load(_ type: UTType, from provider: NSItemProvider) async -> Data? {
        guard provider.hasItemConformingToTypeIdentifier(type.identifier) else { return nil }
        return await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { @Sendable data, _ in
                continuation.resume(returning: data)
            }
        }
    }
}

/// Lets the canvas take pictures and text dragged in from other apps.
struct MediaDropTarget: ViewModifier {
    let model: EditorModel

    func body(content: Content) -> some View {
        content.onDrop(of: MediaTransfer.types, delegate: MediaDrop(model: model))
    }
}

private struct MediaDrop: DropDelegate {
    let model: EditorModel

    func validateDrop(info: DropInfo) -> Bool {
        !model.tools.isReadOnly && info.hasItemsConforming(to: MediaTransfer.types)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .copy) }

    func performDrop(info: DropInfo) -> Bool {
        let providers = info.itemProviders(for: MediaTransfer.types)
        guard !providers.isEmpty else { return false }
        MediaTransfer.insert(providers, into: model, at: model.camera.transform.toPage(info.location))
        return true
    }
}
