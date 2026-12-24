import InkEngine
import SwiftUI

/// Hosts the Metal view and the performance display.
struct CanvasView: UIViewRepresentable {
    let model: EditorModel
    let showsPerformance: Bool
    /// Room taken by the zoom window at the bottom.
    let bottomInset: CGFloat

    func makeUIView(context: Context) -> CanvasHostView { CanvasHostView(model: model) }

    func updateUIView(_ view: CanvasHostView, context: Context) {
        view.hud.isHidden = !showsPerformance
        view.setBottomInset(bottomInset)
    }
}

final class CanvasHostView: UIView {
    let hud: PerformanceHUDView
    private let ink: InkMetalView
    private let model: EditorModel
    private var bottomInset: CGFloat = 0

    init(model: EditorModel) {
        self.model = model
        ink = InkMetalView(renderer: model.renderer)
        hud = PerformanceHUDView(counters: model.counters)
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        ink.isMultipleTouchEnabled = true
        addSubview(ink)
        model.input.attach(to: ink)
        model.viewport.attach(to: self, input: model.input)
        hud.isHidden = true
        hud.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hud)
        NSLayoutConstraint.activate([
            hud.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 12),
            hud.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -12),
        ])
        model.add(renderer: model.renderer, view: ink)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard ink.frame != bounds else { return }
        ink.frame = bounds
        model.layout(in: bounds.size)
    }

    func setBottomInset(_ inset: CGFloat) {
        guard inset != bottomInset else { return }
        bottomInset = inset
        model.viewport.setBottomInset(inset)
    }
}
