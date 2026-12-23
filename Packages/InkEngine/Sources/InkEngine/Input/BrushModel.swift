import CoreContracts
import Foundation
import simd

/// Turns raw samples into smoothed cross-sections, one per sample.
/// Every filter only looks backwards, so a section never changes once a later sample exists.
struct BrushModel {
    struct Section {
        var position: SIMD2<Float>
        let halfWidth: Float
        let angle: Float
        let opacity: Float
    }

    struct Taper {
        /// Page points. 0 means no taper.
        let length: Float
        /// Width multiplier at the very tip.
        let tip: Float

        static let none = Taper(length: 0, tip: 1)

        /// `progress` runs from 0 at the tip to 1 at full width.
        func factor(_ progress: Float) -> Float {
            tip + (1 - tip) * progress * (2 - progress)
        }
    }

    private enum NibAngle {
        case fixed(Float), azimuth, roll
    }

    let nominal: Float
    /// Short axis over long axis.
    let thicknessRatio: Float
    let startTaper: Taper
    let endTaper: Taper
    private let nibAngle: NibAngle
    private let pressureGain: Float
    private let speedThinning: Float
    private let tiltGain: Float
    private let opacityGain: Float
    /// Position filter time constant for a resting pencil, seconds.
    private let smoothingTime: Float

    init(_ style: InkStyle) {
        let sharpness = Self.unit(style.tipSharpness)
        let sensitivity = Self.unit(style.pressureSensitivity)
        let stabilization = Self.unit(style.stabilization)
        let width = max(style.width, 0.01)
        let speedGain: Float = style.adjustsWidthBySpeed ? 0.4 : 0

        var ratio: Float = 1
        var start = Taper.none
        var end = Taper.none
        var pressure: Float = 0
        var speed: Float = 0
        var tilt: Float = 0
        var opacity: Float = 0
        switch style.tool {
        case .fountainPen:
            ratio = 1 - 0.8 * Self.unit(style.tipFlatness)
            start = Taper(length: width * (0.5 + 1.5 * sharpness), tip: 1 - 0.7 * sharpness)
            end = Taper(length: width * (0.5 + 2 * sharpness), tip: 1 - 0.8 * sharpness)
            pressure = 1.6 * sensitivity
            speed = 0.18 + speedGain
        case .ballPen:
            pressure = 0.3 * sensitivity
            speed = speedGain
        case .brushPen:
            ratio = 1 - 0.8 * Self.unit(style.tipFlatness)
            start = Taper(length: width * (1.5 + 4 * sharpness), tip: 0.6 - 0.45 * sharpness)
            end = Taper(length: width * (2 + 6 * sharpness), tip: 0.5 - 0.35 * sharpness)
            pressure = 2.8 * sensitivity
            speed = speedGain
        case .pencil:
            pressure = 0.4 * sensitivity
            speed = speedGain
            tilt = 1
            opacity = 0.6 + 1.2 * sensitivity
        case .highlighter:
            ratio = 0.3
        case .tape:
            break
        }
        nominal = width / 2
        thicknessRatio = ratio
        startTaper = start
        endTaper = end
        pressureGain = pressure
        speedThinning = speed
        tiltGain = tilt
        opacityGain = opacity
        smoothingTime = 0.03 * stabilization + 0.12 * stabilization * stabilization

        if ratio == 1 {
            nibAngle = .fixed(0)
        } else if style.reactsToRoll {
            nibAngle = .roll
        } else if style.tool == .highlighter {
            // Upright, so a line across text gets the full width.
            nibAngle = .fixed(.pi / 2)
        } else {
            nibAngle = .azimuth
        }
    }

    func sections(for points: [StrokePoint]) -> [Section] {
        guard let first = points.first, let last = points.last else { return [] }
        var result: [Section] = []
        result.reserveCapacity(points.count)

        var previous = first
        var position = SIMD2<Float>(first.x, first.y)
        var pressure = Self.unit(first.force)
        var tilt = Self.tilt(first.altitude)
        var angle = targetAngle(first)
        var speed: Float = 0
        var pace: Float = 0
        result.append(section(at: position, pressure: pressure, tilt: tilt, angle: angle, pace: pace))

        for point in points.dropFirst() {
            let dt = Self.interval(from: previous.timestamp, to: point.timestamp)
            let raw = SIMD2<Float>(point.x, point.y)
            let travelled = simd_distance(raw, SIMD2<Float>(previous.x, previous.y))
            speed += Self.blend(dt, 0.03) * (travelled / dt - speed)
            pace += Self.blend(dt, 0.06) * (speed - pace)

            // Dividing by speed bounds the lag to a fixed distance however fast the pencil moves.
            let follow = Self.blend(dt, smoothingTime / (1 + speed / 60))
            position += (raw - position) * follow

            pressure += Self.blend(dt, 0.02) * (Self.unit(point.force) - pressure)
            tilt += Self.blend(dt, 0.04) * (Self.tilt(point.altitude) - tilt)
            // A nib looks the same turned half way round, so take the shorter way.
            let turn = (targetAngle(point) - angle).remainder(dividingBy: Float.pi)
            angle += Self.blend(dt, 0.03) * turn

            result.append(section(at: position, pressure: pressure, tilt: tilt, angle: angle, pace: pace))
            previous = point
        }
        result[result.count - 1].position = SIMD2<Float>(last.x, last.y)
        return result
    }

    func node(at position: SIMD2<Float>, halfWidth: Float, angle: Float, opacity: Float,
              distance: Float, source: Float) -> InkNode {
        let bounded = min(max(halfWidth, nominal * 0.15), nominal * 2)
        let long = max(bounded, 0.05)
        return InkNode(x: position.x, y: position.y, halfWidth: long,
                       halfThickness: max(long * thicknessRatio, 0.05),
                       angle: angle, opacity: opacity, distance: distance, source: source)
    }

    private func section(at position: SIMD2<Float>, pressure: Float, tilt: Float,
                         angle: Float, pace: Float) -> Section {
        // Ordinary writing is about a quarter of the pencil's full force; the curve
        // spreads that light range out, and `offset` is 0 there.
        let offset: Float = powf(pressure, 0.6) - 0.435
        var factor: Float = 1 + pressureGain * offset
        factor *= 1 - speedThinning * pace / (pace + 400)
        factor *= 1 + tiltGain * tilt
        factor = min(max(factor, 0.15), 2)
        let opacity: Float = opacityGain == 0 ? 1 : min(max(0.7 + opacityGain * offset, 0.12), 1)
        return Section(position: position, halfWidth: nominal * factor, angle: angle, opacity: opacity)
    }

    private func targetAngle(_ point: StrokePoint) -> Float {
        switch nibAngle {
        case .fixed(let angle): return angle
        case .azimuth: return point.azimuth + Float.pi / 2
        case .roll: return point.rollAngle + Float.pi / 2
        }
    }

    /// 0 when held normally, 1 when laid over for shading.
    private static func tilt(_ altitude: Float) -> Float { unit((0.9 - altitude) / 0.5) }

    private static func unit(_ value: Float) -> Float { value > 0 ? min(value, 1) : 0 }

    /// How far a low-pass filter moves towards its input in `dt` seconds.
    private static func blend(_ dt: Float, _ timeConstant: Float) -> Float { dt / (dt + timeConstant) }

    private static func interval(from start: TimeInterval, to end: TimeInterval) -> Float {
        let elapsed = end - start
        return elapsed > 0 ? Float(min(max(elapsed, 0.001), 0.1)) : 1 / 240
    }
}
