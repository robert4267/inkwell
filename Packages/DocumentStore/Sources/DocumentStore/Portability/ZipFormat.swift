import Foundation

enum ZipError: LocalizedError, Equatable {
    case damaged, unsupported, suspicious, noSpace

    var errorDescription: String? {
        switch self {
        case .damaged: "The file is damaged or incomplete."
        case .unsupported: "The file is packed in a way that Inkwell cannot read."
        case .suspicious: "The file holds something that does not belong in it, so it was not opened."
        case .noSpace: "There is not enough free space on this iPad."
        }
    }
}

enum ZipFormat {
    static let localHeader: UInt32 = 0x0403_4B50
    static let directoryEntry: UInt32 = 0x0201_4B50
    static let directoryEnd: UInt32 = 0x0605_4B50
    static let largeDirectoryEnd: UInt32 = 0x0606_4B50
    static let largeLocator: UInt32 = 0x0706_4B50
    /// Extra field with 64-bit sizes.
    static let largeExtra: UInt16 = 1
    static let stored: UInt16 = 0
    static let deflated: UInt16 = 8
    /// Name is UTF-8.
    static let nameFlag: UInt16 = 0x0800
    static let localHeaderSize = 30
}

/// The CRC-32 of ZIP files.
struct ZipChecksum {
    private static let table: [UInt32] = (0..<256).map { (n: Int) -> UInt32 in
        var value = UInt32(n)
        for _ in 0..<8 { value = value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
        return value
    }

    private var state: UInt32 = 0xFFFF_FFFF

    var value: UInt32 { ~state }

    mutating func add(_ data: Data) {
        var next = state
        Self.table.withUnsafeBufferPointer { table in
            data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                for byte in bytes { next = table[Int((next ^ UInt32(byte)) & 0xFF)] ^ (next >> 8) }
            }
        }
        state = next
    }
}

/// Collects little-endian numbers.
struct ZipRecord {
    private(set) var data = Data()

    mutating func add<Number: FixedWidthInteger>(_ number: Number) {
        var little = number.littleEndian
        let bytes = withUnsafeBytes(of: &little) { Data($0) }
        data.append(bytes)
    }

    mutating func add(_ bytes: Data) { data.append(bytes) }
}

/// Reads little-endian numbers and throws instead of running past the end.
struct ZipCursor {
    private let bytes: [UInt8]
    private var position = 0

    init(_ data: Data) { bytes = [UInt8](data) }

    var remaining: Int { bytes.count - position }

    mutating func number<Number: FixedWidthInteger & UnsignedInteger>(_ type: Number.Type = Number.self) throws -> Number {
        let size = MemoryLayout<Number>.size
        guard remaining >= size else { throw ZipError.damaged }
        var value: Number = 0
        for i in 0..<size { value |= Number(bytes[position + i]) << (8 * i) }
        position += size
        return value
    }

    mutating func take(_ count: Int) throws -> [UInt8] {
        guard count >= 0, remaining >= count else { throw ZipError.damaged }
        defer { position += count }
        return Array(bytes[position..<(position + count)])
    }

    mutating func skip(_ count: Int) throws {
        guard count >= 0, remaining >= count else { throw ZipError.damaged }
        position += count
    }
}
