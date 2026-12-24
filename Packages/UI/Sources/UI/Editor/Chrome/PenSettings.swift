import CoreContracts
import SwiftUI

/// Settings of the pen in hand. Shows only what has an effect on it.
struct PenSettings: View {
    @Bindable var model: EditorModel
    let title: String

    private var tool: InkTool { model.tools.pen }

    var body: some View {
        PopoverBody(width: 320) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                PenPreview(model: model, style: model.tools.penStyle).padding(.vertical, 6)
                sliders
                pattern
                strokeSwitches
                if !PenWidth.isBroad(tool) { gestureSwitches }
            }
        }
    }

    private var hasNib: Bool { tool == .fountainPen || tool == .brushPen }

    @ViewBuilder
    private var sliders: some View {
        if hasNib { slider("Tip sharpness", $model.penSharpness) }
        if !PenWidth.isBroad(tool) { slider("Pressure sensitivity", $model.penSensitivity) }
        if hasNib { slider("Tip flatness", $model.penFlatness) }
        slider("Stabilisation", $model.penStabilization)
    }

    private func slider(_ title: String, _ value: Binding<Float>) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 12)
            Slider(value: value, in: 0...1, label: { Text(title) }).frame(width: 130)
        }
        .frame(minHeight: 44)
    }

    private var pattern: some View {
        Picker("Line", selection: $model.penPattern) {
            Text("Solid").tag(StrokePattern.solid)
            Text("Dashed").tag(StrokePattern.dashed)
            Text("Dotted").tag(StrokePattern.dotted)
        }
        .pickerStyle(.segmented)
        .frame(minHeight: 44)
    }

    @ViewBuilder
    private var strokeSwitches: some View {
        // Turning the pencil only shows with a flat tip.
        if hasNib || tool == .highlighter {
            toggle("React to pen rotation", $model.penReactsToRoll).disabled(hasNib && model.penFlatness == 0)
        }
        if !PenWidth.isBroad(tool) { toggle("Thickness follows speed", $model.penAdjustsWidthBySpeed) }
        if tool == .highlighter { toggle("Always draw straight", $model.keepsHighlighterStraight) }
        if tool == .tape {
            toggle("Always draw straight", $model.keepsTapeStraight)
            TapeButtons(model: model)
        }
    }

    @ViewBuilder
    private var gestureSwitches: some View {
        Divider()
        Text("All pens").font(.subheadline).foregroundStyle(ChromeColor.quiet).padding(.top, 6)
        toggle("Draw and hold for shapes", $model.usesDrawAndHold)
        toggle("Scribble to erase", $model.usesScribbleToErase)
        toggle("Circle to select", $model.usesCircleToSelect)
    }

    private func toggle(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(title, isOn: value).frame(minHeight: 44)
    }
}

/// Acts on all tape of the page. Its own view, because it looks through the page for tape.
private struct TapeButtons: View {
    let model: EditorModel

    var body: some View {
        VStack(spacing: 8) {
            Divider()
            HStack(spacing: 8) {
                Button { model.revealAllTape() } label: { title("Reveal all") }
                Button { model.hideAllTape() } label: { title("Hide all") }
            }
            Button(role: .destructive) { model.removeAllTape() } label: { title("Remove all") }
        }
        .buttonStyle(.bordered)
        .disabled(!model.hasTape)
    }

    private func title(_ text: String) -> some View { Text(text).frame(maxWidth: .infinity, minHeight: 32) }
}

/// A sample stroke on the paper of the current page, drawn by the real pen engine.
struct PenPreview: View {
    static let size = CGSize(width: 272, height: 64)
    private static let points = samplePoints()

    let model: EditorModel
    let style: InkStyle
    @State private var image: UIImage?
    /// Stays the same, so the thumbnail cache holds one picture instead of one per change.
    @State private var pageID = PageID()

    private struct Request: Equatable {
        let style: InkStyle
        let color: PaperColor
        let background: InkColor?
    }

    var body: some View {
        let paper = model.page.paper
        Rectangle()
            .fill(paper.background.chromeColor)
            .frame(height: PenPreview.size.height)
            .overlay {
                if let image { Image(uiImage: image).resizable().aspectRatio(contentMode: .fill) }
            }
            .clipShape(.rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1) }
            .accessibilityHidden(true)
            .task(id: Request(style: style, color: paper.color, background: paper.template.background)) {
                let plain = Paper(color: paper.color, template: PaperTemplate(
                    kind: .blank, background: paper.template.background))
                let sample = PageDocument(id: pageID, size: PenPreview.size, paper: plain,
                                          strokes: [Stroke(style: style, points: PenPreview.points)])
                let picture = await model.thumbnail(of: sample, maxPixels: Int(PenPreview.size.width) * 2)
                if !Task.isCancelled, let picture { image = picture }
            }
    }

    /// A wave that speeds up and is pressed harder in the middle.
    static func samplePoints() -> [StrokePoint] {
        let count = 120
        return (0...count).map { i in
            let t = Float(i) / Float(count)
            let x: Float = 24 + 224 * t
            let y: Float = 32 - 15 * sinf(t * 3 * .pi)
            let force: Float = 0.12 + 0.4 * sinf(t * .pi)
            return StrokePoint(x: x, y: y, force: force, altitude: 1, azimuth: 0.8, rollAngle: 0.8 + t,
                               timestamp: Double(i) / 120)
        }
    }
}
