import CoreContracts
import CoreGraphics
import Foundation

/// What came out of another app's file.
public struct ImportedNotebook: Sendable {
    public var title: String
    /// Never empty.
    public var pages: [PageDocument]
    /// What could not be read, in full sentences for the user.
    public var notes: [String]

    public init(title: String, pages: [PageDocument], notes: [String]) {
        self.title = title
        self.pages = pages
        self.notes = notes
    }

    /// What came over, in one sentence for the user.
    public var summary: String {
        var strokes = 0, pictures = 0, texts = 0, shapes = 0, stickyNotes = 0
        for page in pages {
            strokes += page.strokes.count
            for item in page.items {
                switch item.content {
                case .image: pictures += 1
                case .text: texts += 1
                case .shape: shapes += 1
                case .stickyNote: stickyNotes += 1
                }
            }
        }
        func count(_ number: Int, _ one: String, _ many: String) -> String? {
            number == 0 ? nil : "\(number) \(number == 1 ? one : many)"
        }
        let parts = [
            count(pages.count, "page", "pages"), count(strokes, "pen stroke", "pen strokes"),
            count(pictures, "picture", "pictures"), count(texts, "text box", "text boxes"),
            count(shapes, "shape", "shapes"), count(stickyNotes, "sticky note", "sticky notes"),
        ].compactMap { $0 }
        let list = parts.count < 2 ? parts.joined() : parts.dropLast().joined(separator: ", ") + " and " + (parts.last ?? "")
        return "Brought in: \(list)."
    }
}

enum GoodNotesError: LocalizedError {
    case noPages

    var errorDescription: String? { "No pages could be found in this file. It may come from an old version of GoodNotes." }
}

/// Brings in `.goodnotes` files as far as their unpublished format is known.
/// What is not understood is counted and named in `notes`, never guessed.
public enum GoodNotesImporter {
    /// Limits for the parts that are read into memory as a whole.
    private static let largestIndex = 128 << 20
    private static let largestPage = 128 << 20

    /// `file` may come from a file picker and may still have to be downloaded.
    /// `progress` hears how many pages are done, and of how many.
    public static func read(_ file: URL, progress: (@Sendable (Int, Int) -> Void)? = nil) async throws -> ImportedNotebook {
        let isOpen = file.startAccessingSecurityScopedResource()
        defer { if isOpen { file.stopAccessingSecurityScopedResource() } }
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "GoodNotes-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let name = file.deletingPathExtension().lastPathComponent
        return try FileAccess.reading(file) { try read(ZipReader(url: $0), name: name, folder: folder, progress: progress) }
    }

    private static func read(_ reader: ZipReader, name: String, folder: URL,
                             progress: (@Sendable (Int, Int) -> Void)?) throws -> ImportedNotebook {
        let root = try Self.root(of: reader)
        func content(_ file: String) throws -> Data? {
            guard let entry = reader.entry(root + file) else { return nil }
            return try reader.data(entry, limit: largestIndex)
        }
        let index = GoodNotesIndex(notes: try content("index.notes.pb"), attachments: try content("index.attachments.pb"),
                                   events: try content("index.events.pb"))
        guard !index.pages.isEmpty else { throw GoodNotesError.noPages }

        let assets = GoodNotesAssets(reader: reader, root: root, paths: index.attachments, folder: folder)
        var losses = GoodNotesLosses()
        var pages: [PageDocument] = []
        for page in index.pages {
            try Task.checkCancellation()
            pages.append(try autoreleasepool {
                try document(page, reader: reader, root: root, assets: assets, losses: &losses)
            })
            progress?(pages.count, index.pages.count)
        }

        var notes = losses.notes
        if !index.isComplete { notes.insert("Part of the file is damaged, so pages may be missing.", at: 0) }
        if !index.isOrderKnown { notes.append("The file does not say where every page belongs, so the order may differ.") }
        if index.hasMarks { notes.append("Bookmarks and the outline were left out.") }
        if index.hasAudio { notes.append("Sound recordings were left out.") }
        let title = index.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return ImportedNotebook(title: title.isEmpty ? name : title, pages: pages, notes: notes)
    }

    /// A file that was unpacked and packed again may hold everything one folder deeper.
    private static func root(of reader: ZipReader) throws -> String {
        let places = reader.entries.compactMap { entry -> String? in
            for file in ["index.notes.pb", "index.events.pb"] where entry.name == file || entry.name.hasSuffix("/\(file)") {
                return String(entry.name.dropLast(file.count))
            }
            return nil
        }
        guard let root = places.min(by: { $0.count < $1.count }) else { throw GoodNotesError.noPages }
        return root
    }

    private static func document(_ page: GoodNotesIndex.Page, reader: ZipReader, root: String, assets: GoodNotesAssets,
                                 losses: inout GoodNotesLosses) throws -> PageDocument {
        if page.isTurned { losses.turnedPages += 1 }
        var paper = Paper()
        var paperSize: CGSize?
        let number = max(page.backgroundPage, 1)
        if let id = page.background, let asset = try assets.asset(id, page: number) {
            // Dark paper decides how white and black ink are drawn.
            paper = Paper(color: GoodNotesAssets.isDark(asset, page: number) ? .dark : .white,
                          template: PaperTemplate(kind: .imported, asset: asset, assetPage: asset.kind == .pdf ? number : nil))
            if asset.kind == .pdf { paperSize = AssetDrawing.naturalSize(of: asset, page: number) }
        } else {
            losses.papers += 1
        }

        let scale = CGFloat(GoodNotesInk.scale)
        let size = page.size.map { CGSize(width: $0.width * scale, height: $0.height * scale) }
        let sound = [size, paperSize].compactMap { $0 }.first(where: isSound) ?? PageSize.standard.portrait

        var content: GoodNotesPage?
        if let path = page.notes {
            do {
                guard let entry = reader.entry(root + path) else { throw ZipError.damaged }
                content = try GoodNotesPage(try reader.data(entry, limit: largestPage), assets: assets, losses: &losses)
            } catch is CancellationError {
                throw CancellationError()
            } catch ZipError.noSpace {
                throw ZipError.noSpace
            } catch {
                losses.damagedPages += 1
            }
        }
        return PageDocument(size: sound, paper: paper, items: content?.items ?? [], strokes: content?.strokes ?? [])
    }

    private static func isSound(_ size: CGSize) -> Bool {
        min(size.width, size.height) >= 20 && max(size.width, size.height) <= 15_000
    }
}
