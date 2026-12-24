import CoreContracts
import CoreGraphics

extension CGColor {
    /// `hex` is 0xRRGGBB in sRGB.
    static func library(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
}

extension CoverDesign.Tint {
    /// The cover itself, a lighter and a darker tone.
    var shades: (base: UInt32, light: UInt32, deep: UInt32) {
        switch self {
        case .navy: (0x1f3f66, 0x5c86b8, 0x122842)
        case .teal: (0x1c7a78, 0x6fc0b8, 0x0f4c4b)
        case .forest: (0x2f6b45, 0x8bbd8f, 0x1b4229)
        case .mustard: (0xd79a1e, 0xf5d27a, 0x9a6a0c)
        case .coral: (0xe2664f, 0xf7b09d, 0xa63f2d)
        case .rose: (0xc94f7c, 0xf1a9c3, 0x8c2f52)
        case .plum: (0x6b4a8e, 0xb79ad1, 0x432b5d)
        case .graphite: (0x3a3d42, 0x858a92, 0x212327)
        case .blush: (0xeec3c6, 0xfae3e4, 0xcf9095)
        case .sky: (0xb4d3ea, 0xe0eef8, 0x7ba6c6)
        case .mint: (0xb9dcc9, 0xe2f2ea, 0x82b398)
        case .lavender: (0xcbbfe4, 0xebe5f5, 0x9a8abf)
        case .sand: (0xdcc9ae, 0xf3e9da, 0xb0966f)
        }
    }

    var name: String {
        switch self {
        case .navy: "Navy"
        case .teal: "Teal"
        case .forest: "Forest"
        case .mustard: "Mustard"
        case .coral: "Coral"
        case .rose: "Rose"
        case .plum: "Plum"
        case .graphite: "Graphite"
        case .blush: "Blush"
        case .sky: "Sky"
        case .mint: "Mint"
        case .lavender: "Lavender"
        case .sand: "Sand"
        }
    }
}

extension CoverDesign.Style {
    var name: String {
        switch self {
        case .plain: "Plain"
        case .label: "Label"
        case .band: "Band"
        case .stripes: "Stripes"
        case .dots: "Dots"
        case .grid: "Grid"
        case .hills: "Hills"
        case .waves: "Waves"
        case .arcs: "Arcs"
        case .leaves: "Leaves"
        case .night: "Night"
        case .blocks: "Blocks"
        case .terrazzo: "Terrazzo"
        case .arches: "Arches"
        case .flowers: "Flowers"
        case .bow: "Bow"
        case .space: "Space"
        case .cat: "Cat"
        case .books: "Books"
        case .pulse: "Pulse"
        case .softSky: "Soft sky"
        }
    }
}

/// Draws a notebook cover on a sheet of 100 x 135 with the origin at the top left.
struct CoverPainter {
    static let sheet = CGSize(width: 100, height: 135)
    private static let cream: UInt32 = 0xfff3d0
    private static let white: UInt32 = 0xffffff
    private static let dark: UInt32 = 0x2a2a2e
    private static let brown: UInt32 = 0xc98f5a

    private let context: CGContext
    private let base: UInt32
    private let light: UInt32
    private let deep: UInt32

    static func draw(_ design: CoverDesign, in context: CGContext) {
        let shades = design.tint.shades
        let painter = CoverPainter(context: context, base: shades.base, light: shades.light, deep: shades.deep)
        context.saveGState()
        context.clip(to: CGRect(origin: .zero, size: sheet))
        painter.box(0, 0, 100, 135, shades.base)
        painter.draw(design.style)
        // The spine: a soft shadow with a thin light edge.
        context.setFillColor(.library(0, alpha: 0.133))
        context.fill(CGRect(x: 0, y: 0, width: 5, height: 135))
        context.setFillColor(.library(white, alpha: 0.2))
        context.fill(CGRect(x: 5, y: 0, width: 0.6, height: 135))
        context.restoreGState()
    }

    private func draw(_ style: CoverDesign.Style) {
        switch style {
        case .plain: break
        case .label: label()
        case .band: band()
        case .stripes: stripes()
        case .dots: dots()
        case .grid: grid()
        case .hills: hills()
        case .waves: waves()
        case .arcs: arcs()
        case .leaves: leaves()
        case .night: night()
        case .blocks: blocks()
        case .terrazzo: terrazzo()
        case .arches: arches()
        case .flowers: flowers()
        case .bow: bow()
        case .space: space()
        case .cat: cat()
        case .books: books()
        case .pulse: pulse()
        case .softSky: softSky()
        }
    }

    // MARK: Pieces

    private func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ color: UInt32) {
        context.setFillColor(.library(color))
        context.fill(CGRect(x: x, y: y, width: width, height: height))
    }

    private func disc(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: UInt32) {
        context.setFillColor(.library(color))
        context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }

    private func shape(_ notation: String, _ color: UInt32) {
        context.addPath(PathNotation.path(notation))
        context.setFillColor(.library(color))
        context.fillPath()
    }

    private func line(_ notation: String, _ color: UInt32, width: CGFloat) {
        context.addPath(PathNotation.path(notation))
        context.setStrokeColor(.library(color))
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.strokePath()
    }

    /// Draws with the origin at a point, turned by degrees and enlarged.
    private func at(_ x: CGFloat, _ y: CGFloat, turn: CGFloat = 0, scale: CGFloat = 1, _ draw: () -> Void) {
        context.saveGState()
        context.translateBy(x: x, y: y)
        context.rotate(by: turn * .pi / 180)
        context.scaleBy(x: scale, y: scale)
        draw()
        context.restoreGState()
    }

    private func stars(_ places: [(CGFloat, CGFloat)], _ radius: CGFloat) {
        for place in places { disc(place.0, place.1, radius, Self.white) }
    }

    // MARK: Styles

    private func label() {
        box(22, 28, 56, 32, 0xfffdf6)
        box(28, 40, 44, 0.8, base)
        box(28, 48, 44, 0.8, base)
    }

    private func band() {
        box(0, 88, 100, 22, deep)
        box(0, 88, 100, 1.5, light)
    }

    private func stripes() {
        for x in stride(from: CGFloat(14), through: 100, by: 14) { box(x, 0, 5, 135, light) }
    }

    private func dots() {
        for row in 0..<10 {
            for column in 0..<7 {
                disc(8 + CGFloat(column) * 14 + (row % 2 == 1 ? 7 : 0), 8 + CGFloat(row) * 13, 2.4, light)
            }
        }
    }

    private func grid() {
        for y in stride(from: CGFloat(10), through: 135, by: 10) { box(0, y, 100, 0.7, light) }
        for x in stride(from: CGFloat(10), through: 100, by: 10) { box(x, 0, 0.7, 135, light) }
    }

    private func hills() {
        disc(70, 38, 13, Self.cream)
        shape("M0 84C25 58 45 72 62 84S88 92 100 78V135H0z", light)
        shape("M0 104C28 84 58 116 100 96V135H0z", deep)
    }

    private func waves() {
        let rows: [(Int, UInt32)] = [(70, light), (86, base), (102, deep), (118, base)]
        for (y, color) in rows { shape("M0 \(y)q12.5-10 25 0t25 0t25 0t25 0V135H0z", color) }
    }

    private func arcs() {
        let rings: [(CGFloat, UInt32)] = [(62, light), (50, base), (38, Self.cream), (26, base), (14, light)]
        for (radius, color) in rings { disc(50, 135, radius, color) }
    }

    private func leaves() {
        let all: [(CGFloat, CGFloat, CGFloat, UInt32)] = [
            (24, 130, -24, light), (46, 134, 0, deep), (70, 132, 20, light), (88, 122, 44, deep),
            (12, 104, -50, deep), (56, 100, 8, light),
        ]
        for (x, y, turn, color) in all {
            at(x, y, turn: turn) { shape("M0 0C9-8 9-24 0-34C-9-24-9-8 0 0", color) }
        }
    }

    private func night() {
        disc(66, 40, 17, Self.cream)
        disc(74, 35, 15, base)
        stars([(20, 22), (34, 56), (14, 78), (84, 82), (52, 92), (28, 108), (72, 116)], 1.3)
    }

    private func blocks() {
        box(0, 0, 50, 45, light)
        disc(75, 22, 20, deep)
        box(50, 45, 50, 45, deep)
        shape("M0 90L50 45V90z", Self.cream)
        disc(25, 112, 18, light)
        shape("M50 135L100 90V135z", light)
    }

    private func terrazzo() {
        let chips: [(CGFloat, CGFloat, CGFloat)] = [
            (12, 14, 8), (40, 24, -20), (76, 12, 40), (22, 48, 70), (58, 50, 15), (88, 44, -30),
            (10, 82, 30), (42, 80, -45), (72, 84, 60), (24, 114, 10), (56, 112, 80), (86, 116, -15),
        ]
        let colors = [light, deep, Self.cream]
        for (i, chip) in chips.enumerated() {
            at(chip.0, chip.1, turn: chip.2) { shape("M-6-3L2-6L7 1L1 6L-5 4z", colors[i % 3]) }
        }
    }

    private func arches() {
        disc(72, 26, 11, deep)
        shape("M28 135V84a34 34 0 0168 0V135z", light)
        shape("M33 135V84a24 24 0 0148 0V135z", Self.cream)
        shape("M38 135V84a14 14 0 0128 0V135z", deep)
    }

    private func flowers() {
        let all: [(CGFloat, CGFloat, CGFloat)] = [
            (26, 30, 1), (72, 48, 1.3), (34, 80, 1.4), (80, 102, 1), (24, 118, 0.9), (66, 14, 0.7), (58, 120, 0.8),
        ]
        for (i, flower) in all.enumerated() {
            at(flower.0, flower.1, scale: flower.2) {
                for petal in 0..<5 {
                    at(0, 0, turn: CGFloat(petal) * 72) {
                        context.setFillColor(.library(i % 2 == 1 ? deep : light))
                        context.fillEllipse(in: CGRect(x: -4.6, y: -13, width: 9.2, height: 13))
                    }
                }
                disc(0, 0, 3.4, Self.cream)
            }
        }
    }

    private func bow() {
        shape("M50 62C36 44 18 42 16 54S24 78 50 68zM50 62C64 44 82 42 84 54S76 78 50 68z", light)
        shape("M47 68L34 104L42 100L46 107L52 70zM53 68L66 104L58 100L54 107L48 70z", light)
        context.addPath(CGPath(roundedRect: CGRect(x: 44, y: 58, width: 12, height: 13), cornerWidth: 4,
                               cornerHeight: 4, transform: nil))
        context.setFillColor(.library(deep))
        context.fillPath()
    }

    private func space() {
        disc(64, 44, 17, light)
        at(64, 44, turn: -18) {
            context.setStrokeColor(.library(Self.cream))
            context.setLineWidth(2.6)
            context.strokeEllipse(in: CGRect(x: -28, y: -6, width: 56, height: 12))
        }
        // The upper half of the planet covers the back of its ring.
        shape("M47.8 49.3A17 17 0 0180.2 38.7L64 44z", light)
        disc(26, 96, 9, deep)
        disc(29, 93, 2, base)
        disc(23, 99, 1.4, base)
        stars([(18, 20), (34, 40), (88, 80), (56, 90), (74, 112), (44, 120), (16, 66)], 1.2)
    }

    private func cat() {
        shape("M24 135V84L32 62L44 74H60L72 62L80 84V135z", light)
        disc(41, 92, 2.6, Self.dark)
        disc(63, 92, 2.6, Self.dark)
        shape("M49 99h6l-3 4z", 0xd9707a)
        line("M52 103q-4 5-8 2M52 103q4 5 8 2M34 100l-14-3M34 104l-14 3M70 100l14-3M70 104l14 3", Self.dark, width: 1)
    }

    private func books() {
        let upper: [(CGFloat, CGFloat, CGFloat, UInt32)] = [
            (18, 30, 11, light), (30, 24, 9, Self.cream), (40, 34, 13, deep), (54, 27, 10, light),
            (65, 31, 12, Self.brown),
        ]
        let lower: [(CGFloat, CGFloat, CGFloat, UInt32)] = [
            (18, 76, 12, deep), (31, 82, 10, Self.brown), (42, 74, 9, light), (52, 80, 13, Self.cream),
            (66, 77, 10, deep),
        ]
        shelf(upper, at: 64)
        shelf(lower, at: 112)
    }

    private func shelf(_ books: [(CGFloat, CGFloat, CGFloat, UInt32)], at bottom: CGFloat) {
        for (x, y, width, color) in books {
            box(x, y, width, bottom - y, color)
            box(x, y + 5, width, 1.6, base)
        }
        box(12, bottom, 76, 3, deep)
    }

    private func pulse() {
        shape("M50 82C22 62 28 38 40 38Q48 38 50 47Q52 38 60 38C72 38 78 62 50 82z", deep)
        line("M5 60H34L40 48L49 74L57 53L61 60H100", light, width: 2.6)
    }

    private func softSky() {
        let bands: [UInt32] = [0xf7c9c4, 0xf9ddc0, 0xf8efc6, 0xd3ead0, 0xcfe2f3, 0xddd3ef]
        for (i, color) in bands.enumerated() { box(0, CGFloat(i) * 22.5, 100, 22.6, color) }
        cloud(30, 98)
        cloud(66, 42)
    }

    private func cloud(_ x: CGFloat, _ y: CGFloat) {
        disc(x, y, 9, Self.white)
        disc(x + 11, y - 3, 11, Self.white)
        disc(x + 22, y, 8, Self.white)
        box(x, y, 22, 9, Self.white)
    }
}
