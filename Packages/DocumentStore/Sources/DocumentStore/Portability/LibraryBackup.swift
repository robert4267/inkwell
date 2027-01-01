import CoreContracts
import CryptoKit
import Foundation

/// Backups of the whole library: one on demand, and a daily one of which the last five stay.
public actor LibraryBackup {
    /// Visible in the Files app.
    public static var defaultFolder: URL { URL.documentsDirectory.appending(path: "Backups", directoryHint: .isDirectory) }
    public static var defaultTemporaryFolder: URL {
        FileManager.default.temporaryDirectory.appending(path: "Backup", directoryHint: .isDirectory)
    }

    private enum Key {
        static let isOff = "backup.isOff"
        static let last = "backup.last"
        static let lastName = "backup.last.name"
        static let problem = "backup.problem"
        static let fingerprint = "backup.fingerprint"
        static let folder = "backup.outside.bookmark"
        static let folderName = "backup.outside.name"
        static let folderPath = "backup.outside.path"
        static let folderFiles = "backup.outside.files"
        static let folderLast = "backup.outside.last"
        static let folderProblem = "backup.outside.problem"
    }

    private static let kept = 5
    /// Stays free after a backup, so that notes can still be saved.
    private static let reserve: Int64 = 500_000_000
    /// The date of a notebook may lag behind its newest change by about half a minute.
    private static let dateLag: TimeInterval = 60

    private let store: NotebookStore
    private let backups: URL
    private let defaults: UserDefaults
    private let temporary: URL
    /// One more file that goes along. It is not part of the library itself.
    private let stickers: URL?
    /// Bytes that are free. Nil when that is not known.
    private let freeSpace: @Sendable () -> Int64?
    private static let stickersName = "stickers.json"
    private var jobs = 0
    private var isRunningDaily = false

    /// `temporary` must not be shared with another `LibraryBackup`. What is found in it is deleted.
    public init(store: NotebookStore, backups: URL, defaults: UserDefaults,
                stickers: URL? = nil, temporary: URL = LibraryBackup.defaultTemporaryFolder) {
        self.init(store: store, backups: backups, defaults: defaults, stickers: stickers, temporary: temporary,
                  freeSpace: { LibraryBackup.freeSpaceNow() })
    }

    /// For tests.
    init(store: NotebookStore, backups: URL, defaults: UserDefaults, stickers: URL? = nil, temporary: URL,
         freeSpace: @escaping @Sendable () -> Int64?) {
        self.freeSpace = freeSpace
        self.stickers = stickers
        self.store = store
        self.backups = backups
        self.defaults = defaults
        self.temporary = temporary
    }

    /// Counts what iPadOS would clear away for something important.
    private static func freeSpaceNow() -> Int64? {
        let values = try? URL.documentsDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let free = values?.volumeAvailableCapacityForImportantUsage, free > 0 else { return nil }
        return free
    }

    // MARK: On demand

    /// The file stays in a temporary place until the next one is made.
    public func makeBackup() async throws -> URL {
        let now = Date()
        let work = try startWork()
        defer { endWork(work) }
        let file = try await write(in: work, date: now)
        let shared = temporary.appending(path: "Share", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: shared)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        // With the time, so that it is never taken for a daily one.
        let url = shared.appending(path: Self.name(now, withTime: true), directoryHint: .notDirectory)
        try FileManager.default.moveItem(at: file, to: url)
        return url
    }

    /// Adds what the backup holds. Nothing is replaced.
    public func restore(from file: URL) async throws -> MergeReport {
        let work = try startWork()
        defer { endWork(work) }
        let library = work.appending(path: "library", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try await BackupFile.unpack(file, into: library)
        var report = try await store.merge(from: library)
        report.stickers = try? Data(contentsOf: library.appending(path: Self.stickersName, directoryHint: .notDirectory))
        return report
    }

    // MARK: Daily

    /// Does nothing when today's backup exists or nothing changed since the last one.
    /// A copy to the outside folder that failed is tried again each time.
    public func backUpIfDue(now: Date) async throws {
        guard isOn, !isRunningDaily else { return }
        isRunningDaily = true
        defer { isRunningDaily = false }

        let name = Self.name(now, withTime: false)
        if !dailyFiles().contains(name) {
            do {
                try await makeDaily(name, now: now)
                defaults.removeObject(forKey: Key.problem)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                defaults.set(error.localizedDescription, forKey: Key.problem)
                // The copy outside of the iPad may still be possible.
                guard error as? BackupError == .noRoom else { throw error }
            }
        }
        try await copyOutside()
    }

    private func makeDaily(_ name: String, now: Date) async throws {
        // Taken first, so that a change made meanwhile counts as new next time.
        let library = try await store.contents().library
        let fingerprint = try self.fingerprint(of: library)
        guard hasChanged(library, fingerprint) else { return }

        let work = try startWork()
        defer { endWork(work) }
        let file = try await write(in: work, date: now)
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: file, to: backups.appending(path: name, directoryHint: .notDirectory))
        defaults.set(now, forKey: Key.last)
        defaults.set(name, forKey: Key.lastName)
        defaults.set(fingerprint, forKey: Key.fingerprint)
        // The new one stays even if the clock was wrong before and older files carry later dates.
        for old in dailyFiles().filter({ $0 != name }).dropLast(Self.kept - 1) {
            try? FileManager.default.removeItem(at: backups.appending(path: old, directoryHint: .notDirectory))
        }
    }

    private func hasChanged(_ library: LibraryContents, _ fingerprint: Data) -> Bool {
        guard let last = defaults.object(forKey: Key.last) as? Date, !dailyFiles().isEmpty,
              defaults.data(forKey: Key.fingerprint) == fingerprint else { return true }
        return library.notebooks.contains { $0.edited > last.addingTimeInterval(-Self.dateLag) }
    }

    private func fingerprint(of library: LibraryContents) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let folders = library.folders.sorted { $0.id.rawValue.uuidString < $1.id.rawValue.uuidString }
        let notebooks = library.notebooks.sorted { $0.id.rawValue.uuidString < $1.id.rawValue.uuidString }
        return Data(SHA256.hash(data: try encoder.encode(folders) + encoder.encode(notebooks)
            + (stickers.flatMap { try? Data(contentsOf: $0) } ?? Data())))
    }

    /// Names of the daily backups on this iPad, oldest first. Other files in the folder are left alone.
    private func dailyFiles() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: backups.path(percentEncoded: false))) ?? []
        return names.filter { $0.wholeMatch(of: #/Inkwell \d{4}-\d{2}-\d{2}\.inkwellbackup/#) != nil }.sorted()
    }

    private static func name(_ date: Date, withTime: Bool) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute], from: date)
        var text = String(format: "Inkwell %04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        if withTime { text += String(format: " %02d.%02d", parts.hour ?? 0, parts.minute ?? 0) }
        return "\(text).\(BackupFile.fileExtension)"
    }

    // MARK: Outside folder

    /// The last one made. A name from a time when the clock was wrong may be higher.
    private var newestDaily: String? {
        let names = dailyFiles()
        guard let last = defaults.string(forKey: Key.lastName), names.contains(last) else { return names.last }
        return last
    }

    private func copyOutside() async throws {
        guard let folder = defaults.data(forKey: Key.folder), let newest = newestDaily,
              defaults.string(forKey: Key.folderLast) != newest else { return }
        let file = backups.appending(path: newest, directoryHint: .notDirectory)
        let known = defaults.stringArray(forKey: Key.folderFiles) ?? []
        do {
            let copy = try await BackupFile.copy(file, toFolder: folder, known: known, keeping: Self.kept)
            // Another folder may have been chosen meanwhile.
            guard defaults.data(forKey: Key.folder) == folder else { return }
            defaults.set(copy.files, forKey: Key.folderFiles)
            defaults.set(newest, forKey: Key.folderLast)
            defaults.removeObject(forKey: Key.folderProblem)
            if let bookmark = copy.bookmark { defaults.set(bookmark, forKey: Key.folder) }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard defaults.data(forKey: Key.folder) == folder else { return }
            defaults.set(error.localizedDescription, forKey: Key.folderProblem)
        }
    }

    /// `folder` comes from a folder picker. Nil stops the copies and leaves those already made alone.
    public func setOutsideFolder(_ folder: URL?) throws {
        guard let folder else {
            for key in [Key.folder, Key.folderName, Key.folderPath, Key.folderFiles, Key.folderLast, Key.folderProblem] {
                defaults.removeObject(forKey: key)
            }
            return
        }
        func slashed(_ path: String) -> String { path.hasSuffix("/") ? path : path + "/" }
        let own = slashed(URL.documentsDirectory.standardizedFileURL.path(percentEncoded: false))
        guard !slashed(folder.standardizedFileURL.path(percentEncoded: false)).hasPrefix(own) else {
            throw BackupError.ownFolder
        }
        let isOpen = folder.startAccessingSecurityScopedResource()
        defer { if isOpen { folder.stopAccessingSecurityScopedResource() } }
        let bookmark = try folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let path = folder.standardizedFileURL.path(percentEncoded: false)
        // Choosing the same folder again keeps track of the copies in it.
        if defaults.string(forKey: Key.folderPath) != path { defaults.removeObject(forKey: Key.folderFiles) }
        let name = (try? folder.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? folder.lastPathComponent
        defaults.set(bookmark, forKey: Key.folder)
        defaults.set(name, forKey: Key.folderName)
        defaults.set(path, forKey: Key.folderPath)
        defaults.removeObject(forKey: Key.folderLast)
        defaults.removeObject(forKey: Key.folderProblem)
    }

    // MARK: Settings

    private var isOn: Bool { !defaults.bool(forKey: Key.isOff) }

    public func setOn(_ on: Bool) { defaults.set(!on, forKey: Key.isOff) }

    public func status() -> BackupStatus {
        BackupStatus(isOn: isOn, last: defaults.object(forKey: Key.last) as? Date,
                     dailyProblem: defaults.string(forKey: Key.problem),
                     outsideFolder: defaults.string(forKey: Key.folderName),
                     outsideProblem: defaults.string(forKey: Key.folderProblem))
    }

    // MARK: Work

    /// A folder for one job, which must end with `endWork`.
    private func startWork() throws -> URL {
        let all = temporary.appending(path: "Work", directoryHint: .isDirectory)
        // Left behind when the app was closed halfway.
        if jobs == 0 { try? FileManager.default.removeItem(at: all) }
        let work = all.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        jobs += 1
        return work
    }

    private func endWork(_ work: URL) {
        jobs -= 1
        try? FileManager.default.removeItem(at: work)
    }

    /// Bytes of all files in a folder. The backup file gets no larger, apart from a few names.
    private static func size(of folder: URL) -> Int64 {
        let files = FileManager.default, root = folder.path(percentEncoded: false)
        let paths = (try? files.subpathsOfDirectory(atPath: root)) ?? []
        return paths.reduce(Int64(0)) { total, path in
            let file = folder.appending(path: path).path(percentEncoded: false)
            let size = (try? files.attributesOfItem(atPath: file))?[.size] as? NSNumber
            return total + (size?.int64Value ?? 0)
        }
    }

    /// Writes and checks a backup inside `work`.
    private func write(in work: URL, date: Date) async throws -> URL {
        let library = work.appending(path: "library", directoryHint: .isDirectory)
        try await store.snapshot(to: library)
        if let stickers, FileManager.default.fileExists(atPath: stickers.path(percentEncoded: false)) {
            try FileManager.default.copyItem(at: stickers, to: library.appending(path: Self.stickersName,
                                                                                 directoryHint: .notDirectory))
        }
        try Task.checkCancellation()
        if let free = freeSpace(), free < Self.size(of: library) + Self.reserve { throw BackupError.noRoom }
        let contents = try await store.contents().library
        let manifest = BackupManifest(format: BackupManifest.currentFormat, date: date,
                                      notebooks: contents.notebooks.count, folders: contents.folders.count)
        let file = work.appending(path: "backup", directoryHint: .notDirectory)
        try await BackupFile.pack(library, manifest: manifest, into: file)
        try Task.checkCancellation()
        return file
    }
}
