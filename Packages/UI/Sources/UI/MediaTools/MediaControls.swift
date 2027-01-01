import CoreContracts
import SwiftUI

/// A symbol in a full-size hit target.
struct MediaIcon: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 18))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

/// Pill button that shows whether it is on.
struct MediaButton: View {
    let label: String
    let symbol: String
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            MediaIcon(symbol: symbol)
                .foregroundStyle(isOn ? Color(uiColor: .mediaAccent) : Color.primary)
                .background(isOn ? Color(uiColor: .mediaAccent).opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 10))
                .motion(Motion.quick, value: isOn)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Pill button with a word on it.
struct MediaTextLabel: View {
    let text: String
    var isOn = false

    var body: some View {
        Text(text)
            .font(.system(size: 15))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(minWidth: 44, minHeight: 44)
            .foregroundStyle(isOn ? Color(uiColor: .mediaAccent) : Color.primary)
            .background(isOn ? Color(uiColor: .mediaAccent).opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
            .motion(Motion.quick, value: isOn)
    }
}

struct MediaDivider: View {
    var body: some View {
        Rectangle().fill(.primary.opacity(0.13)).frame(width: 1, height: 26).padding(.horizontal, 6)
    }
}

struct MediaColorDot: View {
    /// Nil is drawn as an empty, crossed-out circle.
    let color: InkColor?
    var isOn = false
    /// Shown the way the page draws it, where black turns white on dark paper.
    var isInk = false
    @Environment(\.colorScheme) private var scheme

    private var shown: InkColor? {
        isInk && scheme == .dark ? color?.adapted(toDarkPaper: true) : color
    }

    var body: some View {
        Circle()
            .fill(shown.map { Color(uiColor: $0.uiColor) } ?? .clear)
            .overlay { Circle().strokeBorder(.primary.opacity(0.2), lineWidth: 1) }
            .overlay {
                if color == nil { Image(systemName: "line.diagonal").font(.system(size: 14)).foregroundStyle(.red) }
            }
            .frame(width: 26, height: 26)
            .padding(4)
            .overlay {
                Circle().strokeBorder(Color(uiColor: .mediaAccent), lineWidth: 2.5)
                    .opacity(isOn ? 1 : 0)
                    .motion(Motion.quick, value: isOn)
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

/// A row of colours to tap.
struct MediaColorRow: View {
    let colors: [InkColor]
    let current: InkColor?
    var isInk = false
    var name = "Colour"
    let choose: @MainActor (InkColor) -> Void

    var body: some View {
        // Copies, because SwiftUI may run the closure on another thread.
        let current = current, isInk = isInk, name = name, choose = choose
        ForEach(Array(colors.enumerated()), id: \.offset) { @Sendable index, color in
            MediaColorChoice(name: "\(name) \(index + 1)", color: color, isOn: color == current, isInk: isInk,
                             choose: choose)
        }
    }
}

private struct MediaColorChoice: View {
    let name: String
    let color: InkColor
    let isOn: Bool
    let isInk: Bool
    let choose: @MainActor (InkColor) -> Void

    nonisolated init(name: String, color: InkColor, isOn: Bool, isInk: Bool,
                     choose: @escaping @MainActor (InkColor) -> Void) {
        self.name = name
        self.color = color
        self.isOn = isOn
        self.isInk = isInk
        self.choose = choose
    }

    var body: some View {
        Button { choose(color) } label: { MediaColorDot(color: color, isOn: isOn, isInk: isInk) }
            .buttonStyle(.plain)
            .accessibilityLabel(name)
            .accessibilityValue(color.chromeName)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A dot that opens a small palette.
struct MediaColorButton: View {
    let label: String
    let color: InkColor?
    var allowsNone = false
    var isInk = false
    /// A plus instead of the colour, for a button that follows a row of colours showing it already.
    var showsPlus = false
    let choose: (InkColor?) -> Void
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            if showsPlus { MediaIcon(symbol: "plus") } else { MediaColorDot(color: color, isInk: isInk) }
        }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityValue(color?.chromeName ?? "None")
            .popover(isPresented: $isOpen) {
                MediaPalette(title: label, color: color, allowsNone: allowsNone, isInk: isInk, choose: choose)
                    .presentationCompactAdaptation(.popover)
            }
    }
}

struct MediaPalette: View {
    let title: String
    let color: InkColor?
    let allowsNone: Bool
    let isInk: Bool
    let choose: (InkColor?) -> Void
    @State private var custom: Color

    init(title: String, color: InkColor?, allowsNone: Bool, isInk: Bool,
         choose: @escaping (InkColor?) -> Void) {
        self.title = title
        self.color = color
        self.allowsNone = allowsNone
        self.isInk = isInk
        self.choose = choose
        _custom = State(initialValue: Color(uiColor: (color ?? .black).uiColor))
    }

    static let colors: [InkColor] = [
        .black, InkColor(red: 0.42, green: 0.42, blue: 0.45), .white,
        InkColor(red: 0.10, green: 0.33, blue: 0.85), InkColor(red: 0.04, green: 0.61, blue: 0.85),
        InkColor(red: 0.11, green: 0.54, blue: 0.31), InkColor(red: 0.48, green: 0.79, blue: 0.26),
        InkColor(red: 1, green: 0.84, blue: 0.20), InkColor(red: 0.95, green: 0.54, blue: 0.11),
        InkColor(red: 0.85, green: 0.16, blue: 0.16), InkColor(red: 0.90, green: 0.42, blue: 0.66),
        InkColor(red: 0.56, green: 0.27, blue: 0.68),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(44), spacing: 0), count: 6), spacing: 0) {
                MediaColorRow(colors: Self.colors, current: color, isInk: isInk) { choose($0) }
            }
            if allowsNone { Button("None") { choose(nil) }.frame(minHeight: 44) }
            ColorPicker("Custom colour", selection: $custom).frame(minHeight: 44)
        }
        .padding(16)
        .frame(width: 296)
        // Dragging in the picker sends a stream of colours. Only the one it rests on counts.
        .task(id: custom) {
            guard custom != Color(uiColor: (color ?? .black).uiColor) else { return }
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { choose(InkColor(custom)) }
        }
    }
}

extension InkColor {
    /// Colours outside sRGB are brought to its edge.
    fileprivate init(_ color: Color) {
        let found = color.resolve(in: EnvironmentValues())
        func bounded(_ value: Float) -> Float { min(max(value, 0), 1) }
        self.init(red: bounded(found.red), green: bounded(found.green), blue: bounded(found.blue),
                  alpha: bounded(found.opacity))
    }
}

extension ShapeItem.Kind {
    var name: String {
        switch self {
        case .rectangle: "Rectangle"
        case .ellipse: "Ellipse"
        case .triangle: "Triangle"
        case .diamond: "Diamond"
        case .line: "Line"
        case .arrow: "Arrow"
        case .curvedArrow: "Curved arrow"
        }
    }

    var symbol: String {
        switch self {
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .triangle: "triangle"
        case .diamond: "diamond"
        case .line: "line.diagonal"
        case .arrow: "arrow.up.right"
        case .curvedArrow: "arrow.turn.up.right"
        }
    }
}

extension StrokePattern {
    var mediaName: String {
        switch self {
        case .solid: "Solid"
        case .dashed: "Dashed"
        case .dotted: "Dotted"
        }
    }
}
