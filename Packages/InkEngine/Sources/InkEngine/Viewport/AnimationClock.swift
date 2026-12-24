import QuartzCore

/// Ticks once per display refresh while something moves, and not at all otherwise.
@MainActor
final class AnimationClock: NSObject {
    private let tick: @MainActor (TimeInterval) -> Bool
    private var link: CADisplayLink?

    /// `tick` gets the time the frame will be shown and returns whether to go on.
    init(tick: @escaping @MainActor (TimeInterval) -> Bool) {
        self.tick = tick
        super.init()
    }

    func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ sender: CADisplayLink) {
        guard !tick(sender.targetTimestamp) else { return }
        sender.invalidate()
        link = nil
    }
}
