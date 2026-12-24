import CoreContracts
import SwiftUI

struct CanvasScreen: View {
    @Bindable var model: CanvasModel
    let version: String

    var body: some View {
        VStack(spacing: 0) {
            TestToolbar(model: model, version: version)
            Divider()
            CanvasView(model: model, showsPerformance: model.showsPerformance)
                .overlay { HoverRing(model: model).allowsHitTesting(false) }
                .overlay {
                    if let point = model.palette {
                        RadialPalette(model: model).position(point)
                    }
                }
                .ignoresSafeArea(edges: .bottom)
        }
        .background(.background)
        .preferredColorScheme(model.paper.isDark ? .dark : .light)
    }
}

/// Shows where and how wide the tip will land.
private struct HoverRing: View {
    let model: CanvasModel

    var body: some View {
        if let hover = model.hover {
            let size = max(4, diameter * model.transform.zoom)
            Circle()
                .stroke(.secondary, lineWidth: 1)
                .frame(width: size, height: size)
                .position(model.transform.toView(hover.location))
        }
    }

    private var diameter: CGFloat {
        switch model.tool {
        case .ink(let style): CGFloat(style.width)
        case .eraser(let settings): settings.radius * 2
        case .lasso, .laser, .pointer, .readOnly: 0
        }
    }
}

enum Palette {
    struct Tool {
        let tool: InkTool
        let name: String
        let symbol: String
        let width: Float
    }

    static let white = InkColor(red: 1, green: 1, blue: 1)
    static let yellow = InkColor(red: 1.0, green: 0.86, blue: 0.20)
    static let tools = [
        Tool(tool: .fountainPen, name: "Fountain pen", symbol: "paintbrush.pointed", width: 1.6),
        Tool(tool: .ballPen, name: "Ball pen", symbol: "pencil.tip", width: 1.2),
        Tool(tool: .brushPen, name: "Brush pen", symbol: "paintbrush", width: 4),
        Tool(tool: .pencil, name: "Pencil", symbol: "pencil", width: 1.6),
        Tool(tool: .highlighter, name: "Highlighter", symbol: "highlighter", width: 14),
    ]
    static let colors: [(name: String, color: InkColor)] = [
        ("Black", .black),
        ("White", white),
        ("Blue", InkColor(red: 0.10, green: 0.33, blue: 0.85)),
        ("Red", InkColor(red: 0.85, green: 0.16, blue: 0.16)),
        ("Yellow", yellow),
    ]
}

extension InkColor {
    var swiftUI: Color { Color(.sRGB, red: Double(red), green: Double(green), blue: Double(blue)) }
}

/// Temporary controls for trying the engine.
private struct TestToolbar: View {
    @Bindable var model: CanvasModel
    let version: String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Palette.tools, id: \.tool) { item in
                    button(item.name, item.symbol,
                           selected: !model.isErasing && model.ink.tool == item.tool) {
                        model.select(item)
                    }
                }
                eraserMenu
                Divider().frame(height: 28)
                ForEach(Palette.colors, id: \.name) { item in
                    ColorDot(name: item.name, color: item.color,
                             selected: model.ink.color == item.color) {
                        model.select(model.ink.with(color: item.color))
                    }
                }
                Slider(value: Binding(get: { model.ink.width },
                                      set: { model.select(model.ink.with(width: $0)) }),
                       in: 0.3...24)
                    .frame(width: 130)
                    .accessibilityLabel("Thickness")
                Divider().frame(height: 28)
                button("Undo", "arrow.uturn.backward", action: model.undo)
                    .disabled(!model.canUndo)
                button("Redo", "arrow.uturn.forward", action: model.redo)
                    .disabled(!model.canRedo)
                button("Dark paper", "moon", selected: model.paper.isDark, action: model.togglePaper)
                Picker("Zoom", selection: $model.zoom) {
                    Text("100%").tag(CGFloat(1))
                    Text("200%").tag(CGFloat(2))
                    Text("400%").tag(CGFloat(4))
                }
                button("Performance", "gauge", selected: model.showsPerformance) {
                    model.showsPerformance.toggle()
                }
                button("Clear page", "trash", action: model.clearPage)
                Text(version).font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
        }
        .frame(height: 52)
        .background(.bar)
    }

    private var eraserMenu: some View {
        Menu {
            Button("Standard") { erase(.standard) }
            Button("Precision") { erase(.precision) }
            Button("Whole stroke") { erase(.stroke) }
            Divider()
            Toggle("Highlighter only", isOn: Binding(
                get: { model.eraser.highlighterOnly },
                set: { erase(model.eraser.mode, highlighterOnly: $0) }))
            Toggle("Return to pen after erasing", isOn: Binding(
                get: { model.eraser.autoDeselect },
                set: { erase(model.eraser.mode, autoDeselect: $0) }))
        } label: {
            icon("eraser", selected: model.isErasing)
        } primaryAction: {
            model.toggleEraser()
        }
        .accessibilityLabel("Eraser")
    }

    private func erase(_ mode: EraserSettings.Mode, highlighterOnly: Bool? = nil,
                       autoDeselect: Bool? = nil) {
        model.select(EraserSettings(mode: mode, radius: model.eraser.radius,
                                    highlighterOnly: highlighterOnly ?? model.eraser.highlighterOnly,
                                    autoDeselect: autoDeselect ?? model.eraser.autoDeselect))
    }

    private func button(_ name: String, _ symbol: String, selected: Bool = false,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) { icon(symbol, selected: selected) }
            .accessibilityLabel(name)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func icon(_ symbol: String, selected: Bool) -> some View {
        Image(systemName: symbol)
            .font(.title3)
            .frame(width: 44, height: 44)
            .background(selected ? AnyShapeStyle(.tint.opacity(0.2)) : AnyShapeStyle(.clear),
                        in: .rect(cornerRadius: 8))
    }
}

private struct ColorDot: View {
    let name: String
    let color: InkColor
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color.swiftUI)
                .stroke(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator),
                        lineWidth: selected ? 3 : 1)
                .frame(width: 26, height: 26)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Opens at the pencil tip on squeeze: tools outside, colours inside.
private struct RadialPalette: View {
    let model: CanvasModel

    var body: some View {
        ZStack {
            Circle().fill(.regularMaterial).frame(width: 264, height: 264)
            ForEach(Palette.tools.indices, id: \.self) { i in
                let item = Palette.tools[i]
                Button {
                    model.select(item)
                    model.palette = nil
                } label: {
                    Image(systemName: item.symbol).font(.title2).frame(width: 48, height: 48)
                }
                .accessibilityLabel(item.name)
                .offset(position(i, of: Palette.tools.count + 1, radius: 102))
            }
            Button {
                model.toggleEraser()
                model.palette = nil
            } label: {
                Image(systemName: "eraser").font(.title2).frame(width: 48, height: 48)
            }
            .accessibilityLabel("Eraser")
            .offset(position(Palette.tools.count, of: Palette.tools.count + 1, radius: 102))
            ForEach(Palette.colors.indices, id: \.self) { i in
                let item = Palette.colors[i]
                ColorDot(name: item.name, color: item.color,
                         selected: model.ink.color == item.color) {
                    model.select(model.ink.with(color: item.color))
                    model.palette = nil
                }
                .offset(position(i, of: Palette.colors.count, radius: 48))
            }
        }
    }

    private func position(_ i: Int, of count: Int, radius: CGFloat) -> CGSize {
        let angle = 2 * CGFloat.pi * CGFloat(i) / CGFloat(count) - .pi / 2
        return CGSize(width: cos(angle) * radius, height: sin(angle) * radius)
    }
}
