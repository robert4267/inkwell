import CoreContracts
import Foundation

/// CRC32 as in ZIP and PNG.
enum PageChecksum {
    private static let table: [UInt32] = (0..<256).map { byte in
        (0..<8).reduce(UInt32(byte)) { value, _ in value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
    }

    static func of(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        table.withUnsafeBufferPointer { table in
            bytes.withUnsafeBufferPointer { bytes in
                var value: UInt32 = 0xFFFF_FFFF
                for byte in bytes { value = table[Int((value ^ UInt32(byte)) & 0xFF)] ^ (value >> 8) }
                return value ^ 0xFFFF_FFFF
            }
        }
    }
}

/// Builds the content of a page file or change log. See `PageFileFormat`.
struct PageByteWriter {
    private(set) var bytes: [UInt8] = []

    mutating func put<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
    }

    mutating func put(_ value: Float) { put(value.bitPattern) }
    mutating func put(_ value: Double) { put(value.bitPattern) }

    mutating func put(_ id: UUID) {
        withUnsafeBytes(of: id.uuid) { bytes.append(contentsOf: $0) }
    }

    /// Seven bits per byte, smallest first.
    mutating func put(varint value: UInt64) {
        var rest = value
        while rest >= 0x80 {
            bytes.append(UInt8(truncatingIfNeeded: rest) | 0x80)
            rest >>= 7
        }
        bytes.append(UInt8(truncatingIfNeeded: rest))
    }

    mutating func put(count: Int) { put(varint: UInt64(clamping: count)) }

    /// Zigzag, so that small negative numbers stay short.
    mutating func put(signed value: Int64) { put(varint: UInt64(bitPattern: (value << 1) ^ (value >> 63))) }

    mutating func put(raw data: some Sequence<UInt8>) { bytes.append(contentsOf: data) }

    mutating func put(sized data: Data) {
        put(count: data.count)
        put(raw: data)
    }

    mutating func putHeader() {
        put(raw: PageFileFormat.magic)
        put(PageFileFormat.version)
    }

    /// The checksum covers tag, length and payload.
    mutating func record(_ tag: PageFileFormat.Tag, _ payload: (inout PageByteWriter) throws -> Void) rethrows {
        let start = bytes.count
        put(tag.rawValue)
        put(UInt32(0))
        try payload(&self)
        let length = UInt32(clamping: bytes.count - start - 6)
        for i in 0..<4 { bytes[start + 2 + i] = UInt8(truncatingIfNeeded: length >> (8 * UInt32(i))) }
        put(PageChecksum.of(bytes[start...]))
    }
}

/// Reads what `PageByteWriter` wrote. Anything that does not fit throws `StorageError.damaged`.
struct PageByteReader {
    enum Step {
        case record(tag: UInt16, payload: PageByteReader)
        case finished
        /// The end is missing, as after a crash while writing.
        case cut
        case damaged
    }

    private let bytes: [UInt8]
    private var position: Int
    private let end: Int

    init(_ bytes: [UInt8]) {
        self.init(bytes: bytes, position: 0, end: bytes.count)
    }

    private init(bytes: [UInt8], position: Int, end: Int) {
        self.bytes = bytes
        self.position = position
        self.end = end
    }

    var remaining: Int { end - position }

    mutating func byte() throws -> UInt8 {
        guard position < end else { throw StorageError.damaged }
        defer { position += 1 }
        return bytes[position]
    }

    mutating func integer<T: FixedWidthInteger & UnsignedInteger>(_ type: T.Type) throws -> T {
        let size = T.bitWidth / 8
        guard remaining >= size else { throw StorageError.damaged }
        var value: T = 0
        for i in 0..<size { value |= T(bytes[position + i]) << T(8 * i) }
        position += size
        return value
    }

    mutating func float() throws -> Float { Float(bitPattern: try integer(UInt32.self)) }
    mutating func double() throws -> Double { Double(bitPattern: try integer(UInt64.self)) }

    mutating func uuid() throws -> UUID {
        guard remaining >= 16 else { throw StorageError.damaged }
        var id = UUID().uuid
        withUnsafeMutableBytes(of: &id) { target in
            for i in 0..<16 { target[i] = bytes[position + i] }
        }
        position += 16
        return UUID(uuid: id)
    }

    mutating func varint() throws -> UInt64 {
        var value: UInt64 = 0
        var shift: UInt64 = 0
        while true {
            let next = try byte()
            guard shift < 63 || next <= 1 else { throw StorageError.damaged }
            value |= UInt64(next & 0x7F) << shift
            if next < 0x80 { return value }
            shift += 7
        }
    }

    mutating func signed() throws -> Int64 {
        let value = try varint()
        return Int64(bitPattern: value >> 1) ^ -Int64(value & 1)
    }

    /// How many things follow that take at least `size` bytes each. More than can be there is an error.
    mutating func count(ofAtLeast size: Int) throws -> Int {
        let value = try varint()
        guard value <= UInt64(remaining / size) else { throw StorageError.damaged }
        return Int(value)
    }

    mutating func index() throws -> Int {
        guard let value = Int32(exactly: try varint()) else { throw StorageError.damaged }
        return Int(value)
    }

    mutating func sized() throws -> Data {
        let size = try count(ofAtLeast: 1)
        defer { position += size }
        return Data(bytes[position..<(position + size)])
    }

    mutating func rest() -> Data {
        defer { position = end }
        return Data(bytes[position..<end])
    }

    mutating func header() throws {
        for expected in PageFileFormat.magic {
            guard try byte() == expected else { throw StorageError.damaged }
        }
        let version = try integer(UInt16.self)
        guard version > 0 else { throw StorageError.damaged }
        guard version <= PageFileFormat.version else { throw StorageError.newerVersion }
    }

    mutating func nextRecord() -> Step {
        guard remaining > 0 else { return .finished }
        var ahead = self
        guard let tag = try? ahead.integer(UInt16.self), let length = try? ahead.integer(UInt32.self),
              UInt64(length) + 4 <= UInt64(ahead.remaining) else { return .cut }
        let start = ahead.position, stop = start + Int(length)
        ahead.position = stop
        guard let checksum = try? ahead.integer(UInt32.self) else { return .cut }
        guard checksum == PageChecksum.of(bytes[position..<stop]) else {
            // A crash can also leave a file at its new length with zeros where the last record should end.
            let isLast = ahead.remaining == 0 || bytes[(end - 4)..<end].allSatisfy { $0 == 0 }
            return isLast ? .cut : .damaged
        }
        position = ahead.position
        return .record(tag: tag, payload: PageByteReader(bytes: bytes, position: start, end: stop))
    }
}

/// JSON as it is used in all files of the library.
enum StorageJSON {
    static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return try encoder.encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw StorageError.damaged
        }
    }
}
