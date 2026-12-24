import CoreContracts
import InkEngine
import SwiftUI

// MARK: Lasso

struct LassoTrail: View {
    let model: EditorModel

    var body: some View {
        LassoTrailHost(points: model.trace.lasso, isRectangle: model.tools.lasso.shape == .rectangle,
                       camera: model.camera.transform)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct LassoTrailHost: UIViewRepresentable {
    let points: [CGPoint]
    let isRectangle: Bool
    let camera: PageTransform

    func makeUIView(context: Context) -> LassoTrailView { LassoTrailView(frame: .zero) }

    func updateUIView(_ view: LassoTrailView, context: Context) {
        view.show(points, isRectangle: isRectangle, camera: camera)
    }
}

final class LassoTrailView: UIView {
    private let line = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        line.lineWidth = 2
        line.lineCap = .round
        line.lineJoin = .round
        line.lineDashPattern = [7, 6]
        layer.addSublayer(line)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    func show(_ points: [CGPoint], isRectangle: Bool, camera: PageTransform) {
        guard points.count > 1, let first = points.first, let last = points.last else {
            guard line.path != nil else { return }
            line.removeAllAnimations()
            line.path = nil
            return
        }
        let path = CGMutablePath()
        if isRectangle {
            path.addRect(CGRect(x: min(first.x, last.x), y: min(first.y, last.y),
                                width: abs(last.x - first.x), height: abs(last.y - first.y)))
        } else {
            path.addLines(between: points)
        }
        var place = CGAffineTransform(a: camera.zoom, b: 0, c: 0, d: camera.zoom, tx: camera.origin.x, ty: camera.origin.y)
        let accent = UIColor.mediaAccent.resolvedColor(with: traitCollection)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        line.path = path.copy(using: &place)
        line.strokeColor = accent.cgColor
        line.fillColor = accent.withAlphaComponent(0.08).cgColor
        CATransaction.commit()
        guard line.animation(forKey: "march") == nil, !UIAccessibility.isReduceMotionEnabled else { return }
        let march = CABasicAnimation(keyPath: "lineDashPhase")
        march.fromValue = 13
        march.toValue = 0
        march.duration = 0.6
        march.repeatCount = .infinity
        line.add(march, forKey: "march")
    }
}

// MARK: Laser

struct LaserTrail: View {
    let model: EditorModel

    var body: some View {
        LaserHost(points: model.trace.laser, phase: model.trace.laserPhase, settings: model.tools.laser,
                  camera: model.camera.transform)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct LaserHost: UIViewRepresentable {
    let points: [CGPoint]
    let phase: InputPhase
    let settings: LaserSettings
    let camera: PageTransform

    func makeUIView(context: Context) -> LaserView { LaserView(frame: .zero) }

    func updateUIView(_ view: LaserView, context: Context) {
        view.update(points, phase: phase, settings: settings, camera: camera)
    }
}

/// A glowing dot or line. Core Animation does the fading, so nothing runs while it is idle.
final class LaserView: UIView {
    static let fade: CFTimeInterval = 0.6

    /// One sweep of the laser: a coloured glow with a bright core.
    private final class Beam {
        let glow = CAShapeLayer()
        let core = CAShapeLayer()
        var points: [CGPoint] = []
        let isDot: Bool

        init(_ settings: LaserSettings) {
            isDot = settings.mode == .dot
            let color = settings.color.uiColor.cgColor
            for layer in [glow, core] {
                layer.lineCap = .round
                layer.lineJoin = .round
            }
            glow.shadowColor = color
            glow.shadowOpacity = 1
            glow.shadowRadius = 7
            glow.shadowOffset = .zero
            glow.addSublayer(core)
            let white = UIColor.white.withAlphaComponent(0.9).cgColor
            glow.fillColor = isDot ? color : nil
            core.fillColor = isDot ? white : nil
            glow.strokeColor = isDot ? nil : color
            core.strokeColor = isDot ? nil : white
            glow.lineWidth = 5
            core.lineWidth = 1.5
        }

        func place(_ camera: PageTransform) {
            guard let last = points.last else { return }
            if isDot {
                let center = camera.toView(last)
                glow.path = CGPath(ellipseIn: CGRect(x: center.x - 7, y: center.y - 7, width: 14, height: 14), transform: nil)
                core.path = CGPath(ellipseIn: CGRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6), transform: nil)
                return
            }
            let path = CGMutablePath()
            path.addLines(between: points.map { camera.toView($0) })
            // A line without length still shows its round caps.
            if points.count == 1 { path.addLine(to: camera.toView(last)) }
            glow.path = path
            core.path = path
        }
    }

    private var active: Beam?
    private var fading: [Beam] = []
    private var seen: (points: [CGPoint], phase: InputPhase) = ([], .ended)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    func update(_ points: [CGPoint], phase: InputPhase, settings: LaserSettings, camera: PageTransform) {
        // Zooming also ends up here, with positions that were already added.
        if points != seen.points || phase != seen.phase {
            seen = (points, phase)
            add(points, phase: phase, settings: settings)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        active?.place(camera)
        for beam in fading { beam.place(camera) }
        CATransaction.commit()
        if phase == .ended || phase == .cancelled, let beam = active {
            active = nil
            fadeOut(beam)
        }
    }

    private func add(_ points: [CGPoint], phase: InputPhase, settings: LaserSettings) {
        if phase == .began, let old = active {
            active = nil
            fadeOut(old)
        }
        guard !points.isEmpty else { return }
        if active == nil {
            // The end of a sweep that was never seen to begin.
            guard phase == .began || phase == .moved else { return }
            let beam = Beam(settings)
            layer.addSublayer(beam.glow)
            active = beam
        }
        active?.points += points
    }

    private func fadeOut(_ beam: Beam) {
        fading.append(beam)
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 1
        animation.toValue = 0
        animation.duration = Self.fade
        beam.glow.opacity = 0
        beam.glow.add(animation, forKey: "fade")
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(LaserView.fade))
            beam.glow.removeFromSuperlayer()
            self?.fading.removeAll { $0 === beam }
        }
    }
}

// MARK: Hover

/// Shows where the pencil will land and how wide it draws.
struct HoverRing: View {
    let model: EditorModel

    var body: some View {
        if let hover = model.trace.hover, let look {
            let size = max(look.diameter * model.camera.transform.zoom, 4)
            Circle()
                .fill(look.fill)
                .overlay { Circle().stroke(Color.primary.opacity(0.45), lineWidth: 1) }
                .frame(width: size, height: size)
                .position(model.camera.transform.toView(hover.location))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var look: (diameter: CGFloat, fill: Color)? {
        switch model.tools.active {
        case .ink(let style):
            let color = style.color.adapted(toDarkPaper: model.page.paper.isDark)
            return (CGFloat(style.width), Color(uiColor: color.uiColor).opacity(0.5))
        case .eraser(let settings): return (settings.radius * 2, .clear)
        case .laser: return (6 / model.camera.transform.zoom, Color(uiColor: model.tools.laser.color.uiColor))
        case .lasso, .pointer, .readOnly: return nil
        }
    }
}
