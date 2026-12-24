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

    init(model: EditorModel) { self.model = model }

    var body: some View {
        PopoverBody(width: 312) {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Colours", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                switch tab {
                case .presets: grid(ColorPresets.colors(for: model.tools.pen))
                case .custom: CustomColor(model: model)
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
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 6), spacing: 0) {
            ForEach(colors, id: \.self) { color in
                Button {
                    model.send(.addPenColor(color))
                    settings.remember(color)
                } label: { ColorSwatch(color: color, isOn: model.tools.penStyle.color == color) }
                    .buttonStyle(ChromeButtonStyle())
                    .accessibilityLabel(color.chromeName)
            }
        }
    }

    private var quickColors: some View {
        let colors = model.tools.preset.colors
        return VStack(alignment: .leading, spacing: 4) {
            Text("Quick colours").font(.subheadline).foregroundStyle(ChromeColor.quiet)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 6), spacing: 0) {
                ForEach(colors, id: \.self) { color in
                    Button { model.send(.removePenColor(color)) } label: {
                        ColorSwatch(color: color).overlay(alignment: .topTrailing) {
                            if colors.count > 1 {
                                ChromeIcon.remove.image
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .red)
                                    .font(.system(size: 15))
                            }
                        }
                    }
                    .buttonStyle(ChromeButtonStyle())
                    .disabled(colors.count < 2)
                    .accessibilityLabel("Remove \(color.chromeName)")
                }
            }
        }
    }
}

/// The system picker brings the wheel, sliders and the eyedropper.
private struct CustomColor: View {
    let model: EditorModel
    @State private var color: Color
    @State private var hex: String
    @State private var isInvalid = false

    init(model: EditorModel) {
        self.model = model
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
            Button {
                let ink = InkColor(chrome: color)
                model.send(.addPenColor(ink))
                ChromeSettings.shared.remember(ink)
            } label: { Label("Add to quick colours", chrome: .plus).frame(maxWidth: .infinity, minHeight: 32) }
                .buttonStyle(.bordered)
        }
        .buttonStyle(.borderless)
        // Dragging in the picker reports many colours, so only the button adds one to the row.
        .onChange(of: color) { _, new in
            let ink = InkColor(chrome: new)
            hex = ink.hex
            isInvalid = false
            model.send(.setPenColor(ink))
        }
    }

    private func applyHex() {
        guard let ink = InkColor(hex: hex) else {
            isInvalid = true
            return
        }
        isInvalid = false
        color = ink.chromeColor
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
