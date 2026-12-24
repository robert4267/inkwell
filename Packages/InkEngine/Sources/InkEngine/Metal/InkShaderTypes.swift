import CoreContracts
import simd

// Layouts mirror Shaders/Ink.metal. SIMD4 members keep both sides free of hidden padding.

/// Stride 32.
struct InkNodeGPU: Sendable {
    /// x, y, half width, half thickness.
    var shape: SIMD4<Float>
    /// Angle, opacity, distance, unused.
    var extra: SIMD4<Float>

    init(_ node: InkNode) {
        shape = SIMD4(node.x, node.y, max(node.halfWidth, 0), max(node.halfThickness, 0))
        extra = SIMD4(node.angle, node.opacity, node.distance, 0)
    }

    var isFinite: Bool {
        shape.x.isFinite && shape.y.isFinite && shape.z.isFinite && shape.w.isFinite
            && extra.x.isFinite && extra.y.isFinite && extra.z.isFinite
    }
}

/// Stride 64.
struct CoverageUniforms {
    var clip: SIMD4<Float>
    /// Page points to atlas pixels: first column, then second column.
    var linear: SIMD4<Float>
    /// Offset x, offset y, atlas side, half-width scale.
    var place: SIMD4<Float>
    /// Dash period, dash length, tip angle sign, tip angle offset.
    var pattern: SIMD4<Float>
}

/// Stride 64.
struct CompositeInstance {
    var rect: SIMD4<Float>
    var color: SIMD4<Float>
    var map: SIMD4<Float>
    var page: SIMD4<Float>
}

/// Stride 48.
struct QuadUniforms {
    var rect: SIMD4<Float>
    var params: SIMD4<Float>
    var target: SIMD4<Float>
}

/// Paper colours and how highlighter behaves on each.
enum InkPalette {
    /// Rounded to whole 8-bit steps, so CoreGraphics and Metal land on the same value.
    static func fill(_ paper: Paper) -> SIMD4<Float> {
        let bytes = fillBytes(paper)
        return SIMD4<Float>(Float(bytes.x) / 255, Float(bytes.y) / 255, Float(bytes.z) / 255, 1)
    }

    /// Red, green, blue.
    static func fillBytes(_ paper: Paper) -> SIMD3<UInt8> {
        func byte(_ value: Float) -> UInt8 { UInt8((min(max(value, 0), 1) * 255).rounded()) }
        let color = paper.background
        return SIMD3(byte(color.red), byte(color.green), byte(color.blue))
    }

    /// The area around the page.
    static func desk(_ paper: Paper) -> SIMD4<Float> {
        paper.isDark ? SIMD4(0.05, 0.05, 0.06, 1) : SIMD4(0.91, 0.91, 0.93, 1)
    }

    /// Premultiplied colour for a stroke. On dark paper a highlight is lifted towards white and
    /// held to moderate strength, so it shows up while light ink over it stays readable.
    static func strokeColor(_ style: InkStyle, on paper: Paper) -> SIMD4<Float> {
        let isHighlighter = style.tool.rendersUnderInk
        let color = isHighlighter ? style.color : style.color.adapted(toDarkPaper: paper.isDark)
        var rgb = SIMD3<Float>(color.red, color.green, color.blue)
        var alpha = min(max(color.alpha, 0), 1)
        if isHighlighter && paper.isDark {
            rgb = rgb * 0.8 + SIMD3<Float>(repeating: 0.2)
            alpha = min(max(alpha * 0.7, 0.3), 0.42)
        }
        return SIMD4(rgb * alpha, alpha)
    }
}
