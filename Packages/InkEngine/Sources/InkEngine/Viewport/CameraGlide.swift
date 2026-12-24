import CoreContracts
import CoreGraphics
import Foundation

/// Lets the shown transform catch up with one that has already changed.
///
/// Holds only the difference between the two, which dies away. The target may keep moving
/// meanwhile, and a finger that moves it is followed one to one.
public struct CameraGlide: Equatable, Sendable {
    /// Change per second of a transform, or of the difference between two.
    struct Speed: Equatable, Sendable {
        var zoom: CGFloat = 0
        var x: CGFloat = 0
        var y: CGFloat = 0
    }

    public static let frequency: CGFloat = 20

    private let zoom: Spring
    private let x: Spring
    private let y: Spring
    private let start: TimeInterval

    init(from shown: PageTransform, to target: PageTransform, speed: Speed, at time: TimeInterval,
         frequency: CGFloat = CameraGlide.frequency) {
        zoom = Spring(displacement: shown.zoom - target.zoom, velocity: speed.zoom, frequency: frequency)
        x = Spring(displacement: shown.origin.x - target.origin.x, velocity: speed.x, frequency: frequency)
        y = Spring(displacement: shown.origin.y - target.origin.y, velocity: speed.y, frequency: frequency)
        start = time
    }

    /// Takes over the speed of a glide it interrupts, so the movement has no corner. From rest,
    /// every point that is in the same place in both transforms stays there all the way.
    public init(from shown: PageTransform, to target: PageTransform, at time: TimeInterval,
                after previous: CameraGlide? = nil, frequency: CGFloat = CameraGlide.frequency) {
        self.init(from: shown, to: target, speed: previous?.speed(at: time) ?? Speed(), at: time,
                  frequency: frequency)
    }

    /// What to show while the target is `target`.
    public func applied(to target: PageTransform, at time: TimeInterval) -> PageTransform {
        let t = CGFloat(time - start)
        return PageTransform(zoom: max(target.zoom + zoom.value(at: t), 0.01),
                             origin: CGPoint(x: target.origin.x + x.value(at: t),
                                             y: target.origin.y + y.value(at: t)))
    }

    /// True once the rest of the way is too small to see.
    public func isAtRest(at time: TimeInterval) -> Bool {
        let t = CGFloat(time - start)
        // A page is roughly a thousand points long.
        return zoom.isAtRest(at: t, tolerance: 0.00025) && x.isAtRest(at: t, tolerance: 0.25)
            && y.isAtRest(at: t, tolerance: 0.25)
    }

    func speed(at time: TimeInterval) -> Speed {
        let t = CGFloat(time - start)
        return Speed(zoom: zoom.velocity(at: t), x: x.velocity(at: t), y: y.velocity(at: t))
    }
}

/// How a pinch that is still moving when the fingers lift comes to rest.
enum PinchRules {
    /// Relative zoom change per second. Slower ones count as a deliberate stop.
    static let slowest: CGFloat = 0.3
    /// A page almost shown whole is meant to be shown whole.
    static let fitReach: CGFloat = 1.04

    /// The change per second to carry on with. Limited to what adds or removes a quarter.
    static func rate(velocity: CGFloat, scale: CGFloat) -> CGFloat {
        guard velocity.isFinite, scale.isFinite, scale > 0 else { return 0 }
        let rate = velocity / scale
        guard abs(rate) > slowest else { return 0 }
        let most = CameraGlide.frequency / 4
        return min(max(rate, -most), most)
    }

    static func restingZoom(from zoom: CGFloat, rate: CGFloat, in geometry: ViewportGeometry) -> CGFloat {
        let target = geometry.clampedZoom(zoom * (1 + rate / CameraGlide.frequency))
        return target < geometry.fitPageZoom * fitReach ? geometry.fitPageZoom : target
    }
}
