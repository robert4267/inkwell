import CoreContracts
import CoreGraphics
import Foundation

enum RulerUnit: String, CaseIterable, Sendable {
    case centimetre, inch

    static let storageKey = "ruler.unit"

    /// Page points per unit.
    var points: CGFloat { self == .centimetre ? 72 / 2.54 : 72 }
    /// Marks per unit.
    var divisions: Int { self == .centimetre ? 10 : 16 }
    /// Units on the whole ruler.
    var count: Int { self == .centimetre ? 30 : 12 }
    /// Page points.
    var length: CGFloat { CGFloat(count) * points }
    var symbol: String { self == .centimetre ? "cm" : "in" }
    var other: RulerUnit { self == .centimetre ? .inch : .centimetre }

    /// Gaps between marks, finest first, that still end on every whole unit.
    fileprivate var strides: [Int] { self == .centimetre ? [1, 5, 10] : [1, 2, 4, 8, 16] }
}

struct RulerMark: Equatable, Sendable {
    enum Size: Sendable { case unit, half, small }

    /// Page points from the ruler's zero.
    let position: CGFloat
    let size: Size
    /// Set on whole units.
    let number: Int?
}

enum RulerScale {
    /// View points. Marks closer together than this are left out.
    static let closest: CGFloat = 4

    /// Marks within `range`, in page points from the ruler's zero.
    static func marks(_ unit: RulerUnit, in range: ClosedRange<CGFloat>, zoom: CGFloat) -> [RulerMark] {
        let pitch = unit.points / CGFloat(unit.divisions)
        let stride = unit.strides.first { CGFloat($0) * pitch * zoom >= closest } ?? unit.divisions
        let low = max(range.lowerBound, 0), high = min(range.upperBound, unit.length)
        guard low <= high else { return [] }
        let step = pitch * CGFloat(stride)
        let first = Int((low / step - 0.0001).rounded(.up)), last = Int((high / step + 0.0001).rounded(.down))
        guard first <= last else { return [] }
        return (first...last).map { i in
            let index = i * stride
            let isWhole = index % unit.divisions == 0
            return RulerMark(position: CGFloat(index) * pitch,
                             size: isWhole ? .unit : index % (unit.divisions / 2) == 0 ? .half : .small,
                             number: isWhole ? index / unit.divisions : nil)
        }
    }
}

/// Angles as people read them: degrees from 0 up to 180, counterclockwise from horizontal.
enum RulerAngle {
    static let snap: CGFloat = 15
    static let snapReach: CGFloat = 2.5

    static func degrees(_ radians: CGFloat) -> CGFloat {
        var degrees = (-radians * 180 / .pi).truncatingRemainder(dividingBy: 180)
        if degrees < 0 { degrees += 180 }
        // One decimal is shown, and 180.0 is the same as 0.
        return degrees >= 179.95 ? 0 : degrees
    }

    static func radians(_ degrees: CGFloat) -> CGFloat { -degrees * .pi / 180 }

    /// Holds on to multiples of `snap`. Past `snapReach` the angle catches up over the same distance
    /// again, because a sudden step of a few degrees moves the ends of the ruler a long way.
    static func snapped(_ radians: CGFloat) -> CGFloat {
        let degrees = radians * 180 / .pi
        let nearest = (degrees / snap).rounded() * snap
        let away = degrees - nearest
        guard abs(away) < snapReach * 2 else { return radians }
        let shown = max(0, abs(away) - snapReach) * 2
        return (nearest + (away < 0 ? -shown : shown)) * .pi / 180
    }

    static func text(_ radians: CGFloat) -> String {
        let tenths = (degrees(radians) * 10).rounded() / 10
        return tenths == tenths.rounded() ? "\(Int(tenths))°" : "\(Double(tenths))°"
    }

    /// Reads a typed angle. Accepts a comma, a sign and a degree sign.
    static func parse(_ text: String) -> CGFloat? {
        let plain = text.replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: CharacterSet(charactersIn: "° ").union(.whitespacesAndNewlines))
        guard let value = Double(plain), value.isFinite, abs(value) <= 360 else { return nil }
        return radians(CGFloat(value))
    }

    /// The same line turned by at most a quarter, so text along it is never upside down.
    static func upright(_ radians: CGFloat) -> CGFloat { remainder(radians, .pi) }
}

extension RulerEdge {
    /// Distance between the drawing edges on screen, in view points, at any zoom.
    static let bodyHeight: CGFloat = 88

    /// A level ruler for the given zoom of the main canvas.
    static func level(at center: CGPoint, zoom: CGFloat) -> RulerEdge {
        RulerEdge(center: center, angle: 0, thickness: bodyHeight / zoom)
    }

    var direction: CGVector { CGVector(dx: cos(angle), dy: sin(angle)) }

    /// Distances from the centre along and across the ruler.
    func local(_ p: CGPoint) -> CGPoint {
        let d = direction, dx = p.x - center.x, dy = p.y - center.y
        return CGPoint(x: dx * d.dx + dy * d.dy, y: dy * d.dx - dx * d.dy)
    }

    func point(along: CGFloat) -> CGPoint {
        CGPoint(x: center.x + direction.dx * along, y: center.y + direction.dy * along)
    }

    func contains(_ p: CGPoint, length: CGFloat) -> Bool {
        let p = local(p)
        return abs(p.x) <= length / 2 && abs(p.y) <= thickness / 2
    }

    /// Part of the ruler's length, measured from its centre, that can cross `rect`.
    func span(of rect: CGRect) -> ClosedRange<CGFloat> {
        let along = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                     CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)].map { local($0).x }
        return (along.min() ?? 0)...(along.max() ?? 0)
    }

    /// Turned around `pivot` and then moved.
    func moved(by delta: CGVector, rotation: CGFloat, around pivot: CGPoint) -> RulerEdge {
        let dx = center.x - pivot.x, dy = center.y - pivot.y
        let turned = CGPoint(x: pivot.x + dx * cos(rotation) - dy * sin(rotation),
                             y: pivot.y + dx * sin(rotation) + dy * cos(rotation))
        return RulerEdge(center: CGPoint(x: turned.x + delta.dx, y: turned.y + delta.dy),
                         angle: angle + rotation, thickness: thickness)
    }

    func with(center: CGPoint? = nil, angle: CGFloat? = nil, thickness: CGFloat? = nil) -> RulerEdge {
        RulerEdge(center: center ?? self.center, angle: angle ?? self.angle,
                  thickness: thickness ?? self.thickness)
    }
}
