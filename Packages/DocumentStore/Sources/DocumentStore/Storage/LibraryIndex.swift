import Foundation
import SQLite3

/// Remembers the small JSON files of the library in one place, so that a start does not have to open hundreds.
/// It only speeds things up: whatever is wrong with it, it starts empty and the files are read again.
struct LibraryIndex {
    struct Entry: Equatable {
        /// Tells whether the file is still the one that was read.
        let stamp: String
        let content: Data
    }

    private static let version: Int32 = 1

    let file: URL

    /// Changes whenever the file is replaced or written to. Nil when it does not exist.
    static func stamp(of file: URL) -> String? {
        var info = stat()
        guard stat(file.path(percentEncoded: false), &info) == 0 else { return nil }
        return "\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)-\(info.st_ino)-\(info.st_size)"
    }

    func entries() -> [String: Entry] { open()?.entries() ?? [:] }

    func update(changed: [String: Entry], removed: [String]) {
        guard !changed.isEmpty || !removed.isEmpty else { return }
        if open()?.update(changed: changed, removed: removed) != true { delete() }
    }

    /// Starts anew when the file cannot be used or has another layout.
    private func open() -> Connection? {
        for _ in 0..<2 {
            if let connection = Connection(file), connection.prepare(version: Self.version),
               connection.entries() != nil { return connection }
            delete()
        }
        return nil
    }

    private func delete() {
        for suffix in ["", "-journal", "-wal", "-shm"] {
            let part = file.deletingLastPathComponent()
                .appending(path: file.lastPathComponent + suffix, directoryHint: .notDirectory)
            try? FileManager.default.removeItem(at: part)
        }
    }
}

private final class Connection {
    private let handle: OpaquePointer

    init?(_ file: URL) {
        var opened: OpaquePointer?
        let result = sqlite3_open_v2(file.path(percentEncoded: false), &opened,
                                     SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard result == SQLITE_OK, let connection = opened else {
            sqlite3_close(opened)
            return nil
        }
        handle = connection
    }

    deinit { sqlite3_close(handle) }

    func prepare(version: Int32) -> Bool {
        var found: Int32 = 0
        guard let statement = compile("PRAGMA user_version") else { return false }
        if sqlite3_step(statement) == SQLITE_ROW { found = sqlite3_column_int(statement, 0) }
        guard sqlite3_finalize(statement) == SQLITE_OK else { return false }
        if found == version { return true }
        return found == 0 && run("""
            BEGIN IMMEDIATE;
            CREATE TABLE files(name TEXT PRIMARY KEY, stamp TEXT NOT NULL, checksum INTEGER NOT NULL, content BLOB NOT NULL);
            PRAGMA user_version = \(version);
            COMMIT;
            """)
    }

    /// Nil when anything cannot be read.
    func entries() -> [String: LibraryIndex.Entry]? {
        guard let statement = compile("SELECT name, stamp, checksum, content FROM files") else { return nil }
        defer { sqlite3_finalize(statement) }
        var entries: [String: LibraryIndex.Entry] = [:]
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_DONE:
                return entries
            case SQLITE_ROW:
                guard let name = sqlite3_column_text(statement, 0), let stamp = sqlite3_column_text(statement, 1),
                      let bytes = sqlite3_column_blob(statement, 3) else { return nil }
                let content = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 3)))
                guard sqlite3_column_int64(statement, 2) == Self.checksum(content) else { return nil }
                entries[String(cString: name)] = LibraryIndex.Entry(stamp: String(cString: stamp), content: content)
            default:
                return nil
            }
        }
    }

    func update(changed: [String: LibraryIndex.Entry], removed: [String]) -> Bool {
        guard run("BEGIN IMMEDIATE") else { return false }
        let isDone = changed.allSatisfy { insert($0.key, $0.value) } && removed.allSatisfy(remove)
        return run(isDone ? "COMMIT" : "ROLLBACK") && isDone
    }

    private func insert(_ name: String, _ entry: LibraryIndex.Entry) -> Bool {
        execute("INSERT OR REPLACE INTO files(name, stamp, checksum, content) VALUES(?, ?, ?, ?)") { statement in
            bind(name, to: 1, of: statement)
            bind(entry.stamp, to: 2, of: statement)
            sqlite3_bind_int64(statement, 3, Self.checksum(entry.content))
            _ = entry.content.withUnsafeBytes {
                sqlite3_bind_blob(statement, 4, $0.baseAddress, Int32($0.count), Self.copies)
            }
        }
    }

    private func remove(_ name: String) -> Bool {
        execute("DELETE FROM files WHERE name = ?") { bind(name, to: 1, of: $0) }
    }

    private static func checksum(_ content: Data) -> Int64 { Int64(PageChecksum.of([UInt8](content)[...])) }

    /// Tells SQLite to copy a bound value at once.
    private static var copies: sqlite3_destructor_type { unsafeBitCast(-1, to: sqlite3_destructor_type.self) }

    private func bind(_ text: String, to index: Int32, of statement: OpaquePointer) {
        sqlite3_bind_text(statement, index, text, -1, Self.copies)
    }

    private func compile(_ sql: String) -> OpaquePointer? {
        var statement: OpaquePointer?
        return sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK ? statement : nil
    }

    private func execute(_ sql: String, _ bind: (OpaquePointer) -> Void) -> Bool {
        guard let statement = compile(sql) else { return false }
        defer { sqlite3_finalize(statement) }
        bind(statement)
        return sqlite3_step(statement) == SQLITE_DONE
    }

    private func run(_ sql: String) -> Bool { sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK }
}
