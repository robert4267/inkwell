import CoreContracts
import SwiftUI

/// The options of a tool. `kind` is given, so that they stay the same while they make way for another tool's.
struct ToolOptions: View {
    let model: EditorModel
    let kind: ToolKind

    var body: some View {
        switch kind {
        case .pen: PenPill(model: model)
        case .eraser: EraserPill(model: model)
        case .lasso: LassoPill(model: model)
        case .text, .elements, .shapes, .image, .stickyNote, .laser: MediaOptions(model: model)
        }
    }
}

// MARK: - Pen

enum PenChoice: CaseIterable, Sendable {
    case fountain, ball, brush, pencil, highlighter, tape, shape

    init(_ tools: ToolState) {
        switch tools.pen {
        case .fountainPen: self = .fountain
        case .ballPen: self = tools.isShapePen ? .shape : .ball
        case .brushPen: self = .brush
        case .pencil: self = .pencil
        case .highlighter: self = .highlighter
        case .tape: self = .tape
        }
    }

    var action: ToolAction {
        switch self {
        case .fountain: .selectPen(.fountainPen)
        case .ball: .selectPen(.ballPen)
        case .brush: .selectPen(.brushPen)
        case .pencil: .selectPen(.pencil)
        case .highlighter: .selectPen(.highlighter)
        case .tape: .selectPen(.tape)
        case .shape: .selectShapePen
        }
    }

    var title: String {
        switch self {
        case .fountain: "Fountain pen"
        case .ball: "Ball pen"
        case .brush: "Brush pen"
        case .pencil: "Pencil"
        case .highlighter: "Highlighter"
        case .tape: "Tape"
        case .shape: "Shape pen"
        }
    }

    var icon: ChromeIcon {
        switch self {
        case .fountain: .pen
        case .ball: .ballPen
        case .brush: .brushPen
        case .pencil: .pencil
        case .highlighter: .highlighter
        case .tape: .tape
        case .shape: .shapePen
        }
    }
}

struct PenPill: View {
    let model: EditorModel
    /// The quick colour whose popover is open. On the row, because its own dot can go away meanwhile.
    @State private var openSlot: Int?

    var body: some View {
        let model = model, preset = model.tools.preset
        let open: @MainActor (Int) -> Void = { openSlot = $0 }
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(PenChoice.allCases, id: \.self) { @Sendable in PenChoiceCell(model: model, choice: $0) }
            }
            .background(alignment: .leading) {
                SelectionTile(slot: PenChoice.allCases.firstIndex(of: PenChoice(model.tools)))
            }
            PillDivider()
            HStack(spacing: 0) {
                ForEach(preset.widths.indices, id: \.self) { @Sendable in WidthCell(model: model, slot: $0) }
            }
            .background(alignment: .leading) {
                SelectionTile(slot: preset.widths.firstIndex(of: preset.style.width))
            }
            PillDivider()
            // By slot, so that a swatch stays the same view while its colour changes.
            HStack(spacing: 0) {
                ForEach(preset.colors.indices, id: \.self) { @Sendable in PenColorButton(model: model, slot: $0, open: open) }
            }
            .popover(isPresented: Binding(get: { openSlot != nil }, set: { if !$0 { openSlot = nil } })) {
                ColorPopover(model: model, slot: openSlot)
            }
            MoreColorsButton(model: model)
        }
        .motion(Motion.standard, value: model.tools.pen)
        .motion(Motion.standard, value: preset.colors.count)
    }
}

private struct PenChoiceCell: View {
    let model: EditorModel
    let choice: PenChoice

    nonisolated init(model: EditorModel, choice: PenChoice) {
        self.model = model
        self.choice = choice
    }

    var body: some View { PenButton(model: model, choice: choice) }
}

private struct PenButton: View {
    let model: EditorModel
    let choice: PenChoice
    @State private var showsSettings = false

    var body: some View {
        let isOn = PenChoice(model.tools) == choice
        Button {
            if isOn { showsSettings = true } else { model.send(choice.action) }
        } label: { PillIcon(icon: choice.icon, isOn: isOn, hasTile: false) }
            .buttonStyle(ChromeButtonStyle())
            .accessibilityLabel(choice.title)
            .accessibilityHint(isOn ? "Opens its settings" : "")
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .popover(isPresented: $showsSettings) { PenSettings(model: model, title: choice.title) }
    }
}

/// A 44 pt line that stands for a thickness.
struct WidthSample: View {
    let width: Float
    let tool: InkTool
    let isOn: Bool

    var body: some View {
        Capsule()
            .fill(isOn ? ChromeColor.accent : ChromeColor.ink)
            .frame(width: 24, height: PenWidth.sample(width, tool: tool))
            .frame(width: 44, height: 44)
            .contentShape(.rect)
            .motion(Motion.quick, value: isOn)
    }
}

private struct WidthCell: View {
    let model: EditorModel
    let slot: Int

    nonisolated init(model: EditorModel, slot: Int) {
        self.model = model
        self.slot = slot
    }

    var body: some View { WidthButton(model: model, slot: slot) }
}

private struct WidthButton: View {
    let model: EditorModel
    let slot: Int
    @State private var isEditing = false

    var body: some View {
        // The row can shrink while this view is still on its way out.
        if model.tools.preset.widths.indices.contains(slot) { button(model.tools.preset.widths[slot]) }
    }

    private func button(_ width: Float) -> some View {
        let isOn = model.tools.penStyle.width == width
        return Button {
            if isOn { isEditing = true } else { model.send(.setPenWidth(width)) }
        } label: {
            WidthSample(width: width, tool: model.tools.pen, isOn: isOn)
        }
        .buttonStyle(ChromeButtonStyle())
        .accessibilityLabel("Thickness \(slot + 1), \(PenWidth.label(PenWidth.millimetres(width)))")
        .accessibilityHint(isOn ? "Opens the thickness slider" : "")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .popover(isPresented: $isEditing) { WidthEditor(model: model, slot: slot, width: width) }
    }
}

private struct WidthEditor: View {
    let model: EditorModel
    let slot: Int
    /// A preset can start out wider than the usual range.
    @State private var range: ClosedRange<Double>
    @State private var millimetres: Double

    init(model: EditorModel, slot: Int, width: Float) {
        self.model = model
        self.slot = slot
        let now = PenWidth.millimetres(width)
        let usual = PenWidth.range(for: model.tools.pen)
        // Kept while the slider is dragged, so that it does not shrink under the finger.
        _range = State(initialValue: min(usual.lowerBound, now)...max(usual.upperBound, now))
        _millimetres = State(initialValue: now)
    }

    var body: some View {
        PopoverBody(width: 280) {
            VStack(spacing: 12) {
                HStack {
                    Text("Thickness").font(.headline)
                    Spacer()
                    Text(PenWidth.label(millimetres)).monospacedDigit().foregroundStyle(ChromeColor.quiet)
                }
                PenPreview(model: model, style: model.tools.penStyle)
                Slider(value: $millimetres, in: range, label: { Text("Thickness") })
                    .frame(minHeight: 44)
                    .accessibilityValue(PenWidth.label(millimetres))
            }
        }
        .onChange(of: millimetres) { _, new in model.send(.editPenWidth(slot: slot, PenWidth.points(new))) }
    }
}

private struct PenColorButton: View {
    let model: EditorModel
    let slot: Int
    let open: @MainActor (Int) -> Void

    nonisolated init(model: EditorModel, slot: Int, open: @escaping @MainActor (Int) -> Void) {
        self.model = model
        self.slot = slot
        self.open = open
    }

    var body: some View {
        // The row can shrink while this view is still on its way out.
        if model.tools.preset.colors.indices.contains(slot) { button(model.tools.preset.colors[slot]) }
    }

    private func button(_ color: InkColor) -> some View {
        let isOn = model.tools.penStyle.color == color
        return Button {
            if isOn { open(slot) } else { model.send(.setPenColor(color)) }
        } label: { ColorSwatch(color: model.shownPenColor(color), isOn: isOn) }
            .buttonStyle(ChromeButtonStyle())
            .accessibilityLabel(color.chromeName)
            .accessibilityHint(isOn ? "Opens the colours" : "")
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct MoreColorsButton: View {
    let model: EditorModel
    @State private var showsColors = false

    var body: some View {
        Button { showsColors = true } label: { PillIcon(icon: .plus) }
            .buttonStyle(ChromeButtonStyle())
            .accessibilityLabel("More colours")
            .popover(isPresented: $showsColors) { ColorPopover(model: model, slot: nil) }
    }
}

// MARK: - Eraser

struct EraserPill: View {
    /// Page points.
    static let radii: [CGFloat] = [4, 8, 16]

    let model: EditorModel
    @State private var showsOptions = false

    var body: some View {
        let model = model, settings = model.tools.eraser
        HStack(spacing: 0) {
            PillChoice(title: "Precision", isOn: settings.mode == .precision) { model.setEraser(mode: .precision) }
            PillChoice(title: "Standard", isOn: settings.mode == .standard) { model.setEraser(mode: .standard) }
            PillChoice(title: "Whole stroke", isOn: settings.mode == .stroke) { model.setEraser(mode: .stroke) }
            PillDivider()
            HStack(spacing: 0) {
                ForEach(EraserPill.radii.indices, id: \.self) { @Sendable in EraserSize(model: model, slot: $0) }
            }
            .background(alignment: .leading) {
                SelectionTile(slot: EraserPill.radii.firstIndex(of: settings.radius))
            }
            PillDivider()
            Button { showsOptions = true } label: {
                PillIcon(icon: .options, isOn: settings.target != .everything || settings.autoDeselect)
            }
            .buttonStyle(ChromeButtonStyle())
            .accessibilityLabel("Eraser options")
            .popover(isPresented: $showsOptions) { EraserOptions(model: model) }
        }
    }
}

private struct EraserSize: View {
    let model: EditorModel
    let slot: Int

    nonisolated init(model: EditorModel, slot: Int) {
        self.model = model
        self.slot = slot
    }

    var body: some View {
        let radius = EraserPill.radii[slot]
        let isOn = radius == model.tools.eraser.radius
        Button { model.setEraser(radius: radius) } label: {
            Circle()
                .fill(isOn ? ChromeColor.accent : ChromeColor.quiet)
                .frame(width: 8 + CGFloat(slot) * 7, height: 8 + CGFloat(slot) * 7)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .motion(Motion.quick, value: isOn)
        }
        .buttonStyle(ChromeButtonStyle())
        .accessibilityLabel(["Small eraser", "Medium eraser", "Large eraser"][slot])
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct EraserOptions: View {
    @Bindable var model: EditorModel
    @State private var isClearing = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PopoverBody(width: 320) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Eraser").font(.headline)
                Toggle("Highlighter only", isOn: $model.erasesHighlighterOnly).frame(minHeight: 44)
                Toggle("Tape only", isOn: $model.erasesTapeOnly).frame(minHeight: 44)
                Toggle("Return to previous tool", isOn: $model.eraserReturns).frame(minHeight: 44)
                Divider()
                Button("Clear page", role: .destructive) { isClearing = true }
                    .buttonStyle(.borderless)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .modifier(ClearPageQuestion(model: model, isAsking: $isClearing) { dismiss() })
    }
}

/// Asks how much of the page goes. For the eraser options and the More menu.
struct ClearPageQuestion: ViewModifier {
    let model: EditorModel
    @Binding var isAsking: Bool
    var done: () -> Void = {}

    func body(content: Content) -> some View {
        content.alert("Clear this page?", isPresented: $isAsking) {
            Button("Clear page", role: .destructive) { clear(.everything) }
            Button("Only writing", role: .destructive) { clear(.writing) }
            Button("Only highlighter", role: .destructive) { clear(.highlighter) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\u{201C}Clear page\u{201D} removes all ink and everything placed on the page. Undo brings it back.")
        }
    }

    private func clear(_ part: EditorModel.ClearedPart) {
        model.clearPage(part)
        done()
    }
}

// MARK: - Lasso

struct LassoPill: View {
    let model: EditorModel
    @State private var showsFilter = false

    var body: some View {
        let settings = model.tools.lasso
        HStack(spacing: 0) {
            PillChoice(title: "Freehand", isOn: settings.shape == .freehand) {
                model.send(.setLasso(LassoSettings(shape: .freehand, filter: settings.filter)))
            }
            PillChoice(title: "Rectangle", isOn: settings.shape == .rectangle) {
                model.send(.setLasso(LassoSettings(shape: .rectangle, filter: settings.filter)))
            }
            PillDivider()
            Button { showsFilter = true } label: {
                HStack(spacing: 6) {
                    ChromeIcon.filter.image.font(.system(size: 18, weight: .medium))
                    Text(LassoTypes.summary(settings.filter)).font(.system(size: 15)).lineLimit(1)
                }
                .foregroundStyle(settings.filter == .all ? .primary : ChromeColor.accent)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(ChromeButtonStyle())
            .accessibilityHint("Chooses what the lasso picks up")
            .popover(isPresented: $showsFilter) { LassoFilter(model: model) }
        }
    }
}

enum LassoTypes {
    struct Entry: Identifiable, Sendable {
        let title: String
        let filter: LassoSettings.Filter
        var id: String { title }
    }

    static let entries = [
        Entry(title: "Handwriting", filter: .handwriting),
        Entry(title: "Highlighter", filter: .highlighter),
        Entry(title: "Images", filter: .images),
        Entry(title: "Text", filter: .text),
        Entry(title: "Shapes", filter: .shapes),
        Entry(title: "Sticky notes", filter: .stickyNotes),
        Entry(title: "Tape", filter: .tape),
    ]

    static func summary(_ filter: LassoSettings.Filter) -> String {
        let chosen = entries.filter { filter.contains($0.filter) }
        return switch chosen.count {
        case entries.count: "All types"
        case 0: "Nothing"
        case 1: chosen[0].title
        default: "\(chosen.count) types"
        }
    }
}

private struct LassoFilter: View {
    let model: EditorModel

    var body: some View {
        let model = model
        PopoverBody(width: 280) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Select").font(.headline).padding(.bottom, 4)
                ForEach(LassoTypes.entries) { @Sendable in LassoTypeRow(model: model, entry: $0) }
                Divider()
                Button("Select all types") {
                    model.send(.setLasso(LassoSettings(shape: model.tools.lasso.shape, filter: .all)))
                }
                    .buttonStyle(.borderless)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .disabled(model.tools.lasso.filter == .all)
            }
        }
    }
}

private struct LassoTypeRow: View {
    let model: EditorModel
    let entry: LassoTypes.Entry

    nonisolated init(model: EditorModel, entry: LassoTypes.Entry) {
        self.model = model
        self.entry = entry
    }

    var body: some View {
        let lasso = model.tools.lasso
        let isOn = lasso.filter.contains(entry.filter)
        Button {
            model.send(.setLasso(LassoSettings(shape: lasso.shape,
                                               filter: lasso.filter.symmetricDifference(entry.filter))))
        } label: {
            HStack {
                Text(entry.title)
                Spacer()
                if isOn { ChromeIcon.checkmark.image.foregroundStyle(ChromeColor.accent) }
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // A lasso that picks up nothing would look broken, so the last type stays on.
        .disabled(lasso.filter == entry.filter)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
