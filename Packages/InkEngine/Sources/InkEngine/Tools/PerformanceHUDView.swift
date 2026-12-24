import CoreContracts
import UIKit

/// A small read-only panel with live drawing measurements.
@MainActor
public final class PerformanceHUDView: UIView {
    private let counters: PerformanceCounters
    private let frameRate = PerformanceHUDView.makeLabel("Frames per second")
    private let gpuTime = PerformanceHUDView.makeLabel("GPU time")
    private let textureMemory = PerformanceHUDView.makeLabel("Texture memory")
    private let pencilRate = PerformanceHUDView.makeLabel("Pencil sample rate")
    private var refreshTask: Task<Void, Never>?

    public init(counters: PerformanceCounters) {
        self.counters = counters
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        clipsToBounds = true

        let background = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
        let stack = UIStackView(arrangedSubviews: [frameRate, gpuTime, textureMemory, pencilRate])
        stack.axis = .vertical
        stack.alignment = .trailing
        stack.spacing = 2
        background.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(background)
        background.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            background.topAnchor.constraint(equalTo: topAnchor),
            background.bottomAnchor.constraint(equalTo: bottomAnchor),
            background.leadingAnchor.constraint(equalTo: leadingAnchor),
            background.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            // Keeps the panel from resizing as digits come and go.
            stack.widthAnchor.constraint(greaterThanOrEqualToConstant: 84),
        ])
        refresh()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override public var isHidden: Bool {
        didSet { updateRefreshing() }
    }

    override public func didMoveToWindow() {
        super.didMoveToWindow()
        updateRefreshing()
    }

    private func updateRefreshing() {
        guard window != nil, !isHidden else {
            refreshTask?.cancel()
            refreshTask = nil
            return
        }
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func refresh() {
        let values = counters.read()
        show(String(format: "%.0f", values.framesPerSecond),
             ProcessInfo.processInfo.isLowPowerModeEnabled ? "fps, Low Power" : "fps", in: frameRate)
        show(String(format: "%.1f", values.gpuMilliseconds), "ms", in: gpuTime)
        show(String(format: "%.1f", Double(values.textureBytes) / 1_048_576), "MB", in: textureMemory)
        show(String(format: "%.0f", values.pencilHertz), "Hz", in: pencilRate)
    }

    private func show(_ value: String, _ unit: String, in label: UILabel) {
        let text = "\(value) \(unit)"
        label.text = text
        label.accessibilityValue = text
    }

    private static func makeLabel(_ name: String) -> UILabel {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        label.textColor = .label
        label.accessibilityLabel = name
        return label
    }
}
