import CoreGraphics
import Foundation

/// One pencil sample in canonical page space.
public struct StrokePoint: Equatable, Sendable, Codable {
    public let x: Float
    public let y: Float
    /// Normalised pressure, 0...1.
    public let force: Float
    /// Radians. 0 is flat on the glass, pi/2 is upright.
    public let altitude: Float
    /// Radians, in page space.
    public let azimuth: Float
    /// Apple Pencil Pro barrel roll, radians. 0 when unsupported.
    public let rollAngle: Float
    /// Monotonic seconds (`UITouch.timestamp` clock).
    public let timestamp: TimeInterval

    public init(x: Float, y: Float, force: Float, altitude: Float,
                azimuth: Float, rollAngle: Float, timestamp: TimeInterval) {
        self.x = x
        self.y = y
        self.force = force
        self.altitude = altitude
        self.azimuth = azimuth
        self.rollAngle = rollAngle
        self.timestamp = timestamp
    }

    public var location: CGPoint { CGPoint(x: CGFloat(x), y: CGFloat(y)) }
}

/// Raw values are persisted. Never renumber or reuse one.
public enum InkTool: UInt8, Sendable, Codable, CaseIterable {
    case fountainPen = 1
    case ballPen = 2
    case brushPen = 3
    case pencil = 4
    case highlighter = 5
    case tape = 6

    /// Highlighter is composited behind ink and PDF text.
    public var rendersUnderInk: Bool { self == .highlighter }
}

public enum StrokePattern: UInt8, Sendable, Codable, CaseIterable {
    case solid = 1
    case dashed = 2
    case dotted = 3
}

/// Straight (non-premultiplied) sRGB.
public struct InkColor: Hashable, Sendable, Codable {
    public let red: Float
    public let green: Float
    public let blue: Float
    public let alpha: Float

    public init(red: Float, green: Float, blue: Float, alpha: Float = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public static let black = InkColor(red: 0, green: 0, blue: 0)
    public static let white = InkColor(red: 1, green: 1, blue: 1)

    /// Rough perceived brightness, 0...1.
    public var luminance: Float { 0.299 * red + 0.587 * green + 0.114 * blue }

    /// The colour to draw with. Near-black ink turns light on dark paper and near-white ink turns
    /// dark on light paper, so writing stays readable when the paper changes. Stored ink never changes.
    public func adapted(toDarkPaper dark: Bool) -> InkColor {
        let spread = max(red, green, blue) - min(red, green, blue)
        guard spread < 0.12, dark ? luminance < 0.25 : luminance > 0.85 else { return self }
        return InkColor(red: 1 - red, green: 1 - green, blue: 1 - blue, alpha: alpha)
    }
}

public struct InkStyle: Hashable, Sendable, Codable {
    public let tool: InkTool
    public let color: InkColor
    /// Nominal width in page points.
    public let width: Float
    public let pattern: StrokePattern
    /// The sliders below are all 0...1.
    public let tipSharpness: Float
    public let pressureSensitivity: Float
    public let tipFlatness: Float
    public let stabilization: Float
    public let reactsToRoll: Bool
    public let adjustsWidthBySpeed: Bool

    public init(tool: InkTool, color: InkColor, width: Float,
                pattern: StrokePattern = .solid,
                tipSharpness: Float = 0.5, pressureSensitivity: Float = 0.5,
                tipFlatness: Float = 0, stabilization: Float = 0.2,
                reactsToRoll: Bool = false, adjustsWidthBySpeed: Bool = false) {
        self.tool = tool
        self.color = color
        self.width = width
        self.pattern = pattern
        self.tipSharpness = tipSharpness
        self.pressureSensitivity = pressureSensitivity
        self.tipFlatness = tipFlatness
        self.stabilization = stabilization
        self.reactsToRoll = reactsToRoll
        self.adjustsWidthBySpeed = adjustsWidthBySpeed
    }
}

public struct Stroke: Identifiable, Equatable, Sendable, Codable {
    public let id: StrokeID
    public let style: InkStyle
    public let points: [StrokePoint]

    public init(id: StrokeID = StrokeID(), style: InkStyle, points: [StrokePoint]) {
        self.id = id
        self.style = style
        self.points = points
    }

    /// Centreline bounds grown by the nominal half width. Nil for an empty stroke.
    public var bounds: CGRect? {
        guard let first = points.first else { return nil }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        let r = CGFloat(style.width / 2)
        return CGRect(x: CGFloat(minX), y: CGFloat(minY),
                      width: CGFloat(maxX - minX), height: CGFloat(maxY - minY))
            .insetBy(dx: -r, dy: -r)
    }
}
