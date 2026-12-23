import CoreGraphics

/// One cross-section of a drawn stroke, in page space.
public struct InkNode: Equatable, Sendable {
    public let x: Float
    public let y: Float
    /// Half the tip's long axis.
    public let halfWidth: Float
    /// Half the tip's short axis. Equal to `halfWidth` for a round tip.
    public let halfThickness: Float
    /// Direction of the long axis, radians.
    public let angle: Float
    /// 0...1, multiplies the colour's alpha.
    public let opacity: Float
    /// Length along the stroke, for dashes and texture.
    public let distance: Float
    /// Fractional index into the stroke's points. 2.5 is halfway between points 2 and 3.
    public let source: Float

    public init(x: Float, y: Float, halfWidth: Float, halfThickness: Float,
                angle: Float, opacity: Float, distance: Float, source: Float) {
        self.x = x
        self.y = y
        self.halfWidth = halfWidth
        self.halfThickness = halfThickness
        self.angle = angle
        self.opacity = opacity
        self.distance = distance
        self.source = source
    }

    public var location: CGPoint { CGPoint(x: CGFloat(x), y: CGFloat(y)) }
}
