import CoreContracts
import DocumentStore
import SwiftUI

/// Font, size, emphasis, alignment, lists, colour, box style, page typing and links.
struct TextOptions: View {
    let model: EditorModel
    @State private var stylesBox = false
    @State private var editsLink = false

    private static let families = ["Avenir Next", "Baskerville", "Futura", "Georgia", "Helvetica Neue", "Palatino",
                                   "Times New Roman", "American Typewriter", "Courier New", "Menlo", "Bradley Hand",
                                   "Chalkboard SE", "Marker Felt", "Noteworthy", "Snell Roundhand"]
        .filter { !UIFont.fontNames(forFamilyName: $0).isEmpty }

    private static let colors: [InkColor] = Array(ToolState.inkColors.prefix(3))

    var body: some View {
        let style = model.currentTextStyle
        fontMenu(style)
        sizeStepper(style)
        MediaDivider()
        emphasis(model.currentLook)
        if !isShape { alignmentMenu(style) }
        listMenu
        MediaDivider()
        colorChoice(model.currentLook.color ?? style.color)
        MediaDivider()
        extras
    }

    /// Shapes always centre their text.
    private var isShape: Bool { if case .shape = model.textTarget?.content { true } else { false } }
    private var isNote: Bool { if case .stickyNote = model.textTarget?.content { true } else { false } }

    private func fontMenu(_ style: TextStyle) -> some View {
        Menu {
            Picker("Font", selection: Binding(
                get: { style.fontFamily }, set: { family in model.changeTextStyle { $0.fontFamily = family } })) {
                    Text("System").tag(String?.none)
                    ForEach(Self.families, id: \.self) { @Sendable in Text($0).tag(String?.some($0)) }
                }
        } label: {
            MediaTextLabel(text: style.fontFamily ?? "System")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Font")
        .accessibilityValue(style.fontFamily ?? "System")
    }

    private func sizeStepper(_ style: TextStyle) -> some View {
        HStack(spacing: 0) {
            MediaButton(label: "Smaller", symbol: "minus") {
                model.changeTextStyle { $0.size = TextSizes.smaller($0.size) }
            }
            Text("\(TextSizes.label(style.size)) pt")
                .font(.system(size: 15).monospacedDigit())
                .frame(minWidth: 46)
            MediaButton(label: "Larger", symbol: "plus") {
                model.changeTextStyle { $0.size = TextSizes.larger($0.size) }
            }
        }
    }

    @ViewBuilder
    private func emphasis(_ look: TextRun) -> some View {
        MediaButton(label: "Bold", symbol: "bold", isOn: look.isBold) { model.changeLook(.bold(!look.isBold)) }
        MediaButton(label: "Italic", symbol: "italic", isOn: look.isItalic) { model.changeLook(.italic(!look.isItalic)) }
        MediaButton(label: "Underline", symbol: "underline", isOn: look.isUnderlined) {
            model.changeLook(.underlined(!look.isUnderlined))
        }
    }

    private var listMenu: some View {
        let model = model, current = model.currentList
        return Menu {
            ForEach(ListKind.allCases, id: \.self) { @Sendable kind in
                ListChoice(model: model, kind: kind, isOn: current == kind)
            }
        } label: {
            MediaIcon(symbol: (current ?? .bullets).symbol)
                .foregroundStyle(current == nil ? Color.primary : Color(uiColor: .mediaAccent))
        }
        .buttonStyle(.plain)
        .disabled(model.textTarget == nil)
        .opacity(model.textTarget == nil ? 0.35 : 1)
        .accessibilityLabel("List")
        .accessibilityValue(current?.name ?? "None")
    }

    private func alignmentMenu(_ style: TextStyle) -> some View {
        Menu {
            Picker("Alignment", selection: Binding(
                get: { style.alignment }, set: { new in model.changeTextStyle { $0.alignment = new } })) {
                    Label("Left", systemImage: "text.alignleft").tag(TextStyle.Alignment.leading)
                    Label("Centre", systemImage: "text.aligncenter").tag(TextStyle.Alignment.center)
                    Label("Right", systemImage: "text.alignright").tag(TextStyle.Alignment.trailing)
                }
        } label: {
            MediaIcon(symbol: symbol(for: style.alignment))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Alignment")
    }

    private func symbol(for alignment: TextStyle.Alignment) -> String {
        switch alignment {
        case .leading: "text.alignleft"
        case .center: "text.aligncenter"
        case .trailing: "text.alignright"
        }
    }

    @ViewBuilder
    private func colorChoice(_ current: InkColor) -> some View {
        MediaColorRow(colors: Self.colors, current: current, isInk: true) { model.changeLook(.color($0)) }
        MediaColorButton(label: "Text colour", color: current, isInk: true,
                         showsPlus: Self.colors.contains(current)) { color in
            if let color { model.changeLook(.color(color)) }
        }
    }

    @ViewBuilder
    private var extras: some View {
        if !isShape, !isNote {
            MediaButton(label: "Box style", symbol: "square.dashed") { stylesBox = true }
                .popover(isPresented: $stylesBox) {
                    BoxStyleEditor(model: model).presentationCompactAdaptation(.popover)
                }
        }
        if model.tools.kind == .text {
            MediaButton(label: "Type across the page", symbol: "text.justify") { model.typeOnPage() }
        }
        MediaButton(label: "Link", symbol: "link", isOn: model.textTarget?.textBox?.link != nil) { editsLink = true }
            .disabled(model.textTarget == nil)
            .opacity(model.textTarget == nil ? 0.35 : 1)
            .popover(isPresented: $editsLink) {
                LinkEditor(model: model).presentationCompactAdaptation(.popover)
            }
        if model.tools.kind == .text { MediaPasteButton(model: model) }
    }
}

// SwiftUI may call the closure of a `ForEach` off the main thread, so rows are views of their own.

private struct ListChoice: View {
    let model: EditorModel
    let kind: ListKind
    let isOn: Bool

    nonisolated init(model: EditorModel, kind: ListKind, isOn: Bool) {
        self.model = model
        self.kind = kind
        self.isOn = isOn
    }

    var body: some View {
        Toggle(kind.name, systemImage: kind.symbol, isOn: Binding(get: { isOn }, set: { _ in model.toggleList(kind) }))
    }
}

enum TextSizes {
    private static let steps: [CGFloat] = [6, 8, 9, 10, 11, 12, 13, 14, 16, 18, 20, 24, 28, 32, 36, 48, 64, 80, 96, 120]

    static func larger(_ size: CGFloat) -> CGFloat { steps.first { $0 > size + 0.01 } ?? size }
    static func smaller(_ size: CGFloat) -> CGFloat { steps.last { $0 < size - 0.01 } ?? size }
    static func label(_ size: CGFloat) -> String {
        Double(size).formatted(.number.precision(.fractionLength(0...1)))
    }
}

private struct BoxStyleEditor: View {
    let model: EditorModel

    var body: some View {
        let style = model.currentTextStyle
        PopoverBody(width: 300) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Box style").font(.headline)
                colorRow("Background", style.background) { color in model.changeTextStyle { $0.background = color } }
                colorRow("Border", style.borderColor) { color in model.changeTextStyle { $0.borderColor = color } }
                measures(style)
                Toggle("Shadow", isOn: Binding(
                    get: { style.hasShadow }, set: { new in model.changeTextStyle { $0.hasShadow = new } }))
                    .frame(minHeight: 44)
                Divider()
                presets(style)
            }
        }
    }

    @ViewBuilder
    private func measures(_ style: TextStyle) -> some View {
        stepper("Border width", style.borderWidth, 0.5...8, step: 0.5) { new in
            model.changeTextStyle { $0.borderWidth = new }
        }
        stepper("Corner radius", style.cornerRadius, 0...40, step: 2) { new in
            model.changeTextStyle { $0.cornerRadius = new }
        }
        stepper("Padding", style.padding, 0...40, step: 2) { new in
            model.changeTextStyle { $0.padding = new }
        }
    }

    private func colorRow(_ title: String, _ color: InkColor?, choose: @escaping (InkColor?) -> Void) -> some View {
        HStack {
            Text(title)
            Spacer()
            MediaColorButton(label: title, color: color, allowsNone: true, choose: choose)
        }
    }

    private func stepper(_ title: String, _ value: CGFloat, _ range: ClosedRange<CGFloat>, step: CGFloat,
                         change: @escaping (CGFloat) -> Void) -> some View {
        Stepper {
            HStack {
                Text(title)
                Spacer()
                Text(TextSizes.label(value)).foregroundStyle(ChromeColor.quiet).monospacedDigit()
            }
        } onIncrement: {
            change(min(value + step, range.upperBound))
        } onDecrement: {
            change(max(value - step, range.lowerBound))
        }
        .frame(minHeight: 44)
    }

    private func presets(_ style: TextStyle) -> some View {
        let model = model
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Presets").font(.subheadline).foregroundStyle(ChromeColor.quiet)
                Spacer()
                Button("Save current") { model.media.savePreset(style.asPreset) }.frame(minHeight: 44)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.media.textPresets, id: \.self) { @Sendable in PresetButton(model: model, preset: $0) }
                }
            }
        }
    }

}

private struct PresetButton: View {
    let model: EditorModel
    let preset: TextStyle

    nonisolated init(model: EditorModel, preset: TextStyle) {
        self.model = model
        self.preset = preset
    }

    var body: some View {
        Button {
            model.changeTextStyle { $0.take(preset) }
        } label: {
            // The picture itself takes no touches.
            PresetSample(style: preset).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Delete", systemImage: "trash", role: .destructive) { model.media.removePreset(preset) }
        }
        .accessibilityLabel("Preset")
        .accessibilityValue("\(preset.fontFamily ?? "System"), \(TextSizes.label(preset.size)) pt")
    }
}

extension TextStyle {
    /// Without the line spacing that text on printed lines has.
    var asPreset: TextStyle {
        var preset = self
        preset.lineHeight = nil
        return preset
    }

    /// Text on printed lines stays on them.
    mutating func take(_ preset: TextStyle) {
        let old = self
        self = preset
        lineHeight = old.lineHeight
        if old.lineHeight != nil { padding = old.padding }
    }
}

private struct PresetSample: View {
    let style: TextStyle

    var body: some View {
        PictureThumbnail(picture: ItemPicture(items: [
            PageItem(frame: CGRect(x: 0, y: 0, width: 64, height: 44), content: .text(sample)),
        ]))
        .frame(width: 64, height: 52)
    }

    private var sample: TextBox {
        var small = style
        small.size = 18
        small.padding = 9
        small.alignment = .center
        return TextBox(text: "Aa", style: small)
    }
}
