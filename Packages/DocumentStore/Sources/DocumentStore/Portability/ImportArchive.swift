import Foundation

/// A ZIP file, which may be a GoodNotes file under another name or hold several files to import.
public enum ImportArchive {
    public enum Content: Sendable {
        case goodNotes
        /// Unpacked. Empty when nothing in the archive can be imported.
        case files([URL])
    }

    private static let extensions: Set<String> = ["pdf", "goodnotes", "png", "jpg", "jpeg", "heic", "heif", "gif", "tif", "tiff", "webp"]

    /// Unpacks into `folder`, which must exist. Folders in the archive are not kept.
    public static func open(_ file: URL, into folder: URL) async throws -> Content {
        let reader = try ZipReader(url: file)
        let files = reader.entries.filter { !$0.isDirectory }
        let names = files.map { $0.name.split(separator: "/").last.map(String.init) ?? "" }
        if names.contains("index.notes.pb") || names.contains("index.events.pb") { return .goodNotes }

        var found: [(entry: ZipReader.Entry, name: String)] = []
        for (entry, name) in zip(files, names) {
            // Macs add hidden files beside the real ones.
            guard !name.hasPrefix("."), !entry.name.hasPrefix("__MACOSX/"),
                  extensions.contains((name as NSString).pathExtension.lowercased()) else { continue }
            _ = try ZipReader.components(of: entry.name)
            found.append((entry, name))
        }
        var urls: [URL] = []
        for (entry, name) in found {
            try ZipReader.checkSpace(for: entry.size, at: folder)
            // Files from different folders may have the same name.
            let place = folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            let url = place.appending(path: name, directoryHint: .notDirectory)
            try reader.extract(entry, to: url)
            urls.append(url)
        }
        return .files(urls)
    }
}
