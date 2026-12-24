import Compression
import Foundation

/// Writes a ZIP file piece by piece. The file is complete only after `finish`.
final class ZipWriter {
    private struct Entry {
        let name: Data
        let method: UInt16
        let isDirectory: Bool
        /// Its sizes are written with 64 bits.
        let isLarge: Bool
        let offset: UInt64
        var checksum: UInt32 = 0
        var packed: UInt64 = 0
        var size: UInt64 = 0
    }

    private let file: FileHandle
    /// Sizes and places from here on are written with 64 bits. Packing can make a file slightly bigger,
    /// so this lies well below what 32 bits hold.
    private let largeFrom: UInt64
    private var entries: [Entry] = []
    private var position: UInt64 = 0

    init(url: URL, largeFrom: UInt64 = 0xF000_0000) throws {
        try Data().write(to: url)
        file = try FileHandle(forWritingTo: url)
        self.largeFrom = largeFrom
    }

    /// `name` uses "/" between folders.
    func addFolder(_ name: String) throws {
        let entry = Entry(name: Data((name + "/").utf8), method: ZipFormat.stored, isDirectory: true,
                          isLarge: false, offset: position)
        try write(try localHeader(entry))
        entries.append(entry)
    }

    func add(_ name: String, data: Data) throws {
        var isRead = false
        try add(name, size: UInt64(data.count), deflates: !data.isEmpty) {
            defer { isRead = true }
            return isRead ? Data() : data
        }
    }

    func add(_ name: String, from url: URL) throws {
        let source = try FileHandle(forReadingFrom: url)
        defer { try? source.close() }
        let size = try source.seekToEnd()
        try source.seek(toOffset: 0)
        let start = try source.read(upToCount: 16) ?? Data()
        try source.seek(toOffset: 0)
        try add(name, size: size, deflates: size > 0 && !Self.isPacked(start)) {
            try source.read(upToCount: StreamCodec.pieceSize) ?? Data()
        }
    }

    /// Images are packed already. Doing it again costs time and saves nothing.
    private static func isPacked(_ start: Data) -> Bool {
        let bytes = [UInt8](start)
        let isHEIC = bytes.count >= 8 && Array(bytes[4..<8]) == Array("ftyp".utf8)
        return isHEIC || bytes.starts(with: [0xFF, 0xD8, 0xFF]) || bytes.starts(with: [0x89, 0x50, 0x4E, 0x47])
            || bytes.starts(with: Array("GIF8".utf8)) || bytes.starts(with: [0x50, 0x4B, 0x03, 0x04])
    }

    /// `next` returns empty data at the end.
    private func add(_ name: String, size: UInt64, deflates: Bool, next: () throws -> Data) throws {
        var entry = Entry(name: Data(name.utf8), method: deflates ? ZipFormat.deflated : ZipFormat.stored,
                          isDirectory: false, isLarge: size >= largeFrom, offset: position)
        try write(try localHeader(entry))
        let start = position
        let codec = try deflates ? StreamCodec(.pack, COMPRESSION_ZLIB) : nil
        var checksum = ZipChecksum()
        var isDone = false
        while !isDone {
            try Task.checkCancellation()
            try autoreleasepool {
                let piece = try next()
                isDone = piece.isEmpty
                checksum.add(piece)
                entry.size += UInt64(piece.count)
                if let codec {
                    try codec.process(piece, isLast: isDone) { try write($0) }
                } else {
                    try write(piece)
                }
            }
        }
        entry.checksum = checksum.value
        entry.packed = position - start
        guard entry.isLarge || max(entry.size, entry.packed) < UInt64(UInt32.max) else { throw ZipError.damaged }

        // Now that the sizes are known, the header is written again over the first one.
        try file.seek(toOffset: entry.offset)
        try file.write(contentsOf: try localHeader(entry))
        try file.seek(toOffset: position)
        entries.append(entry)
    }

    func finish() throws {
        let start = position
        for entry in entries { try write(try directoryEntry(entry)) }
        let size = position - start
        let count = entries.count
        let isLarge = count >= Int(UInt16.max) || position >= largeFrom

        var end = ZipRecord()
        if isLarge {
            end.add(ZipFormat.largeDirectoryEnd)
            end.add(UInt64(44))
            end.add(UInt16(3 << 8 | 45))
            end.add(UInt16(45))
            end.add(UInt32(0))
            end.add(UInt32(0))
            end.add(UInt64(count))
            end.add(UInt64(count))
            end.add(size)
            end.add(start)
            end.add(ZipFormat.largeLocator)
            end.add(UInt32(0))
            end.add(position)
            end.add(UInt32(1))
        }
        end.add(ZipFormat.directoryEnd)
        end.add(UInt16(0))
        end.add(UInt16(0))
        end.add(isLarge ? UInt16.max : UInt16(count))
        end.add(isLarge ? UInt16.max : UInt16(count))
        end.add(isLarge ? UInt32.max : UInt32(size))
        end.add(isLarge ? UInt32.max : UInt32(start))
        end.add(UInt16(0))
        try write(end.data)
        try file.synchronize()
        try file.close()
    }

    private func write(_ data: Data) throws {
        try file.write(contentsOf: data)
        position += UInt64(data.count)
    }

    /// Version, flags, method, a fixed date (1 January 1980) and the checksum.
    private func addBasics(of entry: Entry, to record: inout ZipRecord) {
        record.add(UInt16(entry.isLarge || entry.offset >= largeFrom ? 45 : 20))
        record.add(ZipFormat.nameFlag)
        record.add(entry.method)
        record.add(UInt16(0))
        record.add(UInt16(0x21))
        record.add(entry.checksum)
        record.add(entry.isLarge ? UInt32.max : UInt32(entry.packed))
        record.add(entry.isLarge ? UInt32.max : UInt32(entry.size))
    }

    private func nameLength(_ entry: Entry) throws -> UInt16 {
        guard let length = UInt16(exactly: entry.name.count) else { throw ZipError.unsupported }
        return length
    }

    private func localHeader(_ entry: Entry) throws -> Data {
        var record = ZipRecord()
        record.add(ZipFormat.localHeader)
        addBasics(of: entry, to: &record)
        record.add(try nameLength(entry))
        record.add(UInt16(entry.isLarge ? 20 : 0))
        record.add(entry.name)
        if entry.isLarge {
            record.add(ZipFormat.largeExtra)
            record.add(UInt16(16))
            record.add(entry.size)
            record.add(entry.packed)
        }
        return record.data
    }

    private func directoryEntry(_ entry: Entry) throws -> Data {
        var extra = ZipRecord()
        if entry.isLarge {
            extra.add(entry.size)
            extra.add(entry.packed)
        }
        let isFar = entry.offset >= largeFrom
        if isFar { extra.add(entry.offset) }

        var record = ZipRecord()
        record.add(ZipFormat.directoryEntry)
        record.add(UInt16(3 << 8 | 45))
        addBasics(of: entry, to: &record)
        record.add(try nameLength(entry))
        record.add(UInt16(extra.data.isEmpty ? 0 : extra.data.count + 4))
        record.add(UInt16(0))
        record.add(UInt16(0))
        record.add(UInt16(0))
        // Unix file kind and permissions, and the folder mark of older systems.
        record.add(entry.isDirectory ? UInt32(0o040755) << 16 | 0x10 : UInt32(0o100644) << 16)
        record.add(isFar ? UInt32.max : UInt32(entry.offset))
        record.add(entry.name)
        if !extra.data.isEmpty {
            record.add(ZipFormat.largeExtra)
            record.add(UInt16(extra.data.count))
            record.add(extra.data)
        }
        return record.data
    }
}
