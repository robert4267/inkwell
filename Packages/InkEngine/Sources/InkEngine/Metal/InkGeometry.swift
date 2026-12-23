import CoreContracts
import CoreGraphics
import simd

/// Half-open rectangle of whole pixels.
struct PixelRect: Equatable, Sendable {
    var x0: Int
    var y0: Int
    var x1: Int
    var y1: Int

    var width: Int { x1 - x0 }
    var height: Int { y1 - y0 }
    var isEmpty: Bool { x1 <= x0 || y1 <= y0 }

    func intersection(_ other: PixelRect) -> PixelRect {
        PixelRect(x0: max(x0, other.x0), y0: max(y0, other.y0),
                  x1: min(x1, other.x1), y1: min(y1, other.y1))
    }

    var simd: SIMD4<Float> { SIMD4(Float(x0), Float(y0), Float(x1), Float(y1)) }

    /// Index of the first pixel whose centre is at or after `edge`.
    static func firstPixel(from edge: Double) -> Int { whole((edge - 0.5).rounded(.up)) }

    static func whole(_ value: Double) -> Int { Int(min(max(value, -1e9), 1e9)) }
}

/// Maps page points to target pixels.
struct InkProjection: Sendable {
    let scale: Double
    let offset: SIMD2<Double>

    /// Pixels touched by a page-space box (min x, min y, max x, max y), with room for antialiasing.
    func pixels(_ box: SIMD4<Float>) -> PixelRect {
        guard box.x <= box.z, box.y <= box.w else { return PixelRect(x0: 0, y0: 0, x1: 0, y1: 0) }
        let x0 = Double(box.x) * scale + offset.x
        let y0 = Double(box.y) * scale + offset.y
        let x1 = Double(box.z) * scale + offset.x
        let y1 = Double(box.w) * scale + offset.y
        return PixelRect(x0: PixelRect.whole(x0.rounded(.down)) - 1,
                         y0: PixelRect.whole(y0.rounded(.down)) - 1,
                         x1: PixelRect.whole(x1.rounded(.up)) + 1,
                         y1: PixelRect.whole(y1.rounded(.up)) + 1)
    }
}

/// What one frame looks at.
struct InkViewport: Sendable {
    let width: Int
    let height: Int
    let scale: Double
    let zoom: Double
    let projection: InkProjection
    let pageRect: PixelRect

    init(width: Int, height: Int, scale: CGFloat, transform: PageTransform, pageSize: CGSize) {
        self.width = width
        self.height = height
        self.scale = Double(scale)
        zoom = Double(transform.zoom)
        let perPoint = Double(transform.zoom * scale)
        // Whole-pixel offsets let tiles at matching zoom copy texel for pixel.
        let x = Double(transform.origin.x * scale).rounded()
        let y = Double(transform.origin.y * scale).rounded()
        projection = InkProjection(scale: perPoint, offset: SIMD2(x, y))
        pageRect = PixelRect(x0: PixelRect.whole(x), y0: PixelRect.whole(y),
                             x1: PixelRect.whole((x + Double(pageSize.width) * perPoint).rounded()),
                             y1: PixelRect.whole((y + Double(pageSize.height) * perPoint).rounded()))
    }

    /// The part of the page inside the target.
    var visible: PixelRect {
        pageRect.intersection(PixelRect(x0: 0, y0: 0, x1: width, y1: height))
    }

    var target: SIMD4<Float> { SIMD4(Float(width), Float(height), 0, 0) }
}

enum InkLayer: UInt8, Sendable, CaseIterable {
    case highlighter
    case ink
}

struct TileKey: Hashable, Sendable {
    /// Texture side in pixels.
    static let side = 512
    /// Neighbouring tiles overlap by one pixel on each side, so filtering never shows a seam.
    static let stride = 510

    let layer: InkLayer
    /// Tile pixels per page point.
    let density: Double
    let column: Int
    let row: Int

    /// Maps page points to this tile's pixels.
    var projection: InkProjection {
        InkProjection(scale: density,
                      offset: SIMD2(Double(1 - column * TileKey.stride),
                                    Double(1 - row * TileKey.stride)))
    }

    /// Page-space box covered by the texture, slightly enlarged.
    var box: SIMD4<Float> {
        let x = Double(column * TileKey.stride - 3) / density
        let y = Double(row * TileKey.stride - 3) / density
        let extent = Double(TileKey.side + 4) / density
        return SIMD4(Float(x), Float(y), Float(x + extent), Float(y + extent))
    }
}

/// Where the tiles of one zoom tier fall on the target.
struct TileGrid {
    static let tiers = [1, 2, 4]

    let density: Double
    /// Target pixels per tile pixel.
    let magnification: Double
    private let offset: SIMD2<Double>

    init(_ view: InkViewport, tier: Int) {
        density = view.scale * Double(tier)
        let ratio = view.projection.scale / density
        magnification = abs(ratio - 1) < 1e-6 ? 1 : ratio
        offset = view.projection.offset
    }

    private var span: Double { Double(TileKey.stride) * magnification }

    func rect(_ key: TileKey) -> PixelRect {
        PixelRect(x0: PixelRect.firstPixel(from: offset.x + Double(key.column) * span),
                  y0: PixelRect.firstPixel(from: offset.y + Double(key.row) * span),
                  x1: PixelRect.firstPixel(from: offset.x + Double(key.column + 1) * span),
                  y1: PixelRect.firstPixel(from: offset.y + Double(key.row + 1) * span))
    }

    /// Shader parameters that turn a target pixel into a tile texel.
    func texelMap(_ key: TileKey) -> SIMD4<Float> {
        SIMD4(Float(offset.x + Double(key.column) * span),
              Float(offset.y + Double(key.row) * span),
              Float(1 / magnification), 0)
    }

    func keys(_ layer: InkLayer, in area: PixelRect) -> [TileKey] {
        guard !area.isEmpty else { return [] }
        let firstColumn = max(0, PixelRect.whole(((Double(area.x0) - offset.x) / span).rounded(.down)))
        let firstRow = max(0, PixelRect.whole(((Double(area.y0) - offset.y) / span).rounded(.down)))
        let lastColumn = PixelRect.whole(((Double(area.x1) - offset.x) / span).rounded(.down))
        let lastRow = PixelRect.whole(((Double(area.y1) - offset.y) / span).rounded(.down))
        guard firstColumn <= lastColumn, firstRow <= lastRow else { return [] }
        var result: [TileKey] = []
        for row in firstRow...lastRow {
            for column in firstColumn...lastColumn {
                let key = TileKey(layer: layer, density: density, column: column, row: row)
                if !rect(key).intersection(area).isEmpty { result.append(key) }
            }
        }
        return result
    }
}

func boxesTouch(_ a: SIMD4<Float>, _ b: SIMD4<Float>) -> Bool {
    a.x <= b.z && b.x <= a.z && a.y <= b.w && b.y <= a.w
}
