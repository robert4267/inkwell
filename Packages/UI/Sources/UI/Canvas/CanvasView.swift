import InkEngine
import SwiftUI

/// Hosts the Metal view and the performance display.
struct CanvasView: UIViewRepresentable {
    let model: CanvasModel
    let showsPerformance: Bool

    func makeUIView(context: Context) -> CanvasHostView { CanvasHostView(model: model) }

    func updateUIView(_ view: CanvasHostView, context: Context) {
        view.hud.isHidden = !showsPerformance
    }
}

final class CanvasHostView: UIView {
    let hud: PerformanceHUDView
    private let ink: InkMetalView
    private let model: CanvasModel

    init(model: CanvasModel) {
        self.model = model
        ink = InkMetalView(renderer: model.renderer)
        hud = PerformanceHUDView(counters: model.counters)
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        ink.isMultipleTouchEnabled = true
        addSubview(ink)
        hud.isHidden = true
        hud.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hud)
        NSLayoutConstraint.activate([
            hud.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 12),
            hud.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -12),
        ])
        model.input.attach(to: ink)
        model.metalView = ink
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard ink.frame != bounds else { return }
        ink.frame = bounds
        model.layout(in: bounds.size)
    }
}
