import Foundation

/// One protobuf message read without knowing its description. Field numbers are all there is.
struct ProtoMessage {
    struct Damaged: Error {}

    enum Value {
        case number(UInt64)
        case double(Double)
        case float(Float)
        case bytes(Data)
    }

    private(set) var fields: [(number: Int, value: Value)] = []

    init(_ data: Data) throws {
        var rest = data[...]
        while !rest.isEmpty {
            let key = try Self.varint(&rest)
            guard let number = Int(exactly: key >> 3), number > 0 else { throw Damaged() }
            switch key & 7 {
            case 0: fields.append((number, .number(try Self.varint(&rest))))
            case 1: fields.append((number, .double(Double(bitPattern: try Self.fixed(&rest)))))
            case 2:
                let length = try Self.varint(&rest)
                guard length <= UInt64(rest.count) else { throw Damaged() }
                fields.append((number, .bytes(rest.prefix(Int(length)))))
                rest = rest.dropFirst(Int(length))
            case 5: fields.append((number, .float(Float(bitPattern: try Self.fixed(&rest)))))
            default: throw Damaged()
            }
        }
    }

    /// Messages one after another, each behind its length. Stops at the first damaged one.
    static func stream(_ data: Data) -> (messages: [ProtoMessage], isComplete: Bool) {
        var rest = data[...]
        var messages: [ProtoMessage] = []
        while !rest.isEmpty {
            guard let length = try? varint(&rest), length <= UInt64(rest.count),
                  let message = try? ProtoMessage(rest.prefix(Int(length))) else { return (messages, false) }
            messages.append(message)
            rest = rest.dropFirst(Int(length))
        }
        return (messages, true)
    }

    // MARK: Fields. The last one counts when a number occurs twice.

    private func last(_ number: Int) -> Value? { fields.last { $0.number == number }?.value }

    func number(_ number: Int) -> UInt64? {
        guard case .number(let value)? = last(number) else { return nil }
        return value
    }

    /// Nil also for values no page could need, such as infinity.
    func float(_ number: Int) -> Float? {
        guard case .float(let value)? = last(number), value.isFinite, abs(value) < 1_000_000 else { return nil }
        return value
    }

    func bytes(_ number: Int) -> Data? {
        guard case .bytes(let value)? = last(number) else { return nil }
        return value
    }

    func string(_ number: Int) -> String? { bytes(number).flatMap { String(data: $0, encoding: .utf8) } }

    func message(_ number: Int) -> ProtoMessage? { bytes(number).flatMap { try? ProtoMessage($0) } }

    func messages(_ number: Int) -> [ProtoMessage] {
        fields.compactMap { field in
            guard field.number == number, case .bytes(let data) = field.value else { return nil }
            return try? ProtoMessage(data)
        }
    }

    // MARK: Numbers

    private static func varint(_ data: inout Data) throws -> UInt64 {
        var value: UInt64 = 0
        for i in 0..<10 {
            guard let byte = data.popFirst() else { throw Damaged() }
            value |= UInt64(byte & 0x7F) << (7 * i)
            if byte & 0x80 == 0 { return value }
        }
        throw Damaged()
    }

    private static func fixed<Number: FixedWidthInteger & UnsignedInteger>(_ data: inout Data) throws -> Number {
        var value: Number = 0
        for i in 0..<MemoryLayout<Number>.size {
            guard let byte = data.popFirst() else { throw Damaged() }
            value |= Number(byte) << (8 * i)
        }
        return value
    }
}
