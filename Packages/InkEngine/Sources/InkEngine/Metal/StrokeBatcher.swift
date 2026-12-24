import CoreContracts
import simd

/// Places rectangles left to right in rows, one pixel apart.
struct ShelfPacker {
    let side: Int
    private var x = 0
    private var y = 0
    private var rowHeight = 0

    init(side: Int) { self.side = side }

    mutating func place(width: Int, height: Int) -> (x: Int, y: Int)? {
        if x + width > side {
            x = 0
            y += rowHeight + 1
            rowHeight = 0
        }
        guard x + width <= side, y + height <= side else { return nil }
        defer {
            x += width + 1
            rowHeight = max(rowHeight, height)
        }
        return (x, y)
    }
}

/// Collects strokes for one target. Each stroke gets its own atlas rectangle where coverage
/// accumulates with max blending, so it never darkens where it crosses itself. A stencil buffer
/// would also stop double blending, but it decides per whole pixel and loses antialiasing.
struct StrokeBatcher {
    struct Draw {
        let firstNode: Int
        let segments: Int
        let uniforms: Int
    }

    struct Batch {
        var draws: Range<Int>
        var composites: Range<Int>
    }

    private(set) var nodes: [InkNodeGPU] = []
    private(set) var uniforms: [CoverageUniforms] = []
    private(set) var draws: [Draw] = []
    private(set) var composites: [CompositeInstance] = []
    private(set) var batches: [Batch] = []
    /// Composites from here on belong to the ink layer.
    private(set) var inkStart = 0

    private let atlasSide: Int
    /// Larger strokes are split into several exact pieces.
    private let largestPiece: Int
    private var packer: ShelfPacker
    private var runs: [Range<Int>] = []

    init(atlasSide: Int) {
        self.atlasSide = atlasSide
        largestPiece = atlasSide - 2
        packer = ShelfPacker(side: atlasSide)
    }

    mutating func beginInk() { inkStart = composites.count }

    /// `placement` shows the stroke away from where it is stored. Its nodes stay as they are.
    mutating func add(_ shaped: ShapedStroke, color: SIMD4<Float>, projection: InkProjection,
                      clip: PixelRect, placement: InkPlacement? = nil) {
        let box = placement?.box(of: shaped) ?? shaped.box
        let area = projection.pixels(box).intersection(clip)
        guard !area.isEmpty else { return }
        for y in stride(from: area.y0, to: area.y1, by: largestPiece) {
            for x in stride(from: area.x0, to: area.x1, by: largestPiece) {
                let piece = PixelRect(x0: x, y0: y,
                                      x1: min(x + largestPiece, area.x1),
                                      y1: min(y + largestPiece, area.y1))
                addPiece(shaped, color: color, projection: projection, rect: piece,
                         box: box, placement: placement)
            }
        }
    }

    private mutating func addPiece(_ shaped: ShapedStroke, color: SIMD4<Float>,
                                   projection: InkProjection, rect: PixelRect,
                                   box: SIMD4<Float>, placement: InkPlacement?) {
        findRuns(shaped, projection: projection, rect: rect, box: box, placement: placement)
        guard !runs.isEmpty, let slot = place(rect) else { return }

        let shift = SIMD2<Double>(Double(slot.x - rect.x0), Double(slot.y - rect.y0))
        let style = shaped.stroke.style
        var linear = SIMD4<Double>(projection.scale, 0, 0, projection.scale)
        var offset = projection.offset + shift
        if let placement {
            linear = placement.linear * projection.scale
            offset += placement.shift * projection.scale
        }
        let widthScale = projection.scale * (placement?.widthScale ?? 1)
        let dash = StrokeBatcher.dash(style)
        uniforms.append(CoverageUniforms(
            clip: SIMD4(Float(slot.x), Float(slot.y),
                        Float(slot.x + rect.width), Float(slot.y + rect.height)),
            linear: SIMD4<Float>(linear),
            place: SIMD4(Float(offset.x), Float(offset.y), Float(atlasSide), Float(widthScale)),
            pattern: SIMD4(dash.x, dash.y, placement?.isMirrored == true ? -1 : 1,
                           placement?.turn ?? 0)))
        for run in runs {
            draws.append(Draw(firstNode: nodes.count, segments: run.count, uniforms: uniforms.count - 1))
            nodes.append(contentsOf: shaped.nodes[run.lowerBound...run.upperBound])
        }
        composites.append(CompositeInstance(
            rect: rect.simd, color: color,
            map: SIMD4(Float(shift.x), Float(shift.y), 0, 0),
            page: SIMD4(Float(1 / projection.scale), Float(projection.offset.x),
                        Float(projection.offset.y), style.tool == .pencil ? 1 : 0)))
        let last = batches.count - 1
        batches[last].draws = batches[last].draws.lowerBound..<draws.count
        batches[last].composites = batches[last].composites.lowerBound..<composites.count
    }

    private mutating func place(_ rect: PixelRect) -> (x: Int, y: Int)? {
        if !batches.isEmpty, let slot = packer.place(width: rect.width, height: rect.height) {
            return slot
        }
        packer = ShelfPacker(side: atlasSide)
        batches.append(Batch(draws: draws.count..<draws.count,
                             composites: composites.count..<composites.count))
        return packer.place(width: rect.width, height: rect.height)
    }

    /// Finds the stretches of segments that can touch `rect`.
    private mutating func findRuns(_ shaped: ShapedStroke, projection: InkProjection, rect: PixelRect,
                                   box: SIMD4<Float>, placement: InkPlacement?) {
        runs.removeAll(keepingCapacity: true)
        let segments = shaped.nodes.count - 1
        guard segments > 0 else { return }
        let margin = 2.0
        let area = SIMD4<Float>(
            Float((Double(rect.x0) - margin - projection.offset.x) / projection.scale),
            Float((Double(rect.y0) - margin - projection.offset.y) / projection.scale),
            Float((Double(rect.x1) + margin - projection.offset.x) / projection.scale),
            Float((Double(rect.y1) + margin - projection.offset.y) / projection.scale))
        if box.x >= area.x && box.y >= area.y && box.z <= area.z && box.w <= area.w {
            runs.append(0..<segments)
            return
        }
        let allowedGap = 8
        var start = -1
        var last = -1
        for i in 0..<segments {
            var a = shaped.nodes[i].shape
            var b = shaped.nodes[i + 1].shape
            if let placement {
                a = placement.place(a)
                b = placement.place(b)
            }
            let radius = max(max(a.z, a.w), max(b.z, b.w))
            guard min(a.x, b.x) - radius <= area.z, max(a.x, b.x) + radius >= area.x,
                  min(a.y, b.y) - radius <= area.w, max(a.y, b.y) + radius >= area.y else { continue }
            if start < 0 {
                start = i
            } else if i - last > allowedGap {
                runs.append(start..<last + 1)
                start = i
            }
            last = i
        }
        if start >= 0 { runs.append(start..<last + 1) }
    }

    /// Dash period and length in page points, zero when solid.
    private static func dash(_ style: InkStyle) -> SIMD2<Float> {
        let width = max(style.width, 0.1)
        switch style.pattern {
        case .solid: return .zero
        case .dashed: return SIMD2(width * 4, width * 2)
        case .dotted: return SIMD2(width * 2, 0)
        }
    }
}
