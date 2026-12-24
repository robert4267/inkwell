@testable import UI
import XCTest

final class TimerClockTests: XCTestCase {
    private let start = ContinuousClock.now

    private func at(_ seconds: Double) -> ContinuousClock.Instant { start.advanced(by: .seconds(seconds)) }

    func testCountdownRunsPausesAndGoesOn() {
        var clock = TimerClock()
        clock.setDuration(.seconds(60))
        XCTAssertEqual(clock.text(at: start), "01:00")
        XCTAssertNil(clock.end)
        clock.start(at: start)
        XCTAssertEqual(clock.end, at(60))
        XCTAssertEqual(clock.text(at: at(0.5)), "01:00")
        XCTAssertEqual(clock.text(at: at(15)), "00:45")
        clock.pause(at: at(20))
        XCTAssertFalse(clock.isRunning)
        XCTAssertNil(clock.end)
        XCTAssertEqual(clock.remaining(at: at(500)), .seconds(40))
        clock.start(at: at(500))
        XCTAssertEqual(clock.end, at(540))
    }

    func testCountdownEndsWhileInTheBackground() {
        var clock = TimerClock()
        clock.setDuration(.seconds(60))
        clock.start(at: start)
        XCTAssertFalse(clock.isOver(at: at(59)))
        // Nothing ran in between.
        XCTAssertTrue(clock.isOver(at: at(4000)))
        XCTAssertEqual(clock.text(at: at(4000)), "00:00")
        clock.pause(at: at(4000))
        XCTAssertEqual(clock.elapsed(at: at(5000)), .seconds(60))
        clock.start(at: at(5000))
        XCTAssertEqual(clock.end, at(5060))
    }

    func testStopwatchCountsBackgroundTime() {
        var clock = TimerClock()
        clock.setMode(.stopwatch)
        clock.start(at: start)
        XCTAssertNil(clock.end)
        XCTAssertEqual(clock.text(at: at(3725.25)), "1:02:05.2")
        XCTAssertFalse(clock.isOver(at: at(1_000_000)))
        clock.pause(at: at(10))
        XCTAssertEqual(clock.text(at: at(99)), "00:10.0")
    }

    func testResetAndModeChangeStopTheTime() {
        var clock = TimerClock()
        clock.start(at: start)
        clock.reset()
        XCTAssertTrue(clock.isAtStart)
        clock.start(at: start)
        clock.setMode(.stopwatch)
        XCTAssertTrue(clock.isAtStart)
        clock.start(at: start)
        clock.start(at: at(5))
        XCTAssertEqual(clock.elapsed(at: at(6)), .seconds(6))
    }
}
