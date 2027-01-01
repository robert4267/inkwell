import CoreContracts
import DocumentStore
import Foundation
import InkEngine
import PDFEngine

/// Turns pages into files for other apps. Works away from the main thread, one page at a time.
struct ShareExport: Sendable {
    enum Format: String, CaseIterable, Identifiable, Sendable {
        case pdf = "PDF", pictures = "Pictures"
        var id: String { rawValue }
    }

    struct Page: Sendable {
        let id: PageID
        /// From 1, as the user counts.
        let number: Int
    }

    struct Result: Sendable {
        /// All in a folder of their own.
        let folder: URL
        let files: [URL]
        /// Numbers of the pages that could not be read.
        let missing: [Int]
    }

    /// Pixels per page point: about 216 dpi, 1800 by 2500 for A4.
    private static let pictureScale: CGFloat = 3

    let title: String
    let pages: [Page]
    let format: Format
    let session: any NotebookSession

    /// `progress` gets how many pages are done. Leaves no files behind when it fails or is stopped.
    func run(progress: @escaping @Sendable (Int) -> Void) async throws -> Result {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Shared").appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            switch format {
            case .pdf: return try writePDF(in: folder, progress: progress)
            case .pictures: return try await writePictures(in: folder, progress: progress)
            }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    private func writePDF(in folder: URL, progress: (Int) -> Void) throws -> Result {
        let file = folder.appending(path: Self.fileName(title)).appendingPathExtension("pdf")
        let missing = try PDFExporter(shaper: StrokeShaper(), backdrop: BackdropRenderer())
            .write(count: pages.count, title: title, to: file, reading: { try session.page(pages[$0].id) },
                   progress: progress)
        return Result(folder: folder, files: [file], missing: missing.map { pages[$0].number })
    }

    private func writePictures(in folder: URL, progress: @Sendable (Int) -> Void) async throws -> Result {
        let thumbnailer = InkThumbnailer(shaper: StrokeShaper(), backdrop: BackdropRenderer())
        var files: [URL] = [], missing: [Int] = []
        for (i, page) in pages.enumerated() {
            try Task.checkCancellation()
            if let content = try? session.page(page.id) {
                let side = Int((max(content.size.width, content.size.height) * Self.pictureScale).rounded())
                let snapshot = try await thumbnailer.thumbnail(of: content, maxPixelSize: side)
                guard let data = snapshot.makeImage().flatMap({ ImageImport.encode($0, as: .png) })
                else { throw PDFExportError.cannotWrite }
                let name = pages.count == 1 ? Self.fileName(title) : "\(Self.fileName(title)) \(page.number)"
                let file = folder.appending(path: name).appendingPathExtension("png")
                try data.write(to: file)
                files.append(file)
            } else {
                missing.append(page.number)
            }
            progress(i + 1)
        }
        guard !files.isEmpty else { throw PDFExportError.nothingToRead }
        return Result(folder: folder, files: files, missing: missing)
    }

    /// The title without what a file name cannot hold.
    static func fileName(_ title: String) -> String {
        let kept = title.components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.newlines).union(.controlCharacters))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
        return kept.isEmpty ? "Notebook" : String(kept.prefix(60))
    }
}
