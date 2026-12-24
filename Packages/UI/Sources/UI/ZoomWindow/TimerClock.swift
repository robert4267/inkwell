/// A countdown or stopwatch. Holds only moments in time, so it is right after any pause of the app.
struct TimerClock: Equatable, Sendable {
    typealias Instant = ContinuousClock.Instant

    enum Mode: Sendable { case countdown, stopwatch }

    private(set) var mode = Mode.countdown
    /// Length of the countdown.
    private(set) var duration: Duration = .seconds(5 * 60)
    /// Time counted before the current run.
    private var counted: Duration = .zero
    private var startedAt: Instant?

    var isRunning: Bool { startedAt != nil }
    var isAtStart: Bool { startedAt == nil && counted == .zero }

    /// When a running countdown is over. Nil when there is nothing to wait for.
    var end: Instant? {
        guard mode == .countdown, let startedAt else { return nil }
        return startedAt.advanced(by: duration - counted)
    }

    func elapsed(at now: Instant) -> Duration {
        guard let startedAt else { return counted }
        let total = counted + max(.zero, startedAt.duration(to: now))
        return mode == .countdown ? min(total, duration) : total
    }

    func remaining(at now: Instant) -> Duration { duration - elapsed(at: now) }

    func isOver(at now: Instant) -> Bool { mode == .countdown && elapsed(at: now) >= duration }

    mutating func start(at now: Instant) {
        guard startedAt == nil else { return }
        if isOver(at: now) { counted = .zero }
        startedAt = now
    }

    mutating func pause(at now: Instant) {
        counted = elapsed(at: now)
        startedAt = nil
    }

    mutating func reset() {
        counted = .zero
        startedAt = nil
    }

    mutating func setMode(_ new: Mode) {
        guard new != mode else { return }
        mode = new
        reset()
    }

    mutating func setDuration(_ new: Duration) {
        duration = max(.seconds(1), new)
        reset()
    }

    /// Whole seconds left while counting down, tenths while counting up.
    func text(at now: Instant) -> String {
        switch mode {
        case .countdown:
            let left = remaining(at: now).components
            return Self.clock(left.seconds + (left.attoseconds > 0 ? 1 : 0))
        case .stopwatch:
            let time = elapsed(at: now).components
            return "\(Self.clock(time.seconds)).\(time.attoseconds / 100_000_000_000_000_000)"
        }
    }

    private static func clock(_ seconds: Int64) -> String {
        func two(_ value: Int64) -> String { value < 10 ? "0\(value)" : "\(value)" }
        let minutes = seconds / 60 % 60
        return seconds < 3600
            ? "\(two(minutes)):\(two(seconds % 60))"
            : "\(seconds / 3600):\(two(minutes)):\(two(seconds % 60))"
    }
}
