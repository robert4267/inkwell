import Compression
import Foundation

/// Reads a ZIP file from any source. Everything it claims is checked, and damage throws.
final class ZipReader {
    struct Entry {
        let name: String
        let isDirectory: Bool
        let size: UInt64
        fileprivate let rawName: [UInt8]
        fileprivate let flags: UInt16
        fileprivate let method: UInt16
        fileprivate let checksum: UInt32
        fileprivate let packed: UInt64
        fileprivate let offset: UInt64
        /// Regular files and folders only, not links or devices.
        fileprivate let isPlain: Bool
    }

    /// Room that stays free after unpacking.
    private static let spareSpace: UInt64 = 64 << 20
    /// The list of files is held in memory. This is enough for several hundred thousand of them.
    private static let largestDirectory: UInt64 = 64 << 20
    /// Deflate cannot shrink data further than this.
    private static let bestRatio: UInt64 = 1032

    let entries: [Entry]
    private let places: [String: Int]
    private let file: FileHandle
    /// Where the files end and the list of them begins.
    private let directoryStart: UInt64

    init(url: URL) throws {
        file = try FileHandle(forReadingFrom: url)
        let length = try file.seekToEnd()
        let directory = try Self.findDirectory(in: file, length: length)
        directoryStart = directory.start
        guard directory.size <= Self.largestDirectory, directory.count <= directory.size / 46 else { throw ZipError.damaged }

        var cursor = ZipCursor(try Self.read(file, at: directory.start, count: Int(directory.size)))
        var entries: [Entry] = []
        for _ in 0..<directory.count { entries.append(try Self.readEntry(&cursor)) }
        guard cursor.remaining == 0, Set(entries.map(\.name)).count == entries.count else { throw ZipError.damaged }

        // Files that share bytes are a trick to make a small archive unpack to a huge size.
        var free: UInt64 = 0
        for entry in entries.sorted(by: { $0.offset < $1.offset }) {
            let header = UInt64(ZipFormat.localHeaderSize + entry.rawName.count)
            guard entry.offset >= free, entry.offset <= directory.start,
                  directory.start - entry.offset >= header,
                  directory.start - entry.offset - header >= entry.packed else { throw ZipError.damaged }
            free = entry.offset + header + entry.packed
        }
        self.entries = entries
        places = Dictionary(uniqueKeysWithValues: entries.enumerated().map { ($1.name, $0) })
    }

    deinit { try? file.close() }

    func entry(_ name: String) -> Entry? { places[name].map { entries[$0] } }

    // MARK: Content

    /// Hands on the content in pieces. The checksum is known only at the end, so trust nothing until this returns.
    func read(_ entry: Entry, output: (Data) throws -> Void) throws {
        // Bits 0, 6 and 13 stand for encryption.
        guard entry.flags & 0x2041 == 0, entry.method == ZipFormat.stored || entry.method == ZipFormat.deflated
        else { throw ZipError.unsupported }
        try file.seek(toOffset: try contentStart(of: entry))
        let codec = try entry.method == ZipFormat.deflated ? StreamCodec(.unpack, COMPRESSION_ZLIB) : nil
        var left = entry.packed
        var size: UInt64 = 0
        var checksum = ZipChecksum()
        func accept(_ piece: Data) throws {
            size += UInt64(piece.count)
            guard size <= entry.size else { throw ZipError.damaged }
            checksum.add(piece)
            try output(piece)
        }
        repeat {
            try Task.checkCancellation()
            try autoreleasepool {
                let wanted = Int(min(left, UInt64(StreamCodec.pieceSize)))
                let piece = wanted == 0 ? Data() : (try file.read(upToCount: wanted) ?? Data())
                guard piece.count == wanted else { throw ZipError.damaged }
                left -= UInt64(wanted)
                if let codec {
                    do {
                        try codec.process(piece, isLast: left == 0, output: accept)
                    } catch is StreamCodec.Failure {
                        throw ZipError.damaged
                    }
                } else {
                    try accept(piece)
                }
            }
        } while left > 0 && codec?.isFinished != true
        guard size == entry.size, checksum.value == entry.checksum, codec?.isFinished ?? true else { throw ZipError.damaged }
    }

    /// Every file is described twice. Both must agree.
    private func contentStart(of entry: Entry) throws -> UInt64 {
        var header = ZipCursor(try Self.read(file, at: entry.offset, count: ZipFormat.localHeaderSize))
        guard try header.number(UInt32.self) == ZipFormat.localHeader else { throw ZipError.damaged }
        try header.skip(4)
        guard try header.number(UInt16.self) == entry.method else { throw ZipError.damaged }
        try header.skip(16)
        let nameLength = Int(try header.number(UInt16.self))
        let extraLength = Int(try header.number(UInt16.self))
        let nameStart = entry.offset + UInt64(ZipFormat.localHeaderSize)
        guard nameLength == entry.rawName.count,
              [UInt8](try Self.read(file, at: nameStart, count: nameLength)) == entry.rawName else { throw ZipError.damaged }
        let start = nameStart + UInt64(nameLength + extraLength)
        guard start <= directoryStart, entry.packed <= directoryStart - start else { throw ZipError.damaged }
        return start
    }

    /// For small files.
    func data(_ entry: Entry, limit: Int) throws -> Data {
        guard entry.size <= UInt64(limit) else { throw ZipError.damaged }
        var result = Data()
        try read(entry) { result.append($0) }
        return result
    }

    /// Writes one file. Nothing is left behind when it fails.
    func extract(_ entry: Entry, to url: URL) throws {
        guard !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { throw ZipError.suspicious }
        try Data().write(to: url)
        do {
            let target = try FileHandle(forWritingTo: url)
            defer { try? target.close() }
            try read(entry) { try target.write(contentsOf: $0) }
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    /// Unpacks everything inside `folder` of the archive into the existing, empty `directory`.
    /// `freeSpace` replaces the real figure in tests.
    func extract(folder: String, to directory: URL, freeSpace: UInt64? = nil) throws {
        let prefix = try Self.components(of: folder)
        var chosen: [(entry: Entry, path: [String])] = []
        var total: UInt64 = 0
        // All names are checked before the first file is written.
        for entry in entries {
            let path = try Self.components(of: entry.name)
            guard entry.isPlain else { throw ZipError.suspicious }
            // Also for those left out, whose names may only be damaged.
            _ = try contentStart(of: entry)
            guard path.starts(with: prefix), path.count > prefix.count else { continue }
            let (sum, isTooMuch) = total.addingReportingOverflow(entry.size)
            guard !isTooMuch else { throw ZipError.damaged }
            total = sum
            chosen.append((entry, Array(path.dropFirst(prefix.count))))
        }
        try Self.checkSpace(for: total, at: directory, freeSpace: freeSpace)

        for (entry, path) in chosen {
            let url = path.reduce(directory) { $0.appending(path: $1, directoryHint: .notDirectory) }
            let parent = entry.isDirectory ? url : url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            if !entry.isDirectory { try extract(entry, to: url) }
        }
    }

    static func checkSpace(for bytes: UInt64, at directory: URL, freeSpace: UInt64? = nil) throws {
        let values = try FileManager.default.attributesOfFileSystem(forPath: directory.path(percentEncoded: false))
        let free = freeSpace ?? (values[.systemFreeSize] as? NSNumber)?.uint64Value ?? 0
        guard free >= spareSpace, bytes <= free - spareSpace else { throw ZipError.noSpace }
    }

    /// Splits a path and refuses any that could lead out of its folder.
    static func components(of name: String) throws -> [String] {
        let path = name.hasSuffix("/") ? String(name.dropLast()) : name
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !path.contains("\\"), !path.contains("\0"),
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 255 })
        else { throw ZipError.suspicious }
        return parts
    }

    // MARK: Structure

    private static func read(_ file: FileHandle, at offset: UInt64, count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        try file.seek(toOffset: offset)
        guard let data = try file.read(upToCount: count), data.count == count else { throw ZipError.damaged }
        return data
    }

    private static func findDirectory(in file: FileHandle, length: UInt64) throws
        -> (start: UInt64, size: UInt64, count: UInt64) {
        // The end record is 22 bytes, followed by a comment of up to 65535.
        let tailLength = Int(min(length, 22 + 65535))
        let tail = [UInt8](try read(file, at: length - UInt64(tailLength), count: tailLength))
        let mark: [UInt8] = [0x50, 0x4B, 0x05, 0x06]
        var found: Int?
        var i = tailLength - 22
        while i >= 0, found == nil {
            if tail[i] == mark[0], Array(tail[i..<(i + 4)]) == mark,
               Int(tail[i + 20]) | Int(tail[i + 21]) << 8 == tailLength - i - 22 { found = i }
            i -= 1
        }
        guard let found else { throw ZipError.damaged }
        let end = length - UInt64(tailLength - found)

        var cursor = ZipCursor(Data(tail[(found + 4)..<(found + 20)]))
        let disks = try cursor.number(UInt32.self)
        var countHere = UInt64(try cursor.number(UInt16.self))
        var count = UInt64(try cursor.number(UInt16.self))
        var size = UInt64(try cursor.number(UInt32.self))
        var start = UInt64(try cursor.number(UInt32.self))
        var limit = end
        guard disks == 0 else { throw ZipError.unsupported }

        if end >= 20 {
            var locator = ZipCursor(try read(file, at: end - 20, count: 20))
            if try locator.number(UInt32.self) == ZipFormat.largeLocator {
                try locator.skip(4)
                let place = try locator.number(UInt64.self)
                guard place <= end - 20, end - 20 - place >= 56 else { throw ZipError.damaged }
                var large = ZipCursor(try read(file, at: place, count: 56))
                guard try large.number(UInt32.self) == ZipFormat.largeDirectoryEnd else { throw ZipError.damaged }
                try large.skip(20)
                countHere = try large.number(UInt64.self)
                count = try large.number(UInt64.self)
                size = try large.number(UInt64.self)
                start = try large.number(UInt64.self)
                limit = place
            }
        }
        guard countHere == count, start <= limit, size == limit - start else { throw ZipError.damaged }
        return (start, size, count)
    }

    private static func readEntry(_ cursor: inout ZipCursor) throws -> Entry {
        guard try cursor.number(UInt32.self) == ZipFormat.directoryEntry else { throw ZipError.damaged }
        try cursor.skip(4)
        let flags = try cursor.number(UInt16.self)
        let method = try cursor.number(UInt16.self)
        try cursor.skip(4)
        let checksum = try cursor.number(UInt32.self)
        var packed = UInt64(try cursor.number(UInt32.self))
        var size = UInt64(try cursor.number(UInt32.self))
        let nameLength = Int(try cursor.number(UInt16.self))
        let extraLength = Int(try cursor.number(UInt16.self))
        let commentLength = Int(try cursor.number(UInt16.self))
        try cursor.skip(4)
        let attributes = try cursor.number(UInt32.self)
        var offset = UInt64(try cursor.number(UInt32.self))
        let rawName = try cursor.take(nameLength)
        var extra = ZipCursor(Data(try cursor.take(extraLength)))
        try cursor.skip(commentLength)

        let unknown = UInt64(UInt32.max)
        if size == unknown || packed == unknown || offset == unknown {
            var isFound = false
            while !isFound, extra.remaining >= 4 {
                let kind = try extra.number(UInt16.self)
                let length = Int(try extra.number(UInt16.self))
                var field = ZipCursor(Data(try extra.take(length)))
                guard kind == ZipFormat.largeExtra else { continue }
                if size == unknown { size = try field.number(UInt64.self) }
                if packed == unknown { packed = try field.number(UInt64.self) }
                if offset == unknown { offset = try field.number(UInt64.self) }
                isFound = true
            }
            guard isFound else { throw ZipError.damaged }
        }

        guard !rawName.isEmpty,
              let name = String(bytes: rawName, encoding: .utf8) ?? String(bytes: rawName, encoding: .isoLatin1)
        else { throw ZipError.damaged }
        let isDirectory = name.hasSuffix("/")
        let isPossible = switch method {
        case ZipFormat.stored: size == packed
        case ZipFormat.deflated: size / bestRatio <= packed
        default: true
        }
        guard isPossible, !isDirectory || size == 0 else { throw ZipError.damaged }

        // The upper half holds the Unix file kind, or nothing.
        let kind = (attributes >> 16) & 0o170000
        let isPlain = kind == 0 || kind == (isDirectory ? 0o040000 : 0o100000)
        return Entry(name: name, isDirectory: isDirectory, size: size, rawName: rawName, flags: flags, method: method,
                     checksum: checksum, packed: packed, offset: offset, isPlain: isPlain)
    }
}
