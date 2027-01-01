import CoreContracts
import SwiftUI

/// Colours for the pen in hand: presets, an own colour, and what was used before.
struct ColorPopover: View {
    private enum Tab: String, CaseIterable, Identifiable {
        case presets = "Presets", custom = "Custom", history = "History"
        var id: String { rawValue }
    }

    let model: EditorModel
    private let settings = ChromeSettings.shared
    @State private var tab = Tab.presets
    /// The quick colour that a new colour replaces. Nil adds one.
    @State private var slot: Int?

    init(model: EditorModel, slot: Int?) {
        self.model = model
        _slot = State(initialValue: slot)
    }

    var body: some View {
        PopoverBody(width: 312) {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Colours", selection: $tab) {
                    ForEach(Tab.allCases) { @Sendable in Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                switch tab {
                case .presets: grid(ColorPresets.colors(for: model.tools.pen))
                case .custom: CustomColor(model: model, slot: slot).id(slot)
                case .history: history
                }
                Divider()
                quickColors
            }
        }
    }

    @ViewBuilder
    private var history: some View {
        if settings.colorHistory.isEmpty {
            Text("Colours you pick appear here.")
                .foregroundStyle(ChromeColor.quiet)
                .frame(maxWidth: .infinity, minHeight: 88)
        } else {
            grid(settings.colorHistory)
        }
    }

    private func grid(_ colors: [InkColor]) -> some View {
        let model = model
        let choose: @MainActor (InkColor) -> Void = { use($0) }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 6), spacing: 0) {
            ForEach(colors, id: \.self) { @Sendable color in
                ColorChoice(model: model, color: color, choose: choose)
            }
        }
    }

    private func use(_ color: InkColor) {
        if let old = slot {
            model.send(.replacePenColor(slot: old, color))
            // A colour that was in the row already is chosen where it is, so the next one replaces that.
            slot = model.tools.preset.colors.firstIndex(of: model.tools.penStyle.color) ?? old
        } else {
            model.send(.addPenColor(color))
        }
        settings.remember(color)
    }

    private var quickColors: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Quick colours").font(.subheadline).foregroundStyle(ChromeColor.quiet)
            QuickColorGrid(model: model, slot: $slot)
            if slot == nil, model.tools.isColorRowFull {
                Text("The row is full. New colours are used but not added. Remove one to make room.")
                    .font(.caption)
                    .foregroundStyle(ChromeColor.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct ColorChoice: View {
    let model: EditorModel
    let color: InkColor
    let choose: @MainActor (InkColor) -> Void

    nonisolated init(model: EditorModel, color: InkColor, choose: @escaping @MainActor (InkColor) -> Void) {
        self.model = model
        self.color = color
        self.choose = choose
    }

    var body: some View {
        // By hex value, because the first quick colours are not made from one.
        let isOn = model.tools.penStyle.color.hex == color.hex
        Button { choose(color) } label: { ColorSwatch(color: model.shownPenColor(color), isOn: isOn) }
            .buttonStyle(ChromeButtonStyle())
            .accessibilityLabel(color.chromeName)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The system picker brings the wheel, sliders and the eyedropper.
private struct CustomColor: View {
    let model: EditorModel
    /// The quick colour that follows the picker. Nil leaves the row alone until the button is pressed.
    let slot: Int?
    @State private var color: Color
    @State private var hex: String
    @State private var isInvalid = false
    @State private var hasChanged = false

    init(model: EditorModel, slot: Int?) {
        self.model = model
        self.slot = slot
        let now = model.tools.penStyle.color
        _color = State(initialValue: now.chromeColor)
        _hex = State(initialValue: now.hex)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ColorPicker("Wheel, sliders and eyedropper", selection: $color, supportsOpacity: false)
                .frame(minHeight: 44)
            HStack {
                Text("Hex")
                TextField("#1A54D9", text: $hex)
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.characters)
                    .submitLabel(.done)
                    .onSubmit(applyHex)
                    .accessibilityLabel("Hex value")
                Button("Use", action: applyHex).frame(minWidth: 44, minHeight: 44)
            }
            if isInvalid {
                Text("Enter six digits from 0 to F.").font(.caption).foregroundStyle(.red)
            }
            if slot == nil {
                Button {
                    // What was typed counts, also without pressing Use.
                    guard let ink = InkColor(hex: hex) else {
                        isInvalid = true
                        return
                    }
                    isInvalid = false
                    color = ink.chromeColor
                    model.send(.addPenColor(ink))
                    ChromeSettings.shared.remember(ink)
                } label: { Label("Add to quick colours", chrome: .plus).frame(maxWidth: .infinity, minHeight: 32) }
                    .buttonStyle(.bordered)
                    .disabled(model.tools.isColorRowFull)
            }
        }
        .buttonStyle(.borderless)
        // Dragging in the picker reports many colours. They change one swatch, or none until the button adds one.
        .onChange(of: color) { _, new in
            let ink = InkColor(chrome: new)
            hex = ink.hex
            isInvalid = false
            hasChanged = true
            use(ink)
        }
        .onDisappear { if hasChanged { ChromeSettings.shared.remember(InkColor(chrome: color)) } }
    }

    private func applyHex() {
        guard let ink = InkColor(hex: hex) else {
            isInvalid = true
            return
        }
        isInvalid = false
        if ink == InkColor(chrome: color) { use(ink) } else { color = ink.chromeColor }
    }

    private func use(_ ink: InkColor) {
        if let slot {
            model.send(.replacePenColor(slot: slot, ink))
        } else {
            model.send(.setPenColor(ink))
        }
    }
}

enum ColorPresets {
    static func colors(for tool: InkTool) -> [InkColor] { PenWidth.isBroad(tool) ? markers : inks }

    private static let inks = [InkColor.black] + colors([
        "#6B6B72", "#1A54D9", "#0A9BD8", "#1D8A4E", "#7AC943",
        "#D92929", "#F28A1C", "#FFD633", "#8E44AD", "#E66AA8", "#8A5A2B",
        "#FFFFFF", "#17324D", "#0E7C7B", "#B5179E", "#7A1F1F", "#B8B8BE",
    ])
    private static let markers = colors([
        "#FFDB33", "#8FE6A1", "#FF9ECC", "#8CCCFF", "#FFC27A", "#C9A7FF",
        "#FFF07A", "#C4F0B2", "#FFC9D6", "#BDEBF2", "#FF8A80", "#D9D9DE",
    ])

    private static func colors(_ codes: [String]) -> [InkColor] { codes.compactMap(InkColor.init(hex:)) }
}
