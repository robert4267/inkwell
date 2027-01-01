import CoreContracts
import CoreGraphics
import DocumentStore
import Foundation
import Observation
import UIKit
import UniformTypeIdentifiers

/// What was copied in Inkwell. Other apps get it as text or as a picture.
@MainActor
@Observable
final class PageClipboard {
    /// All windows share it.
    static let shared = PageClipboard()

    private(set) var page: PageDocument?
    /// The state of the iPad's clipboard that belongs to `page`.
    @ObservationIgnored private var count = 0

    /// Lies beside everything that Inkwell copies. The iPad can raise its count a moment after a copy,
    /// so the count alone would take Inkwell's own copy for one of another app.
    private static let mark = "app.inkwell.copy"

    /// False when something was copied in another app since.
    var isNewest: Bool {
        let board = UIPasteboard.general
        return page != nil && (board.changeCount == count || board.contains(pasteboardTypes: [Self.mark]))
    }

    /// Ready to paste in Inkwell at once. Text is ready for other apps as well.
    func keep(_ copied: PageDocument) {
        page = copied
        if let text = Self.text(of: copied) { put(text, as: .utf8PlainText) }
        count = UIPasteboard.general.changeCount
    }

    /// Gives other apps a picture of what was kept, unless it is only text. Returns false when that failed.
    func sharePicture(of copied: PageDocument) async -> Bool {
        guard Self.text(of: copied) == nil else { return true }
        let picture = ItemPicture(items: copied.items, strokes: copied.strokes)
        // A page full of ink takes a moment to draw.
        let data = await Task.detached(priority: .userInitiated) { PageClipboard.png(of: picture) }.value
        // Something else was copied meanwhile.
        guard page?.id == copied.id, isNewest else { return true }
        guard let data else { return false }
        put(data, as: .png)
        count = UIPasteboard.general.changeCount
        return true
    }

    private func put(_ value: Any, as type: UTType) {
        UIPasteboard.general.setItems([[type.identifier: value, Self.mark: Data([1])]])
    }

    /// Nil unless everything is a text box.
    static func text(of page: PageDocument) -> String? {
        guard page.strokes.isEmpty, !page.items.isEmpty else { return nil }
        var parts: [String] = []
        for item in page.items {
            guard case .text(let box) = item.content else { return nil }
            parts.append(box.text)
        }
        return parts.joined(separator: "\n")
    }

    /// Never more than 3000 pixels on the longer side.
    /// `sharpness` is pixels per point. With `showsPaper` it stands on a piece of its paper instead of nothing.
    nonisolated static func png(of picture: ItemPicture, sharpness: CGFloat = 3, showsPaper: Bool = false) -> Data? {
        let shown = picture.shownExtent
        let extent = showsPaper ? shown.insetBy(dx: -12, dy: -12) : shown
        guard !extent.isNull, extent.width > 0, extent.height > 0 else { return nil }
        let scale = min(sharpness, 3000 / max(extent.width, extent.height))
        let width = max(1, Int((extent.width * scale).rounded(.up)))
        let height = max(1, Int((extent.height * scale).rounded(.up)))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -extent.minX, y: -extent.minY)
        if showsPaper {
            let paper = picture.paper.background
            context.setFillColor(CGColor(srgbRed: CGFloat(paper.red), green: CGFloat(paper.green),
                                         blue: CGFloat(paper.blue), alpha: 1))
            context.fill(extent)
        }
        picture.draw(in: context, rect: extent, scale: scale)
        return context.makeImage().flatMap { ImageImport.encode($0, as: .png) }
    }
}

extension ItemPicture {
    /// `extent` without what was cropped away.
    var shownExtent: CGRect {
        let renderer = BackdropRenderer()
        let box = items.reduce(CGRect.null) { box, item in
            guard case .image(let image) = item.content, let crop = CropMath.bounds(of: image.crop) else {
                return box.union(renderer.extent(of: item))
            }
            return box.union(CropMath.place(crop, in: item.frame).applying(item.rotationTransform))
        }
        return strokes.reduce(box) { $0.union($1.bounds?.insetBy(dx: -2, dy: -2) ?? .null) }
    }
}
