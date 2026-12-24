import CoreContracts
import SwiftUI
import UIKit

enum ChromeColor {
    static let tabs = Color(red: 0.090, green: 0.196, blue: 0.302)
    static let bar = Color(red: 0.137, green: 0.376, blue: 0.561)
    static let darkIcon = Color(red: 0.11, green: 0.11, blue: 0.12)
    /// Label colours without vibrancy: `.primary` and `.secondary` can vanish on a material.
    static let ink = Color(uiColor: .label)
    static let quiet = Color(uiColor: .secondaryLabel)
    static let accent = pair(light: (0.122, 0.471, 0.784), dark: (0.373, 0.690, 0.961))
    static let selected = pair(light: (0.863, 0.922, 0.973), dark: (0.231, 0.318, 0.408))

    private static func pair(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        let bright = UIColor(red: light.0, green: light.1, blue: light.2, alpha: 1)
        let dim = UIColor(red: dark.0, green: dark.1, blue: dark.2, alpha: 1)
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dim : bright })
    }
}

/// SF Symbols of the chrome in one place, so a test can check that every name exists.
enum ChromeIcon: String, CaseIterable, Sendable {
    case home = "house"
    case close = "xmark"
    case chevron = "chevron.down"
    case plus
    case notebook = "book.closed"
    case checkmark
    case panel = "sidebar.left"
    case search = "magnifyingglass"
    case readOnly = "eye"
    case accessories = "slider.horizontal.3"
    case overflow = "square.grid.2x2"
    case addPage = "doc.badge.plus"
    case share = "square.and.arrow.up"
    case more = "ellipsis"

    case lasso
    case pen = "pencil.tip"
    case eraser
    case text = "character.textbox"
    case elements = "star"
    case shapes = "square.on.circle"
    case image = "photo"
    case stickyNote = "note.text"
    case laser = "rays"

    case ballPen = "pencil.line"
    case brushPen = "paintbrush.pointed"
    case pencil
    case highlighter
    case tape = "bandage"
    case shapePen = "scribble.variable"

    case undo = "arrow.uturn.backward"
    case redo = "arrow.uturn.forward"
    case options = "gearshape"
    case filter = "line.3.horizontal.decrease.circle"
    case remove = "minus.circle.fill"
    case zoomWindow = "plus.magnifyingglass"
    case ruler
    case timer
    case customise = "wrench.and.screwdriver"
    case bookmark
    case bookmarked = "bookmark.fill"
    case outline = "list.bullet"
    case audio = "waveform"
    case overview = "arrow.up.left.and.arrow.down.right"
    case duplicate = "doc.on.doc"
    case paste = "doc.on.clipboard"
    case trash
    case template = "doc.text"
    case goToPage = "number"
    case importFile = "square.and.arrow.down"
    case turnDirection = "arrow.left.arrow.right"
    case finger = "hand.draw"
    case performance = "speedometer"
    case centre = "arrow.counterclockwise"
    case reference = "photo.on.rectangle"
    case rename = "text.insert"

    var image: Image { Image(systemName: rawValue) }
}

extension Label where Title == Text, Icon == Image {
    init(_ title: String, chrome icon: ChromeIcon) {
        self.init(title, systemImage: icon.rawValue)
    }
}

extension ToolKind {
    var chromeTitle: String {
        switch self {
        case .lasso: "Lasso"
        case .pen: "Pen"
        case .eraser: "Eraser"
        case .text: "Text"
        case .elements: "Elements"
        case .shapes: "Shapes"
        case .image: "Image"
        case .stickyNote: "Sticky note"
        case .laser: "Laser pointer"
        }
    }

    var chromeIcon: ChromeIcon {
        switch self {
        case .lasso: .lasso
        case .pen: .pen
        case .eraser: .eraser
        case .text: .text
        case .elements: .elements
        case .shapes: .shapes
        case .image: .image
        case .stickyNote: .stickyNote
        case .laser: .laser
        }
    }
}

/// A 44 pt icon in the blue bar. The active one is a white tile with a dark icon.
struct BarIcon: View {
    let icon: ChromeIcon
    var isOn = false

    var body: some View {
        icon.image
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(isOn ? ChromeColor.darkIcon : .white)
            .frame(width: 44, height: 44)
            .background(isOn ? Color.white : .clear, in: .rect(cornerRadius: 10))
            .contentShape(.rect)
    }
}

/// A 44 pt icon in a floating pill.
struct PillIcon: View {
    let icon: ChromeIcon
    var isOn = false

    var body: some View {
        icon.image
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(isOn ? ChromeColor.accent : ChromeColor.ink)
            .frame(width: 44, height: 44)
            .background(isOn ? ChromeColor.selected : .clear, in: .rect(cornerRadius: 10))
            .contentShape(.rect)
    }
}

/// A text choice in a floating pill.
struct PillChoice: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: isOn ? .semibold : .regular))
                .foregroundStyle(isOn ? ChromeColor.accent : ChromeColor.ink)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minWidth: 44, minHeight: 44)
                .background(isOn ? ChromeColor.selected : .clear, in: .rect(cornerRadius: 10))
                .contentShape(.rect)
        }
        .buttonStyle(ChromeButtonStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct PillDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.14))
            .frame(width: 1, height: 26)
            .padding(.horizontal, 3)
    }
}

/// Keeps the label's own colours and dims it while pressed or disabled.
struct ChromeButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Pressable(configuration: configuration)
    }

    private struct Pressable: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label.opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.6 : 1)
        }
    }
}

struct PillBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(.regularMaterial, in: .rect(cornerRadius: 16))
            .shadow(color: .black.opacity(0.18), radius: 7, y: 2)
    }
}

/// Content of a popover. Scrolls only when the window is too short for it.
struct PopoverBody<Content: View>: View {
    let width: CGFloat
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 320

    var body: some View {
        ScrollView {
            content
                .padding(16)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: width)
        .frame(idealHeight: height, maxHeight: height)
        .presentationCompactAdaptation(.popover)
    }
}

/// A round colour sample.
struct ColorSwatch: View {
    let color: InkColor
    var isOn = false
    var size: CGFloat = 26

    var body: some View {
        Circle()
            .fill(color.chromeColor)
            .overlay { Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 1) }
            .frame(width: size, height: size)
            .padding(4)
            .overlay { if isOn { Circle().strokeBorder(ChromeColor.accent, lineWidth: 2.5) } }
            .frame(width: 44, height: 44)
            .contentShape(.rect)
    }
}

extension InkColor {
    var chromeColor: Color {
        Color(.sRGB, red: Double(red), green: Double(green), blue: Double(blue), opacity: Double(alpha))
    }

    /// Opaque sRGB in whole 8-bit steps, so that it survives a round trip through hex.
    init(chrome color: Color) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func whole(_ value: CGFloat) -> Float { Float((min(max(value, 0), 1) * 255).rounded() / 255) }
        self.init(red: whole(red), green: whole(green), blue: whole(blue))
    }

    /// Accepts 3 or 6 digits, with or without the number sign.
    init?(hex: String) {
        var digits = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if digits.hasPrefix("#") { digits.removeFirst() }
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16)
        else { return nil }
        self.init(red: Float((value >> 16) & 255) / 255, green: Float((value >> 8) & 255) / 255,
                  blue: Float(value & 255) / 255)
    }

    var hex: String {
        func byte(_ value: Float) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }

    /// What VoiceOver calls the colour.
    var chromeName: String { UIColor(chromeColor).accessibilityName }
}

/// Pen widths are stored in page points and shown in millimetres.
enum PenWidth {
    static let pointsPerMillimetre = 72 / 25.4

    static func millimetres(_ points: Float) -> Double { Double(points) / pointsPerMillimetre }
    static func points(_ millimetres: Double) -> Float { Float(millimetres * pointsPerMillimetre) }

    static func isBroad(_ tool: InkTool) -> Bool { tool == .highlighter || tool == .tape }

    /// Millimetres offered for a tool.
    static func range(for tool: InkTool) -> ClosedRange<Double> { isBroad(tool) ? 1...15 : 0.1...2 }

    static func label(_ millimetres: Double) -> String {
        "\(millimetres.formatted(.number.precision(.fractionLength(2)))) mm"
    }

    /// Height of the line that stands for a width in the pill.
    static func sample(_ points: Float, tool: InkTool) -> CGFloat {
        min(max(CGFloat(points) * (isBroad(tool) ? 0.6 : 1.7), 1.5), 18)
    }
}
