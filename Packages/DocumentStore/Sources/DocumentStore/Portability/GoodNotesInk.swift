import Compression
import CoreContracts
import Foundation
import simd

/// Turns the ink of a GoodNotes file into strokes.
///
/// The geometry of a stroke is a small table that names its own layout, packed with LZ4. Only the known
/// layouts are read, and only when all counts agree. Anything else is reported instead of guessed.
enum GoodNotesInk {
    struct Unreadable: Error {}

    /// GoodNotes measures in 132 units per inch, a page here in 72.
    static let scale: Float = 72 / 132
    private static let largestTable = 32 << 20

    /// One place on the centre line, in GoodNotes units.
    private struct Knot {
        var position: SIMD2<Float>
        /// Half the width, for pens that store it.
        var halfWidth: Float = 0
        var force: Float = 0
        var altitude: Float = .pi / 2
        var azimuth: Float = 0
    }

    private struct Curve {
        let control: Knot
        let end: Knot
    }

    private struct Table {
        /// Full width, for pens that have one.
        var width: Float?
        var hasWidths = false
        var hasForce = false
        var lines: [[Knot]]
    }

    /// Unpacks a framed LZ4 block.
    static func unpack(_ data: Data) throws -> Data {
        guard data.starts(with: Array("bv4".utf8)) else { throw Unreadable() }
        return try StreamCodec.unpack(data, COMPRESSION_LZ4, limit: largestTable)
    }

    /// `payload` is the content of field 7 of an element. One pen stroke becomes several where it was erased.
    static func strokes(_ payload: ProtoMessage) throws -> [Stroke] {
        guard let packed = payload.bytes(2) else { throw Unreadable() }
        let table = try Self.table(try unpack(packed))
        let (tool, color) = try look(of: payload)
        // A stroke that was moved keeps its old points and says how far it went.
        let shift = Self.shift(of: payload)
        return try table.lines.map { try stroke($0, table: table, shift: shift, tool: tool, color: color) }
    }

    static func shift(of payload: ProtoMessage) -> SIMD2<Float> {
        let moved = payload.message(6)
        return SIMD2(moved?.float(1) ?? 0, moved?.float(2) ?? 0)
    }

    /// The pen of a stroke and the colour to give it.
    static func look(of payload: ProtoMessage) throws -> (tool: InkTool, color: InkColor) {
        let color = Self.color(payload.message(4))
        let pen = payload.number(3) ?? 0
        let tool: InkTool
        if payload.bytes(20)?.isEmpty == false {
            tool = .tape
        } else if (payload.number(5) ?? 0) != 0 {
            tool = .highlighter
        } else {
            switch pen {
            case 0: tool = .ballPen
            case 1: tool = .fountainPen
            case 4: tool = .brushPen
            case 5: tool = .pencil
            default: throw Unreadable()
            }
        }

        return (tool, tool == .highlighter ? color.onWhite : color)
    }

    /// Missing channels are 0, because the format leaves out zeros. Missing opacity means opaque.
    static func color(_ message: ProtoMessage?) -> InkColor {
        func channel(_ number: Int) -> Float { min(max(message?.float(number) ?? 0, 0), 1) }
        return InkColor(red: channel(1), green: channel(2), blue: channel(3), alpha: message?.float(4) == nil ? 1 : channel(4))
    }

    // MARK: Strokes

    private static func stroke(_ line: [Knot], table: Table, shift: SIMD2<Float>, tool: InkTool,
                               color: InkColor) throws -> Stroke {
        var width = table.width ?? 0
        if table.hasWidths { width = 2 * line.map(\.halfWidth).reduce(0, +) / Float(line.count) }
        guard width > 0, width < 2000 else { throw Unreadable() }

        let points = try line.enumerated().map { i, knot in
            let place = (knot.position + shift) * scale
            guard abs(place.x) < 100_000, abs(place.y) < 100_000 else { throw Unreadable() }
            let force = table.hasWidths ? Self.force(for: 2 * knot.halfWidth / width) : table.hasForce ? knot.force : 0.25
            // There is no record of the speed. A slow, even one leaves the width alone.
            return StrokePoint(x: place.x, y: place.y, force: min(max(force, 0), 1), altitude: knot.altitude,
                               azimuth: knot.azimuth, rollAngle: 0, timestamp: Double(i) * 0.1)
        }
        let style = InkStyle(tool: tool, color: color, width: max(width * scale, 0.05), tipSharpness: 0,
                             pressureSensitivity: table.hasWidths ? 1 : table.hasForce ? 0.5 : 0, tipFlatness: 0,
                             stabilization: 0)
        return Stroke(style: style, points: points)
    }

    /// The force that makes our fountain pen draw `factor` times its nominal width, at full pressure sensitivity.
    /// This undoes the pressure curve in `BrushModel`.
    static func force(for factor: Float) -> Float {
        let base = (factor - 1) / 1.6 + 0.435
        return base > 0 ? min(powf(base, 1 / 0.6), 1) : 0
    }

    // MARK: Tables

    private static func table(_ data: Data) throws -> Table {
        var cursor = ZipCursor(data)
        guard try cursor.take(4) == Array("tpl\0".utf8), try cursor.number(UInt32.self) == UInt32(clamping: data.count)
        else { throw Unreadable() }
        var name: [UInt8] = []
        var byte = try cursor.number(UInt8.self)
        while byte != 0 {
            name.append(byte)
            byte = try cursor.number(UInt8.self)
        }
        let layout = String(decoding: name, as: UTF8.self)

        // v is a 16-bit number, u here holds a 32-bit float, A(...) is a list behind its count.
        _ = try cursor.number(UInt16.self)
        if layout.hasPrefix("vuA(v)A(S(uu))A(S(uuuu))") {
            let width = try float(&cursor)
            let kinds = try numbers(&cursor)
            let moves = try floats(&cursor, each: 2).map { Knot(position: SIMD2($0[0], $0[1])) }
            let curves = try floats(&cursor, each: 4).map {
                Curve(control: Knot(position: SIMD2($0[0], $0[1])), end: Knot(position: SIMD2($0[2], $0[3])))
            }
            return Table(width: width, lines: try lines(kinds, moves, curves))
        }
        if layout.hasPrefix("vuA(v)A(S(uuuuu))A(S(uuuuuuuuuuu))") {
            let halfWidth = try float(&cursor)
            let kinds = try numbers(&cursor)
            func knot(_ v: ArraySlice<Float>) -> Knot {
                let v = Array(v)
                return Knot(position: SIMD2(v[0], v[1]), force: v[4], altitude: v[3], azimuth: v[2])
            }
            let moves = try floats(&cursor, each: 5).map { knot($0[...]) }
            // The first of the eleven only seeds the grain.
            let curves = try floats(&cursor, each: 11).map { Curve(control: knot($0[1...5]), end: knot($0[6...10])) }
            return Table(width: 2 * halfWidth, hasForce: true, lines: try lines(kinds, moves, curves))
        }
        let isBrush = layout.hasPrefix("vuA(v)A(u)A(u)A(v)A(v)")
        if isBrush || layout.hasPrefix("vA(v)A(u)A(u)A(v)A(v)") {
            if isBrush { _ = try float(&cursor) }
            let kinds = try numbers(&cursor)
            var starts = try floats(&cursor, each: 1, isFlat: true).map { $0[0] }[...]
            var ends = try floats(&cursor, each: 1, isFlat: true).map { $0[0] }[...]
            func take(_ count: Int, from list: inout ArraySlice<Float>) throws -> [Float] {
                guard list.count >= count else { throw Unreadable() }
                defer { list = list.dropFirst(count) }
                return Array(list.prefix(count))
            }
            var moves: [Knot] = [], curves: [Curve] = []
            for kind in kinds {
                switch kind {
                // 4 and 5 are 0 and 1 with the tilt of the pen behind the rest. Tape always uses them.
                case 0, 4:
                    let v = try take(kind == 4 ? 4 : 3, from: &starts)
                    moves.append(Knot(position: SIMD2(v[0], v[1]), halfWidth: v[2]))
                case 1, 5:
                    let v = try take(kind == 5 ? 9 : 6, from: &ends)
                    curves.append(Curve(control: Knot(position: SIMD2(v[0], v[1]), halfWidth: v[2]),
                                        end: Knot(position: SIMD2(v[3], v[4]), halfWidth: v[5])))
                default: throw Unreadable()
                }
            }
            guard starts.isEmpty, ends.isEmpty else { throw Unreadable() }
            return Table(hasWidths: true, lines: try lines(kinds.map { $0 & 1 }, moves, curves))
        }
        throw Unreadable()
    }

    private static func float(_ cursor: inout ZipCursor) throws -> Float {
        let value = Float(bitPattern: try cursor.number(UInt32.self))
        guard value.isFinite else { throw Unreadable() }
        return value
    }

    private static func numbers(_ cursor: inout ZipCursor) throws -> [UInt16] {
        let count = Int(try cursor.number(UInt32.self))
        guard count <= cursor.remaining / 2 else { throw Unreadable() }
        return try (0..<count).map { _ in try cursor.number(UInt16.self) }
    }

    /// Groups of `each` numbers. A flat list counts numbers instead of groups.
    private static func floats(_ cursor: inout ZipCursor, each: Int, isFlat: Bool = false) throws -> [[Float]] {
        var count = Int(try cursor.number(UInt32.self))
        if isFlat {
            guard count % each == 0 else { throw Unreadable() }
            count /= each
        }
        guard count <= cursor.remaining / (4 * each) else { throw Unreadable() }
        return try (0..<count).map { _ in try (0..<each).map { _ in
            // Checked where it is used: the seed of the pencil's grain may be anything.
            Float(bitPattern: try cursor.number(UInt32.self))
        } }
    }

    /// Follows the commands: 0 starts a line, 1 continues it with a quadratic curve.
    private static func lines(_ kinds: [UInt16], _ moves: [Knot], _ curves: [Curve]) throws -> [[Knot]] {
        guard moves.count == kinds.count(where: { $0 == 0 }), curves.count == kinds.count(where: { $0 == 1 }),
              moves.count + curves.count == kinds.count, kinds.first == 0 || kinds.isEmpty,
              (moves + curves.flatMap { [$0.control, $0.end] }).allSatisfy(isSound) else { throw Unreadable() }
        var lines: [[Knot]] = []
        var nextMove = 0
        var nextCurve = 0
        for kind in kinds {
            if kind == 0 {
                lines.append([moves[nextMove]])
                nextMove += 1
            } else {
                let last = lines.count - 1
                if let start = lines[last].last { lines[last] += points(from: start, along: curves[nextCurve]) }
                nextCurve += 1
            }
        }
        return lines
    }

    private static func isSound(_ knot: Knot) -> Bool {
        [knot.position.x, knot.position.y, knot.halfWidth, knot.force, knot.altitude, knot.azimuth]
            .allSatisfy { $0.isFinite && abs($0) < 1_000_000 } && knot.halfWidth >= 0
    }

    /// Enough points for a smooth curve through them to follow the original one. The start is left out.
    private static func points(from start: Knot, along curve: Curve) -> [Knot] {
        let middle = (start.position + curve.end.position) / 2
        let bend = simd_distance(curve.control.position, middle) * scale
        let count = min(max(Int((bend / 0.1).squareRoot().rounded(.up)), 1), 24)
        return (1...count).map { i in
            guard i < count else { return curve.end }
            let t = Float(i) / Float(count)
            func blend(_ a: Float, _ b: Float, _ c: Float) -> Float { (1 - t) * (1 - t) * a + 2 * t * (1 - t) * b + t * t * c }
            return Knot(position: SIMD2(blend(start.position.x, curve.control.position.x, curve.end.position.x),
                                        blend(start.position.y, curve.control.position.y, curve.end.position.y)),
                        halfWidth: blend(start.halfWidth, curve.control.halfWidth, curve.end.halfWidth),
                        force: blend(start.force, curve.control.force, curve.end.force),
                        altitude: start.altitude + (curve.end.altitude - start.altitude) * t,
                        azimuth: t < 0.5 ? start.azimuth : curve.end.azimuth)
        }
    }
}

private extension InkColor {
    /// The opaque colour that looks the same on white. Our highlighter is see-through by itself.
    var onWhite: InkColor {
        InkColor(red: 1 - alpha + alpha * red, green: 1 - alpha + alpha * green, blue: 1 - alpha + alpha * blue)
    }
}
