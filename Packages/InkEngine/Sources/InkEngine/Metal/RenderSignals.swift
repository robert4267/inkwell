import CoreContracts
import Synchronization

/// State shared with Metal's completion threads. Holds plain values only.
final class RenderSignals: Sendable {
    static let frameSlots = 3

    private struct State {
        var framePending = false
        var tilesPending = false
        /// A frame was skipped because every slot was busy.
        var stalled = false
        /// Tile work is waiting for a frame to let go of a texture.
        var starved = false
        var freeSlots = Array(0..<RenderSignals.frameSlots)
        var completedFrame: UInt64 = 0
    }

    private let state = Mutex(State())

    /// True when the caller must enqueue the frame.
    func requestFrame() -> Bool {
        state.withLock { state in
            defer { state.framePending = true }
            return !state.framePending
        }
    }

    func beginFrame() { state.withLock { $0.framePending = false } }
    var isFramePending: Bool { state.withLock { $0.framePending } }

    func requestTiles() -> Bool {
        state.withLock { state in
            defer { state.tilesPending = true }
            return !state.tilesPending
        }
    }

    func beginTiles() { state.withLock { $0.tilesPending = false } }

    func acquireSlot() -> Int? {
        state.withLock {
            if let slot = $0.freeSlots.popLast() { return slot }
            $0.stalled = true
            return nil
        }
    }

    /// True when a frame was skipped while this slot was busy.
    func release(_ slot: Int) -> Bool {
        state.withLock { state in
            state.freeSlots.append(slot)
            defer { state.stalled = false }
            return state.stalled
        }
    }

    func setStarved(_ value: Bool) { state.withLock { $0.starved = value } }
    var isStarved: Bool { state.withLock { $0.starved } }
    var completedFrame: UInt64 { state.withLock { $0.completedFrame } }

    /// True when tile work was waiting for this frame.
    func complete(frame: UInt64) -> Bool {
        state.withLock { state in
            state.completedFrame = max(state.completedFrame, frame)
            defer { state.starved = false }
            return state.starved
        }
    }
}

/// Frame rate and smoothed GPU time of presented frames.
final class FrameMeter: Sendable {
    private struct State {
        var times: [Double] = []
        var gpu = 0.0
    }

    private static let window = 0.5
    private let state = Mutex(State())

    func record(at now: Double, gpuMilliseconds: Double, into counters: PerformanceCounters) {
        let (rate, gpu) = state.withLock { state -> (Double, Double) in
            state.times.removeAll { now - $0 > FrameMeter.window }
            state.times.append(now)
            state.gpu = state.gpu == 0 ? gpuMilliseconds : state.gpu * 0.9 + gpuMilliseconds * 0.1
            let span = now - (state.times.first ?? now)
            return (span > 0 ? Double(state.times.count - 1) / span : 0, state.gpu)
        }
        counters.update {
            $0.framesPerSecond = rate
            $0.gpuMilliseconds = gpu
        }
    }

    /// Zeroes the frame rate once frames stop. Returns whether they have.
    func settle(at now: Double, into counters: PerformanceCounters) -> Bool {
        let idle = state.withLock { state -> Bool in
            guard now - (state.times.last ?? 0) > FrameMeter.window else { return false }
            state.times.removeAll()
            return true
        }
        if idle { counters.update { $0.framesPerSecond = 0 } }
        return idle
    }
}
