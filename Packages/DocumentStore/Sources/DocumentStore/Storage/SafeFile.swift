import Darwin
import Foundation

/// The moments at which a crash could leave files half done. Tests look at the disk at each of them.
enum SaveStep: CaseIterable, Sendable {
    case logged, temporaryWritten, temporarySynced, verified, renamed, folderSynced, logRemoved
}

typealias SaveHook = @Sendable (SaveStep) -> Void

/// File changes that leave either the old or the new content behind, never something in between.
enum SafeFile {
    static let temporaryExtension = "tmp"

    /// The temporary file must be on the same volume. It lies beside the file unless another place is given.
    static func write(_ data: Data, to url: URL, temporary: URL? = nil, syncsFolder: Bool = true,
                      hook: SaveHook? = nil) throws {
        let draft = temporary ?? url.appendingPathExtension(temporaryExtension)
        do {
            try fill(draft, with: data, flags: O_WRONLY | O_CREAT | O_TRUNC, syncs: true, hook: hook)
            guard try Data(contentsOf: draft, options: .alwaysMapped) == data else { throw StorageError.cannotWrite }
            hook?(.verified)
            guard Darwin.rename(draft.systemPath, url.systemPath) == 0 else { throw StorageError.fromSystem() }
        } catch {
            Darwin.unlink(draft.systemPath)
            throw error
        }
        hook?(.renamed)
        guard syncsFolder else { return }
        syncFolder(url.deletingLastPathComponent())
        hook?(.folderSynced)
    }

    /// Starts the file anew, or adds to the end of one that exists. On disk for good after `sync`.
    static func append(_ data: Data, to url: URL, startingAnew: Bool) throws {
        try fill(url, with: data, flags: startingAnew ? O_WRONLY | O_CREAT | O_TRUNC : O_WRONLY | O_APPEND, syncs: false)
    }

    /// Nil when there is no such file.
    static func read(_ url: URL) throws -> [UInt8]? {
        do {
            return Array(try Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    static func exists(_ url: URL) -> Bool { Darwin.access(url.systemPath, F_OK) == 0 }

    /// Does nothing when there is no such file.
    static func remove(_ url: URL) throws {
        if Darwin.unlink(url.systemPath) != 0, errno != ENOENT { throw StorageError.fromSystem() }
    }

    static func sync(_ url: URL) throws {
        let file = Darwin.open(url.systemPath, O_RDONLY)
        guard file >= 0 else { throw StorageError.fromSystem() }
        defer { Darwin.close(file) }
        guard fsync(file) == 0 else { throw StorageError.fromSystem() }
    }

    /// Makes new names in the folder last, and empties the write cache of the drive.
    /// By then the content is complete, so a failure here is no reason to report one.
    static func syncFolder(_ url: URL) {
        let folder = Darwin.open(url.systemPath, O_RDONLY)
        guard folder >= 0 else { return }
        defer { Darwin.close(folder) }
        if fcntl(folder, F_FULLFSYNC) != 0 { fsync(folder) }
    }

    /// Saving also has to work right after the iPad locks. New files take this over from their folder.
    static func createFolder(_ url: URL) throws {
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
    }

    private static func fill(_ url: URL, with data: Data, flags: Int32, syncs: Bool, hook: SaveHook? = nil) throws {
        let file = Darwin.open(url.systemPath, flags, 0o644)
        guard file >= 0 else { throw StorageError.fromSystem() }
        defer { Darwin.close(file) }
        try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var rest = bytes[...]
            while !rest.isEmpty {
                let part = UnsafeRawBufferPointer(rebasing: rest.prefix(1 << 20))
                let count = Darwin.write(file, part.baseAddress, part.count)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw StorageError.fromSystem() }
                rest = rest.dropFirst(count)
            }
        }
        hook?(.temporaryWritten)
        guard syncs else { return }
        guard fsync(file) == 0 else { throw StorageError.fromSystem() }
        hook?(.temporarySynced)
    }
}

extension URL {
    /// Without a slash at the end, which system calls would take for a folder.
    fileprivate var systemPath: String {
        let path = path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}
