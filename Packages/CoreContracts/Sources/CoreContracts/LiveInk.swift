import Synchronization

/// Hands the newest live stroke from touch handling to the renderer without queueing.
/// The main actor posts; the renderer reads once per frame.
public final class LiveInkMailbox: Sendable {
    private let current = Mutex<LiveStroke?>(nil)

    public init() {}

    /// Drops updates older than the one already held for the same stroke.
    public func post(_ stroke: LiveStroke) {
        current.withLock { held in
            if let held, held.id == stroke.id, held.generation > stroke.generation { return }
            held = stroke
        }
    }

    /// Clears only if that stroke is still the current one, so a new stroke is never lost.
    public func clear(_ id: StrokeID) {
        current.withLock { if $0?.id == id { $0 = nil } }
    }

    public func latest() -> LiveStroke? { current.withLock { $0 } }
}

/// Live measurements for the performance display.
public final class PerformanceCounters: Sendable {
    public struct Values: Equatable, Sendable {
        public var framesPerSecond: Double = 0
        public var gpuMilliseconds: Double = 0
        public var textureBytes: Int = 0
        public var pencilHertz: Double = 0
        public init() {}
    }

    private let values = Mutex(Values())

    public init() {}

    public func update(_ change: (inout Values) -> Void) { values.withLock { change(&$0) } }
    public func read() -> Values { values.withLock { $0 } }
}
