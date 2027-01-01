import Foundation

/// Makes and opens backup files: a ZIP file of the library folder, with a manifest.
/// These functions are not tied to an actor, so the settings stay responsive while they work.
enum BackupFile {
    static let fileExtension = "inkwellbackup"
    private static let library = "library"

    /// Packs `folder` and reads the finished file once in full. What is left at `file` after an error is of no use.
    static func pack(_ folder: URL, manifest: BackupManifest, into file: URL) async throws {
        let files = FileManager.default
        let root = folder.path(percentEncoded: false)
        let paths = try files.subpathsOfDirectory(atPath: root).sorted()
        let writer = try ZipWriter(url: file)
        try writer.add(BackupManifest.fileName, data: try JSONEncoder().encode(manifest))
        try writer.addFolder(library)
        for path in paths {
            try Task.checkCancellation()
            let url = folder.appending(path: path, directoryHint: .notDirectory)
            let kind = try files.attributesOfItem(atPath: url.path(percentEncoded: false))[.type] as? FileAttributeType
            if kind == .typeDirectory {
                try writer.addFolder("\(library)/\(path)")
            } else if kind == .typeRegular {
                try writer.add("\(library)/\(path)", from: url)
            } else {
                throw ZipError.suspicious
            }
        }
        try writer.finish()
        try verify(file, count: paths.count + 2)
    }

    private static func verify(_ file: URL, count: Int) throws {
        let reader = try ZipReader(url: file)
        guard reader.entries.count == count else { throw ZipError.damaged }
        _ = try manifest(in: reader)
        for entry in reader.entries where !entry.isDirectory { try reader.read(entry) { _ in } }
    }

    private static func manifest(in reader: ZipReader) throws -> BackupManifest {
        /// Newer formats may look different otherwise.
        struct Format: Decodable { let format: Int }
        guard let entry = reader.entry(BackupManifest.fileName) else { throw BackupError.notABackup }
        let data = try reader.data(entry, limit: 1 << 20)
        guard let format = try? JSONDecoder().decode(Format.self, from: data).format else { throw BackupError.notABackup }
        guard format <= BackupManifest.currentFormat else { throw BackupError.tooNew }
        guard format > 0, let manifest = try? JSONDecoder().decode(BackupManifest.self, from: data)
        else { throw BackupError.notABackup }
        return manifest
    }

    /// Unpacks the library folder of a backup into `folder`, which must exist and be empty.
    /// `file` may come from a file picker and may still have to be downloaded.
    static func unpack(_ file: URL, into folder: URL) async throws {
        let isOpen = file.startAccessingSecurityScopedResource()
        defer { if isOpen { file.stopAccessingSecurityScopedResource() } }
        try FileAccess.reading(file) { url in
            let reader = try ZipReader(url: url)
            _ = try manifest(in: reader)
            guard reader.entry("\(library)/") != nil else { throw BackupError.notABackup }
            try reader.extract(folder: library, to: folder)
        }
    }

    // MARK: Folder outside the app

    struct OutsideCopy: Sendable {
        /// Names of the copies this app made there and that still exist, oldest first.
        let files: [String]
        /// Replaces the old bookmark when that was out of date.
        let bookmark: Data?
    }

    /// Copies `file` into the folder and removes the oldest copies beyond `keeping`.
    /// Only files named in `known` are ever replaced or deleted. All others belong to someone else.
    static func copy(_ file: URL, toFolder bookmark: Data, known: [String], keeping: Int) async throws -> OutsideCopy {
        var isStale = false
        guard let folder = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil,
                                    bookmarkDataIsStale: &isStale) else { throw BackupError.folderMissing }
        let isOpen = folder.startAccessingSecurityScopedResource()
        defer { if isOpen { folder.stopAccessingSecurityScopedResource() } }
        // A bookmark follows its folder into the trash.
        guard isDirectory(folder), !folder.pathComponents.contains(".Trash") else { throw BackupError.folderMissing }
        var renewed: Data?
        if isStale { renewed = try? folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) }

        let name = freeName(for: file, in: folder, known: known)
        let target = folder.appending(path: name, directoryHint: .notDirectory)
        try FileAccess.replacing(target) { url in
            // The same name each time, so that what an interrupted copy left behind is overwritten.
            let partial = url.deletingLastPathComponent().appending(path: ".inkwell-copy.partial", directoryHint: .notDirectory)
            do {
                try copyAndCompare(file, to: partial)
                if exists(url) { try FileManager.default.removeItem(at: url) }
                try FileManager.default.moveItem(at: partial, to: url)
            } catch {
                try? FileManager.default.removeItem(at: partial)
                throw error
            }
        }

        var files = known.filter { $0 != name && exists(folder.appending(path: $0, directoryHint: .notDirectory)) } + [name]
        for old in files.dropLast(keeping) {
            // One that cannot be deleted now is tried again after the next copy.
            let isGone: Void? = try? FileAccess.deleting(folder.appending(path: old, directoryHint: .notDirectory)) {
                try FileManager.default.removeItem(at: $0)
            }
            if isGone != nil { files.removeAll { $0 == old } }
        }
        return OutsideCopy(files: files, bookmark: renewed)
    }

    private static func freeName(for file: URL, in folder: URL, known: [String]) -> String {
        let stem = file.deletingPathExtension().lastPathComponent
        var name = file.lastPathComponent
        var number = 2
        while !known.contains(name), exists(folder.appending(path: name, directoryHint: .notDirectory)) {
            name = "\(stem) (\(number)).\(fileExtension)"
            number += 1
        }
        return name
    }

    private static func copyAndCompare(_ file: URL, to copy: URL) throws {
        try Data().write(to: copy)
        let target = try FileHandle(forWritingTo: copy)
        defer { try? target.close() }
        let original = try checksum(of: file) { try target.write(contentsOf: $0) }
        try target.synchronize()
        guard try checksum(of: copy, each: { _ in }) == original else { throw ZipError.damaged }
    }

    private static func checksum(of file: URL, each: (Data) throws -> Void) throws -> UInt32 {
        let source = try FileHandle(forReadingFrom: file)
        defer { try? source.close() }
        var checksum = ZipChecksum()
        var isDone = false
        while !isDone {
            try Task.checkCancellation()
            try autoreleasepool {
                let piece = try source.read(upToCount: StreamCodec.pieceSize) ?? Data()
                isDone = piece.isEmpty
                checksum.add(piece)
                try each(piece)
            }
        }
        return checksum.value
    }

    static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }

    private static func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory)
            && isDirectory.boolValue
    }
}

/// File coordination, so that iCloud Drive and other apps do not interfere halfway.
public enum FileAccess {
    private enum Purpose { case read, replace, delete }

    /// Waits until the file is there in full, so keep it off the main thread.
    public static func reading<Value>(_ url: URL, _ work: (URL) throws -> Value) throws -> Value {
        try coordinate(url, for: .read, work)
    }

    static func replacing<Value>(_ url: URL, _ work: (URL) throws -> Value) throws -> Value {
        try coordinate(url, for: .replace, work)
    }

    static func deleting<Value>(_ url: URL, _ work: (URL) throws -> Value) throws -> Value {
        try coordinate(url, for: .delete, work)
    }

    private static func coordinate<Value>(_ url: URL, for purpose: Purpose, _ work: (URL) throws -> Value) throws -> Value {
        let coordinator = NSFileCoordinator()
        var failure: NSError?
        var result: Result<Value, any Error>?
        func access(_ url: URL) { result = Result { try work(url) } }
        switch purpose {
        case .read: coordinator.coordinate(readingItemAt: url, options: [], error: &failure, byAccessor: access)
        case .replace: coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &failure, byAccessor: access)
        case .delete: coordinator.coordinate(writingItemAt: url, options: .forDeleting, error: &failure, byAccessor: access)
        }
        if let failure { throw failure }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }
}
