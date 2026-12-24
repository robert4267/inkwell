import CoreContracts
import CoreGraphics
import Foundation
import ImageIO
import Synchronization

/// Draws imported images and the first page of imported PDFs.
enum AssetDrawing {
    /// Fills `frame`. Returns false when the data cannot be read.
    @discardableResult
    static func draw(_ asset: PageAsset, in frame: CGRect, scale: CGFloat, context: CGContext) -> Bool {
        guard frame.width > 0, frame.height > 0 else { return false }
        switch asset.kind {
        case .image:
            guard let image = ImageStore.shared.image(for: asset, pixels: max(frame.width, frame.height) * scale)
            else { return false }
            context.saveGState()
            context.interpolationQuality = .high
            context.translateBy(x: frame.minX, y: frame.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: CGRect(origin: .zero, size: frame.size))
            context.restoreGState()
        case .pdf:
            guard let document = openPDF(asset), let page = document.page(at: 1),
                  let size = pageSize(of: page) else { return false }
            context.saveGState()
            context.interpolationQuality = .high
            context.translateBy(x: frame.minX, y: frame.maxY)
            context.scaleBy(x: frame.width / size.width, y: -frame.height / size.height)
            context.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size),
                                                         rotate: 0, preserveAspectRatio: true))
            context.clip(to: page.getBoxRect(.cropBox))
            withExtendedLifetime(document) { context.drawPDFPage(page) }
            context.restoreGState()
        }
        return true
    }

    static func naturalSize(of asset: PageAsset) -> CGSize? {
        switch asset.kind {
        case .image:
            guard let source = CGImageSourceCreateWithData(asset.data as CFData, nil) else { return nil }
            return imageSize(of: source)
        case .pdf:
            guard let document = openPDF(asset), let page = document.page(at: 1) else { return nil }
            return withExtendedLifetime(document) { pageSize(of: page) }
        }
    }

    /// PDF documents may not be shared between threads, so every call opens its own.
    private static func openPDF(_ asset: PageAsset) -> CGPDFDocument? {
        guard let provider = CGDataProvider(data: asset.data as CFData) else { return nil }
        return CGPDFDocument(provider)
    }

    private static func pageSize(of page: CGPDFPage) -> CGSize? {
        let box = page.getBoxRect(.cropBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let isSideways = page.rotationAngle % 180 != 0
        return isSideways ? CGSize(width: box.height, height: box.width) : box.size
    }

    fileprivate static func imageSize(of source: CGImageSource) -> CGSize? {
        guard let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 else { return nil }
        // EXIF orientations 5 to 8 lie on their side.
        let isSideways = (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return isSideways ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }
}

/// Decoded images, upright and no larger than needed. The least recently used ones go first.
final class ImageStore: Sendable {
    static let shared = ImageStore(byteLimit: 128 << 20)

    private struct Key: Hashable {
        let asset: AssetID
        let side: Int
    }

    private struct State {
        var images: [Key: CGImage] = [:]
        /// Oldest first.
        var order: [Key] = []
        var bytes = 0
        /// Longest side of each image seen, in pixels. 0 when it cannot be read.
        var sourceSides: [AssetID: Int] = [:]
    }

    private let byteLimit: Int
    private let state = Mutex(State())

    init(byteLimit: Int) { self.byteLimit = byteLimit }

    var usedBytes: Int { state.withLock { $0.bytes } }

    /// `pixels` is the longest side on screen. Sizes go in powers of two up to 4096, so zooming
    /// decodes rarely. Decoding holds the lock, so tiles that need the same image wait for one decode.
    func image(for asset: PageAsset, pixels: CGFloat) -> CGImage? {
        let limit = byteLimit
        return state.withLock { state -> CGImage? in
            var source: CGImageSource?
            let sourceSide: Int
            if let known = state.sourceSides[asset.id] {
                sourceSide = known
            } else {
                source = CGImageSourceCreateWithData(asset.data as CFData, nil)
                let size = source.flatMap { AssetDrawing.imageSize(of: $0) } ?? .zero
                sourceSide = Int(max(size.width, size.height))
                state.sourceSides[asset.id] = sourceSide
            }
            guard sourceSide > 0 else { return nil }

            var side = 512
            while CGFloat(side) < pixels, side < sourceSide, side < 4096 { side *= 2 }
            let key = Key(asset: asset.id, side: side)
            if let hit = state.images[key] {
                state.order.removeAll { $0 == key }
                state.order.append(key)
                return hit
            }

            source = source ?? CGImageSourceCreateWithData(asset.data as CFData, nil)
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: side,
            ]
            guard let source, let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            else { return nil }
            state.images[key] = image
            state.order.append(key)
            state.bytes += image.bytesPerRow * image.height
            while state.bytes > limit, state.order.count > 1 {
                let oldest = state.order.removeFirst()
                if let old = state.images.removeValue(forKey: oldest) {
                    state.bytes -= old.bytesPerRow * old.height
                }
            }
            return image
        }
    }
}
