import CoreGraphics
import Foundation

/// Reads the path notation of SVG, which our covers and icons are written in.
/// Knows M L H V C S Q T A Z, capital or small. Arcs are parts of circles.
struct PathNotation {
    static func path(_ text: String) -> CGPath {
        var reader = PathNotation(text)
        reader.read()
        return reader.path
    }

    private let characters: [Character]
    private var next = 0
    private let path = CGMutablePath()
    private var start = CGPoint.zero
    private var current = CGPoint.zero
    /// The last control point, which S and T mirror.
    private var control: CGPoint?

    private init(_ text: String) { characters = Array(text) }

    private mutating func read() {
        var command: Character?
        while true {
            skipSpace()
            guard next < characters.count else { return }
            if characters[next].isLetter {
                command = characters[next]
                next += 1
            }
            guard let known = command else { return }
            let before = next
            carryOut(known)
            switch known {
            case "Z", "z": command = nil
            // More numbers after a move are lines.
            case "M": command = "L"
            case "m": command = "l"
            default: if next == before { return }
            }
        }
    }

    private mutating func carryOut(_ command: Character) {
        // Small letters count from the current point.
        let origin = command.isLowercase ? current : .zero
        switch command.lowercased() {
        case "m":
            start = point(from: origin)
            path.move(to: start)
            arrive(at: start)
        case "l": line(to: point(from: origin))
        case "h": line(to: CGPoint(x: origin.x + number(), y: current.y))
        case "v": line(to: CGPoint(x: current.x, y: origin.y + number()))
        case "c":
            let first = point(from: origin)
            curve(first, from: origin)
        case "s": curve(mirroredControl, from: origin)
        case "q":
            let middle = point(from: origin)
            bend(middle, to: point(from: origin))
        case "t": bend(mirroredControl, to: point(from: origin))
        case "a": arc(from: origin)
        case "z":
            path.closeSubpath()
            arrive(at: start)
        default: break
        }
    }

    // MARK: Pieces

    private mutating func arrive(at point: CGPoint, control: CGPoint? = nil) {
        current = point
        self.control = control
    }

    private var mirroredControl: CGPoint {
        guard let control else { return current }
        return CGPoint(x: 2 * current.x - control.x, y: 2 * current.y - control.y)
    }

    private mutating func line(to end: CGPoint) {
        path.addLine(to: end)
        arrive(at: end)
    }

    private mutating func curve(_ first: CGPoint, from origin: CGPoint) {
        let second = point(from: origin), end = point(from: origin)
        path.addCurve(to: end, control1: first, control2: second)
        arrive(at: end, control: second)
    }

    private mutating func bend(_ middle: CGPoint, to end: CGPoint) {
        path.addQuadCurve(to: end, control: middle)
        arrive(at: end, control: middle)
    }

    private mutating func arc(from origin: CGPoint) {
        let wanted = number()
        // The second radius and the tilt say nothing new about a circle.
        _ = number()
        _ = number()
        let isLarge = flag(), sweeps = flag()
        let end = point(from: origin), begin = current
        let distance = hypot(end.x - begin.x, end.y - begin.y)
        guard distance > 0 else { return }
        let radius = max(wanted, distance / 2)
        let height = (radius * radius - distance * distance / 4).squareRoot() * (isLarge == sweeps ? -1 : 1)
        let center = CGPoint(x: (begin.x + end.x) / 2 - (end.y - begin.y) / distance * height,
                             y: (begin.y + end.y) / 2 + (end.x - begin.x) / distance * height)
        path.addArc(center: center, radius: radius, startAngle: atan2(begin.y - center.y, begin.x - center.x),
                    endAngle: atan2(end.y - center.y, end.x - center.x), clockwise: !sweeps)
        arrive(at: end)
    }

    // MARK: Numbers

    private mutating func skipSpace() {
        while next < characters.count, characters[next] == " " || characters[next] == "," { next += 1 }
    }

    private mutating func point(from origin: CGPoint) -> CGPoint {
        let x = number(), y = number()
        return CGPoint(x: origin.x + x, y: origin.y + y)
    }

    /// Flags are one digit and may stick to what follows.
    private mutating func flag() -> Bool {
        skipSpace()
        guard next < characters.count else { return false }
        next += 1
        return characters[next - 1] == "1"
    }

    /// A sign or a second decimal point starts the next number.
    private mutating func number() -> CGFloat {
        skipSpace()
        var text = "", hasPoint = false
        while next < characters.count {
            let character = characters[next]
            if character == "." {
                if hasPoint { break }
                hasPoint = true
                if text.isEmpty || text == "-" { text.append("0") }
            } else if character == "-" {
                if !text.isEmpty { break }
            } else if !character.isNumber {
                break
            }
            text.append(character)
            next += 1
        }
        return CGFloat(Double(text) ?? 0)
    }
}
