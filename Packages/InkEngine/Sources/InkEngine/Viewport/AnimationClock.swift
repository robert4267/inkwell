import QuartzCore

/// Ticks once per display refresh while something moves, and not at all otherwise.
@MainActor
final class AnimationClock: NSObject {
    private let tick: @MainActor () -> Bool
    private var link: CADisplayLink?
    private var frameTime: TimeInterval?

    /// `tick` returns whether to go on.
    init(tick: @escaping @MainActor () -> Bool) {
        self.tick = tick
        super.init()
    }

    /// The first tick has come and more will follow.
    var isTicking: Bool { frameTime != nil }

    /// While ticking, the time the current frame will be shown, so all movement shares one
    /// evenly spaced clock.
    var now: TimeInterval { frameTime ?? CACurrentMediaTime() }

    func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ sender: CADisplayLink) {
        frameTime = sender.targetTimestamp
        guard !tick() else { return }
        sender.invalidate()
        link = nil
        frameTime = nil
    }
}
