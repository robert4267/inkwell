import CoreContracts
import CoreGraphics
import Foundation

/// A finished stroke that goes once around something. Nothing changes until the user taps inside.
public struct EncircledContent: Equatable, Sendable {
    public let loop: StrokeID
    /// The loop as a closed lasso path.
    public let path: [CGPoint]
    /// What a lasso along the loop selects. The loop itself is not part of it.
    public let selection: PageSelection

    public init(loop: StrokeID, path: [CGPoint], selection: PageSelection) {
        self.loop = loop
        self.path = path
        self.selection = selection
    }

    public func contains(_ point: CGPoint) -> Bool { WindingRegion(path)?.contains(point) ?? false }

    /// Inside, or on the drawn line and up to `reach` from it.
    public func contains(_ point: CGPoint, orWithin reach: CGFloat) -> Bool {
        if contains(point) { return true }
        let place = PlaneMath.vector(point), line = path.map { PlaneMath.vector($0) }
        return zip(line, line.dropFirst()).contains { PlaneMath.distance(from: place, toSegment: $0, $1) <= Double(reach) }
    }
}

public struct LoopDetector: Sendable {
    /// A touch that lands later than this after the loop was drawn is an ordinary one. Seconds.
    public static let tapWindow = 2.0
    /// Diagonal in page points. Smaller loops are letters.
    static let smallestLoop = 24.0
    /// Area compared with a circle of the same length. A flat loop around a long word is near 0.3.
    static let smallestRoundness = 0.2
    /// How far the total turning may be from one full turn, radians.
    static let turningTolerance = 1.2

    private let lasso = LassoTool()

    public init() {}

    /// Nil unless `stroke` is a closed loop around something the settings allow to select.
    public func encircled(by stroke: Stroke, in page: PageDocument,
                          settings: LassoSettings = LassoSettings()) -> EncircledContent? {
        guard stroke.style.tool != .highlighter, stroke.style.tool != .tape else { return nil }
        let raw = stroke.points.filter { $0.x.isFinite && $0.y.isFinite }.map { PlaneMath.vector($0) }
        guard raw.count >= 8, PlaneMath.diagonal(raw) >= Self.smallestLoop else { return nil }
        let even = PlaneMath.resample(PlaneMath.withoutRests(raw), count: 128)
        guard let loop = PlaneMath.closedLoop(even) else { return nil }
        let turning = abs(PlaneMath.turning(ofLoop: loop))
        guard abs(turning - 2 * Double.pi) <= Self.turningTolerance else { return nil }

        var area = 0.0
        for (a, b) in zip(loop, loop.dropFirst()) { area += PlaneMath.cross(a - loop[0], b - loop[0]) / 2 }
        let length = PlaneMath.pathLength(loop)
        guard 4 * Double.pi * abs(area) >= Self.smallestRoundness * length * length else { return nil }

        let path = loop.map { PlaneMath.cgPoint($0) }
        let others = PageDocument(id: page.id, size: page.size, paper: page.paper, items: page.items,
                                  strokes: page.strokes.filter { $0.id != stroke.id })
        let selection = lasso.select(in: others, path: path,
                                     settings: LassoSettings(shape: .freehand, filter: settings.filter))
        return selection.isEmpty ? nil : EncircledContent(loop: stroke.id, path: path, selection: selection)
    }
}
