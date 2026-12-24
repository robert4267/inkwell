import CoreContracts
import CoreGraphics
import Foundation
import ImageIO

/// The PDFs and images of a GoodNotes file. They are unpacked to a temporary folder and read from there when needed,
/// so a notebook with hundreds of scanned pages does not have to fit in memory. The data stays valid after the
/// folder is deleted.
final class GoodNotesAssets {
    private enum Source {
        case image(PageAsset)
        case pdf(CGPDFDocument, URL)
    }

    private struct PageKey: Hashable {
        let id: String
        let page: Int
    }

    private let reader: ZipReader
    private let root: String
    private let paths: [String: String]
    private let folder: URL
    /// Nil inside for those that cannot be read.
    private var sources: [String: Source?] = [:]
    /// Pages with the same paper share one asset.
    private var pages: [PageKey: PageAsset] = [:]
    private var count = 0

    /// `root` is the folder within the archive, with a "/" at the end, or empty.
    init(reader: ZipReader, root: String, paths: [String: String], folder: URL) {
        self.reader = reader
        self.root = root
        self.paths = paths
        self.folder = folder
    }

    /// An image, or one page of a PDF. `page` counts from 1. Nil when it is missing or unreadable.
    func asset(_ id: String, page: Int = 1) throws -> PageAsset? {
        let key = PageKey(id: id, page: page)
        if let known = pages[key] { return known }
        let asset: PageAsset?
        switch try source(id) {
        case nil: return nil
        case .image(let image): asset = image
        case .pdf(let document, let url):
            if document.numberOfPages == 1 {
                asset = page == 1 ? PageAsset(kind: .pdf, data: try Self.map(url)) : nil
            } else {
                asset = try split(document, page: page)
            }
        }
        if let asset { pages[key] = asset }
        return asset
    }

    private func source(_ id: String) throws -> Source? {
        if let known = sources[id] { return known }
        let found: Source?
        do {
            found = try load(id)
        } catch is CancellationError {
            throw CancellationError()
        } catch ZipError.noSpace {
            throw ZipError.noSpace
        } catch {
            found = nil
        }
        sources[id] = .some(found)
        return found
    }

    private func load(_ id: String) throws -> Source? {
        guard let entry = reader.entry(root + (paths[id] ?? "attachments/\(id)")), !entry.isDirectory, entry.size > 0
        else { return nil }
        try ZipReader.checkSpace(for: entry.size, at: folder)
        let url = nextFile()
        try reader.extract(entry, to: url)
        if let document = CGPDFDocument(url as CFURL) {
            return document.isUnlocked && document.numberOfPages > 0 ? .pdf(document, url) : nil
        }
        let asset = PageAsset(kind: .image, data: try Self.map(url))
        return AssetDrawing.naturalSize(of: asset) == nil ? nil : .image(asset)
    }

    /// Writes one page into a PDF of its own. Text and lines stay sharp.
    private func split(_ document: CGPDFDocument, page number: Int) throws -> PageAsset? {
        guard let page = document.page(at: number) else { return nil }
        let crop = page.getBoxRect(.cropBox)
        guard crop.width > 0, crop.height > 0 else { return nil }
        let isSideways = page.rotationAngle % 180 != 0
        var box = CGRect(x: 0, y: 0, width: isSideways ? crop.height : crop.width,
                         height: isSideways ? crop.width : crop.height)
        try ZipReader.checkSpace(for: 0, at: folder)
        let url = nextFile()
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { return nil }
        context.beginPDFPage(nil)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: box, rotate: 0, preserveAspectRatio: true))
        context.clip(to: crop)
        context.drawPDFPage(page)
        context.endPDFPage()
        context.closePDF()
        let asset = PageAsset(kind: .pdf, data: try Self.map(url))
        return AssetDrawing.naturalSize(of: asset) == nil ? nil : asset
    }

    private func nextFile() -> URL {
        count += 1
        return folder.appending(path: "\(count)", directoryHint: .notDirectory)
    }

    private static func map(_ url: URL) throws -> Data { try Data(contentsOf: url, options: .alwaysMapped) }

    /// Whether most of the asset is dark, seen on white paper.
    static func isDark(_ asset: PageAsset) -> Bool {
        let side = 32
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return false }
        let frame = CGRect(x: 0, y: 0, width: side, height: side)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(frame)
        AssetDrawing.draw(asset, in: frame, scale: 1, context: context)
        guard let data = context.data else { return false }
        let dark = UnsafeRawBufferPointer(start: data, count: side * side).count(where: { $0 < 102 })
        return dark > side * side / 2
    }
}
