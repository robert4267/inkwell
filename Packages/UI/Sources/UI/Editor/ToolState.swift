import CoreContracts
import CoreGraphics

/// The tools of the main toolbar, in its order.
enum ToolKind: String, CaseIterable, Sendable {
    case lasso, pen, eraser, text, elements, shapes, image, stickyNote, laser
}

/// Quick choices of one pen: three thicknesses and a row of colours.
struct PenPreset: Equatable, Sendable, Codable {
    var style: InkStyle
    var widths: [Float]
    var colors: [InkColor]

    init(_ tool: InkTool, widths: [Float], selected: Int = 1, colors: [InkColor]) {
        self.widths = widths
        self.colors = colors
        style = InkStyle(tool: tool, color: colors[0], width: widths[selected])
    }
}

struct ShapeSettings: Equatable, Sendable, Codable {
    var kind = ShapeItem.Kind.rectangle
    var color = InkColor.black
    var width: CGFloat = 1.5
    var pattern = StrokePattern.solid
    var fill: InkColor?
}

struct LaserSettings: Equatable, Sendable, Codable {
    enum Mode: Sendable, Codable { case dot, line }
    var mode = Mode.line
    var color = InkColor(red: 1, green: 0.2, blue: 0.2)
}

enum ToolAction: Equatable, Sendable {
    case select(ToolKind)
    case selectPen(InkTool)
    case selectShapePen
    case setPenStyle(InkStyle)
    case setPenWidth(Float)
    /// Replaces a quick thickness and uses it.
    case editPenWidth(slot: Int, Float)
    case setPenColor(InkColor)
    /// Uses a colour, and adds it to the quick row when it is new and the row has room.
    case addPenColor(InkColor)
    /// Changes a colour of the quick row and uses it.
    case replacePenColor(slot: Int, InkColor)
    case removePenColor(InkColor)
    /// Moves a quick colour to another place in its row.
    case movePenColor(from: Int, to: Int)
    case setEraser(EraserSettings)
    case toggleEraser
    /// An eraser drag finished. Returns to the previous tool when the eraser is set to do so.
    case finishedErasing
    case setLasso(LassoSettings)
    case setText(TextStyle)
    case setShape(ShapeSettings)
    case setNoteColor(InkColor)
    case setLaser(LaserSettings)
    case setReadOnly(Bool)
}

/// Everything about the tools in one value. All changes go through `reduce`.
struct ToolState: Equatable, Sendable {
    static let maxQuickColors = 12

    private(set) var kind = ToolKind.pen
    private(set) var previousKind = ToolKind.pen
    private(set) var isReadOnly = false
    private(set) var pen = InkTool.fountainPen
    /// Draws with the ball pen and tidies every stroke into a shape.
    private(set) var isShapePen = false
    private(set) var pens: [InkTool: PenPreset] = ToolState.defaultPens
    private(set) var eraser = EraserSettings()
    private(set) var lasso = LassoSettings()
    private(set) var text = TextStyle()
    private(set) var shape = ShapeSettings()
    private(set) var noteColor = InkColor(red: 1, green: 0.91, blue: 0.54)
    private(set) var laser = LaserSettings()

    var drawAndHold = true
    var scribbleToErase = true
    var circleToLasso = true
    var fingerDraws = false
    var straightHighlighter = false
    var straightTape = true

    /// The preset in hand.
    var preset: PenPreset { pens[pen] ?? PenPreset(pen, widths: [1, 2, 3], colors: [.black]) }
    var penStyle: InkStyle { preset.style }
    var isColorRowFull: Bool { preset.colors.count >= ToolState.maxQuickColors }

    /// What the input layer needs to know.
    var active: ActiveTool {
        if isReadOnly { return .readOnly }
        switch kind {
        case .pen: return .ink(penStyle)
        case .eraser: return .eraser(eraser)
        case .lasso: return .lasso(lasso)
        case .laser: return .laser
        case .text, .elements, .shapes, .image, .stickyNote: return .pointer
        }
    }

    var straightTools: Set<InkTool> {
        var tools: Set<InkTool> = []
        if straightHighlighter { tools.insert(.highlighter) }
        if straightTape { tools.insert(.tape) }
        return tools
    }

    mutating func reduce(_ action: ToolAction) {
        switch action {
        case .select(let new): switchTo(new)
        case .selectPen(let tool):
            pen = tool
            isShapePen = false
            switchTo(.pen)
        case .selectShapePen:
            pen = .ballPen
            isShapePen = true
            switchTo(.pen)
        case .setPenStyle(let style): changePen(style.tool) { $0.style = style }
        case .setPenWidth(let width): changePen(pen) { $0.style = $0.style.with(width: width) }
        case .editPenWidth(let slot, let width):
            changePen(pen) {
                guard $0.widths.indices.contains(slot) else { return }
                $0.widths[slot] = width
                $0.style = $0.style.with(width: width)
            }
        case .setPenColor(let color): changePen(pen) { $0.style = $0.style.with(color: color) }
        case .addPenColor(let color):
            changePen(pen) {
                // Two that look the same count as one.
                let known = $0.colors.first { $0.hex == color.hex }
                if known == nil, $0.colors.count < ToolState.maxQuickColors { $0.colors.append(color) }
                $0.style = $0.style.with(color: known ?? color)
            }
        case .replacePenColor(let slot, let color):
            changePen(pen) {
                guard $0.colors.indices.contains(slot) else { return }
                let known = $0.colors.first { $0.hex == color.hex }
                if known == nil { $0.colors[slot] = color }
                $0.style = $0.style.with(color: known ?? color)
            }
        case .removePenColor(let color):
            changePen(pen) {
                guard $0.colors.count > 1 else { return }
                $0.colors.removeAll { $0 == color }
                if $0.style.color == color { $0.style = $0.style.with(color: $0.colors[0]) }
            }
        case .movePenColor(let from, let to):
            changePen(pen) {
                guard $0.colors.indices.contains(from), $0.colors.indices.contains(to) else { return }
                $0.colors.insert($0.colors.remove(at: from), at: to)
            }
        case .setEraser(let settings): eraser = settings
        case .toggleEraser: switchTo(kind == .eraser ? previousKind : .eraser)
        case .finishedErasing: if kind == .eraser, eraser.autoDeselect { switchTo(previousKind) }
        case .setLasso(let settings): lasso = settings
        case .setText(let style):
            text = style
            // The spacing of printed lines belongs to the text on them, not to new boxes.
            text.lineHeight = nil
        case .setShape(let settings): shape = settings
        case .setNoteColor(let color): noteColor = color
        case .setLaser(let settings): laser = settings
        case .setReadOnly(let value): isReadOnly = value
        }
    }

    private mutating func switchTo(_ new: ToolKind) {
        isReadOnly = false
        guard new != kind else { return }
        if kind != .eraser { previousKind = kind }
        kind = new
    }

    private mutating func changePen(_ tool: InkTool, _ change: (inout PenPreset) -> Void) {
        guard var preset = pens[tool] else { return }
        change(&preset)
        pens[tool] = preset
    }

    static let inkColors: [InkColor] = [
        .black,
        InkColor(red: 0.10, green: 0.33, blue: 0.85),
        InkColor(red: 0.85, green: 0.16, blue: 0.16),
        InkColor(red: 0.11, green: 0.54, blue: 0.31),
    ]
    static let markerColors: [InkColor] = [
        InkColor(red: 1.0, green: 0.86, blue: 0.20),
        InkColor(red: 0.56, green: 0.90, blue: 0.63),
        InkColor(red: 1.0, green: 0.62, blue: 0.80),
        InkColor(red: 0.55, green: 0.80, blue: 1.0),
    ]

    private static let defaultPens: [InkTool: PenPreset] = [
        .fountainPen: PenPreset(.fountainPen, widths: [1, 1.6, 2.6], colors: inkColors),
        .ballPen: PenPreset(.ballPen, widths: [0.8, 1.2, 2], colors: inkColors),
        .brushPen: PenPreset(.brushPen, widths: [2.5, 4, 7], colors: inkColors),
        .pencil: PenPreset(.pencil, widths: [1.2, 1.8, 4], colors: inkColors),
        .highlighter: PenPreset(.highlighter, widths: [9, 14, 20], colors: markerColors),
        .tape: PenPreset(.tape, widths: [14, 20, 30], colors: markerColors),
    ]
}

/// What is remembered between launches: the settings of every tool, but not the tool in hand.
extension ToolState: Codable {
    enum CodingKeys: CodingKey {
        case pen, isShapePen, pens, eraser, lasso, text, shape, noteColor, laser
        case drawAndHold, scribbleToErase, circleToLasso, fingerDraws, straightHighlighter, straightTape
    }

    /// Settings that are missing or unreadable keep their defaults.
    init(from decoder: any Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ key: CodingKeys, _ value: inout Value) {
            if let found = try? saved.decode(Value.self, forKey: key) { value = found }
        }
        self.init()
        read(.pen, &pen)
        read(.isShapePen, &isShapePen)
        var savedPens: [InkTool: PenPreset] = [:]
        read(.pens, &savedPens)
        for (tool, preset) in savedPens where !preset.colors.isEmpty && !preset.widths.isEmpty {
            pens[tool] = preset
        }
        read(.eraser, &eraser)
        read(.lasso, &lasso)
        read(.text, &text)
        text.lineHeight = nil
        read(.shape, &shape)
        read(.noteColor, &noteColor)
        read(.laser, &laser)
        read(.drawAndHold, &drawAndHold)
        read(.scribbleToErase, &scribbleToErase)
        read(.circleToLasso, &circleToLasso)
        read(.fingerDraws, &fingerDraws)
        read(.straightHighlighter, &straightHighlighter)
        read(.straightTape, &straightTape)
    }
}

extension InkStyle {
    /// Copies with some settings changed.
    func with(color: InkColor? = nil, width: Float? = nil, pattern: StrokePattern? = nil,
              tipSharpness: Float? = nil, pressureSensitivity: Float? = nil, tipFlatness: Float? = nil,
              stabilization: Float? = nil, reactsToRoll: Bool? = nil,
              adjustsWidthBySpeed: Bool? = nil) -> InkStyle {
        InkStyle(tool: tool, color: color ?? self.color, width: width ?? self.width,
                 pattern: pattern ?? self.pattern, tipSharpness: tipSharpness ?? self.tipSharpness,
                 pressureSensitivity: pressureSensitivity ?? self.pressureSensitivity,
                 tipFlatness: tipFlatness ?? self.tipFlatness,
                 stabilization: stabilization ?? self.stabilization,
                 reactsToRoll: reactsToRoll ?? self.reactsToRoll,
                 adjustsWidthBySpeed: adjustsWidthBySpeed ?? self.adjustsWidthBySpeed)
    }
}
