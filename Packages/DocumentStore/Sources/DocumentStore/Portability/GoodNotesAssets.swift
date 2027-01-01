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
        case pdf(PageAsset, pages: Int)
    }

    private let reader: ZipReader
    private let root: String
    private let paths: [String: String]
    private let folder: URL
    /// Nil inside for those that cannot be read.
    private var sources: [String: Source?] = [:]
    private var count = 0

    /// `root` is the folder within the archive, with a "/" at the end, or empty.
    init(reader: ZipReader, root: String, paths: [String: String], folder: URL) {
        self.reader = reader
        self.root = root
        self.paths = paths
        self.folder = folder
    }

    /// An image or a PDF. All pages of a PDF share one asset. Nil when it is unreadable or has no such page, from 1.
    func asset(_ id: String, page: Int = 1) throws -> PageAsset? {
        switch try source(id) {
        case nil: return nil
        case .image(let image): return image
        case .pdf(let document, let count): return (1...count).contains(page) ? document : nil
        }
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
            guard document.isUnlocked, document.numberOfPages > 0 else { return nil }
            return .pdf(PageAsset(kind: .pdf, data: try Self.map(url)), pages: document.numberOfPages)
        }
        let asset = PageAsset(kind: .image, data: try Self.map(url))
        return AssetDrawing.naturalSize(of: asset) == nil ? nil : .image(asset)
    }

    private func nextFile() -> URL {
        count += 1
        return folder.appending(path: "\(count)", directoryHint: .notDirectory)
    }

    private static func map(_ url: URL) throws -> Data { try Data(contentsOf: url, options: .alwaysMapped) }

    /// Whether most of the asset is dark, seen on white paper.
    static func isDark(_ asset: PageAsset, page: Int = 1) -> Bool {
        let side = 32
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return false }
        let frame = CGRect(x: 0, y: 0, width: side, height: side)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(frame)
        AssetDrawing.draw(asset, page: page, in: frame, scale: 1, context: context)
        guard let data = context.data else { return false }
        let dark = UnsafeRawBufferPointer(start: data, count: side * side).count(where: { $0 < 102 })
        return dark > side * side / 2
    }
}
