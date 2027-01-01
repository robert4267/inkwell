import CoreContracts
import SwiftUI

/// The movable ruler, shown while `model.ruler` is set.
struct RulerOverlay: View {
    let model: EditorModel

    var body: some View {
        if let ruler = model.ruler {
            let owner = model
            GeometryReader { @Sendable space in RulerRoom(model: owner, ruler: ruler, size: space.size) }
        }
    }
}

/// Made off the main thread at times, so it only passes values on.
private struct RulerRoom: View {
    let model: EditorModel
    let ruler: RulerEdge
    let size: CGSize

    nonisolated init(model: EditorModel, ruler: RulerEdge, size: CGSize) {
        self.model = model
        self.ruler = ruler
        self.size = size
    }

    var body: some View { RulerSurface(model: model, ruler: ruler, room: size) }
}

/// One finger moves the ruler, two turn it. The pencil reaches the canvas everywhere except on
/// the three buttons in the middle, which stay clear of both edges.
private struct RulerSurface: View {
    let model: EditorModel
    let ruler: RulerEdge
    let room: CGSize
    @AppStorage(RulerUnit.storageKey) private var unit = RulerUnit.centimetre
    /// Follows the fingers exactly, without snapping.
    @State private var held: RulerEdge?
    @State private var isTypingAngle = false
    @State private var typedAngle = ""

    private static let controlsWidth: CGFloat = 156

    private var transform: PageTransform { model.camera.transform }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Not the stored thickness, which follows a pinch one step behind.
            RulerDrawing(ruler: ruler.with(thickness: RulerEdge.bodyHeight / transform.zoom),
                         transform: transform, unit: unit)
            FingerDragArea(surface: CanvasHostView.self, maximumFingers: 2, takesTaps: true, contains: contains, onDrag: drag)
                .allowsHitTesting(false)
            placedControls(in: visible(room))
        }
        .sensoryFeedback(.alignment, trigger: snappedStep) { _, new in held != nil && new != nil }
        .onChange(of: transform.zoom, initial: true) { _, zoom in
            // While it fades out it must not come back.
            guard model.ruler != nil else { return }
            // The ruler keeps its height on screen, so its edges move on the page.
            model.ruler = ruler.with(thickness: RulerEdge.bodyHeight / zoom)
        }
        .alert("Ruler angle", isPresented: $isTypingAngle) {
            TextField(RulerAngle.text(ruler.angle), text: $typedAngle).keyboardType(.numbersAndPunctuation)
            Button("Cancel", role: .cancel) {}
            Button("Set", action: setTypedAngle)
        }
    }

    /// Changes whenever the ruler clicks into another multiple of 15 degrees.
    private var snappedStep: Int? {
        let steps = ruler.angle * 180 / .pi / RulerAngle.snap
        return abs(steps - steps.rounded()) < 0.0001 ? Int(steps.rounded()) : nil
    }

    // MARK: Controls

    /// The canvas without the part under the zoom window.
    private func visible(_ size: CGSize) -> CGRect {
        let covered = model.showsZoomWindow ? model.zoomWindow.coveredHeight : 0
        return CGRect(x: 0, y: 0, width: size.width, height: max(0, size.height - covered))
    }

    /// The spot on the ruler nearest to the middle of the view.
    private func controlsCenter(in visible: CGRect) -> CGPoint {
        let reach = max(0, unit.length / 2 - Self.controlsWidth / 2 / transform.zoom)
        let along = ruler.local(transform.toPage(CGPoint(x: visible.midX, y: visible.midY))).x
        return transform.toView(ruler.point(along: min(max(along, -reach), reach)))
    }

    @ViewBuilder private func placedControls(in visible: CGRect) -> some View {
        let center = controlsCenter(in: visible)
        if visible.contains(center) {
            controls
                .rotationEffect(.radians(RulerAngle.upright(ruler.angle)))
                .position(center)
        } else {
            Button { bringBack(to: visible) } label: {
                Label("Bring ruler here", systemImage: "ruler")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(.regularMaterial, in: Capsule())
            }
            .buttonStyle(.plain)
            .position(x: visible.midX, y: max(visible.maxY - 60, visible.midY))
        }
    }

    private var controls: some View {
        HStack(spacing: 0) {
            Button {
                typedAngle = ""
                isTypingAngle = true
            } label: {
                label(Text(RulerAngle.text(ruler.angle)), width: 68)
            }
            .accessibilityLabel(Text("Ruler angle"))
            .accessibilityValue(Text(RulerAngle.text(ruler.angle)))
            Button { unit = unit.other } label: { label(Text(unit.symbol), width: 44) }
                .accessibilityLabel(Text("Ruler unit"))
                .accessibilityValue(Text(unit == .centimetre ? "Centimetres" : "Inches"))
            Button { model.ruler = nil } label: { label(Text(Image(systemName: "xmark")), width: 44) }
                .accessibilityLabel(Text("Close ruler"))
        }
        .buttonStyle(.plain)
        .frame(width: Self.controlsWidth, height: 44)
    }

    private func label(_ text: Text, width: CGFloat) -> some View {
        text.font(.system(size: 15, weight: .semibold).monospacedDigit())
            .foregroundStyle(Color.primary)
            .frame(width: width, height: 44)
            .contentShape(Rectangle())
    }

    private func setTypedAngle() {
        guard let angle = RulerAngle.parse(typedAngle) else { return }
        model.ruler = ruler.with(angle: angle)
    }

    private func bringBack(to visible: CGRect) {
        model.ruler = ruler.with(center: transform.toPage(CGPoint(x: visible.midX, y: visible.midY)))
    }

    // MARK: Fingers

    private func contains(_ point: CGPoint) -> Bool {
        model.ruler?.contains(transform.toPage(point), length: unit.length) == true
    }

    private func drag(_ drag: FingerDrag) {
        switch drag {
        case .began:
            held = model.ruler
        case .moved(let delta, let rotation, let center):
            guard let old = held else { return }
            let zoom = transform.zoom
            // `center` is where the fingers are now, so the turn happens around where they were.
            let pivot = transform.toPage(CGPoint(x: center.x - delta.dx, y: center.y - delta.dy))
            let new = old.moved(by: CGVector(dx: delta.dx / zoom, dy: delta.dy / zoom),
                                rotation: rotation, around: pivot)
            held = new
            model.ruler = new.with(angle: RulerAngle.snapped(new.angle))
        case .ended:
            held = nil
        }
    }
}

/// The ruler's body and marks under any page transform. Only the visible part is drawn.
struct RulerDrawing: View {
    let ruler: RulerEdge
    let transform: PageTransform
    let unit: RulerUnit

    var body: some View {
        let art = RulerArt(ruler: ruler, transform: transform, unit: unit)
        Canvas { @Sendable context, size in art.draw(in: context, size: size) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Apart from the view, because SwiftUI may draw off the main thread.
private struct RulerArt: Sendable {
    let ruler: RulerEdge
    let transform: PageTransform
    let unit: RulerUnit

    func draw(in context: GraphicsContext, size: CGSize) {
        let zoom = transform.zoom
        let half = unit.length / 2
        let page = transform.toPage(CGRect(origin: .zero, size: size))
        let span = ruler.span(of: page)
        let low = max(span.lowerBound - ruler.thickness, -half), high = min(span.upperBound + ruler.thickness, half)
        guard low < high else { return }

        var context = context
        let center = transform.toView(ruler.center)
        context.translateBy(x: center.x, y: center.y)
        context.rotate(by: .radians(ruler.angle))

        let edge = ruler.thickness * zoom / 2
        let body = Path(CGRect(x: low * zoom, y: -edge, width: (high - low) * zoom, height: edge * 2))
        context.fill(body, with: .color(Color(uiColor: .systemGray5).opacity(0.72)))
        context.stroke(body, with: .color(Color(uiColor: .systemGray)), lineWidth: 1)

        var lines = Path()
        for mark in RulerScale.marks(unit, in: (low + half)...(high + half), zoom: zoom) {
            let x = (mark.position - half) * zoom
            let length: CGFloat = switch mark.size {
            case .unit: 11
            case .half: 8
            case .small: 5
            }
            for side in [-edge, edge] {
                lines.move(to: CGPoint(x: x, y: side))
                lines.addLine(to: CGPoint(x: x, y: side < 0 ? side + length : side - length))
            }
            guard let number = mark.number, number > 0, number < unit.count else { continue }
            context.draw(Text("\(number)").font(.system(size: 9, weight: .medium)).foregroundStyle(Color.primary),
                         at: CGPoint(x: x, y: -edge + 16.5))
        }
        context.stroke(lines, with: .color(.primary.opacity(0.75)), lineWidth: 0.75)
    }
}
