import CoreContracts
@testable import InkEngine
import UIKit
import XCTest

final class InputTests: XCTestCase {
    private let style = InkStyle(tool: .fountainPen, color: .black, width: 2)

    private func point(_ i: Int, force: Float = 0.33, x: Float? = nil) -> StrokePoint {
        StrokePoint(x: x ?? Float(i), y: 0, force: force, altitude: 1, azimuth: 0,
                    rollAngle: 0, timestamp: Double(i) / 240)
    }

    private func estimates(_ range: Range<Int>) -> [StrokeAccumulator.Sample] {
        range.map { StrokeAccumulator.Sample(point: point($0), estimationIndex: $0) }
    }

    func testReplayKeepsExactlyTheFinalSamples() {
        let replay = PencilReplay.wave()
        let samples = replay.frames.flatMap(\.coalesced)
        var ink = StrokeAccumulator(style: style)
        var lastGeneration = ink.generation

        for frame in replay.frames {
            for index in frame.resolved {
                XCTAssertTrue(ink.resolve(index, with: samples[index].final))
            }
            ink.append(frame.coalesced.map {
                StrokeAccumulator.Sample(point: $0.estimated, estimationIndex: $0.estimationIndex)
            })
            ink.replacePredictions(frame.predicted)

            let live = ink.live
            XCTAssertGreaterThan(live.generation, lastGeneration)
            lastGeneration = live.generation
            XCTAssertEqual(live.predicted, frame.predicted)
            XCTAssertEqual(live.pendingEstimates, frame.coalesced.map(\.estimated))
            XCTAssertEqual(live.committed, samples.prefix(live.committed.count).map(\.final))
        }

        let delivered = ink.finish()
        XCTAssertTrue(ink.live.predicted.isEmpty)
        XCTAssertEqual(delivered.points.count, samples.count)
        XCTAssertFalse(ink.isSettled)

        for sample in samples.suffix(PencilReplay.samplesPerFrame) {
            XCTAssertTrue(ink.resolve(sample.estimationIndex, with: sample.final))
        }
        XCTAssertTrue(ink.isSettled)
        XCTAssertEqual(ink.stroke.id, delivered.id)
        XCTAssertEqual(ink.stroke.points, samples.map(\.final))
    }

    func testSampleWaitsForEverythingBeforeIt() {
        var ink = StrokeAccumulator(style: style)
        ink.append(estimates(0..<4))
        XCTAssertTrue(ink.resolve(2, with: point(2, force: 0.8)))
        XCTAssertTrue(ink.resolve(1, with: point(1, force: 0.7)))
        XCTAssertTrue(ink.committed.isEmpty)
        XCTAssertTrue(ink.resolve(0, with: point(0, force: 0.6)))
        XCTAssertEqual(ink.committed.map(\.force), [0.6, 0.7, 0.8])
        XCTAssertEqual(ink.pending.map(\.estimationIndex), [3])
        XCTAssertFalse(ink.resolve(1, with: point(1)), "already final")
        XCTAssertFalse(ink.resolve(99, with: point(99)), "unknown")
    }

    func testPartialCorrectionStaysPending() {
        var ink = StrokeAccumulator(style: style)
        ink.append(estimates(0..<1))
        XCTAssertTrue(ink.resolve(0, with: point(0, force: 0.5), isFinal: false))
        XCTAssertFalse(ink.isSettled)
        XCTAssertEqual(ink.stroke.points.map(\.force), [0.5])
        XCTAssertTrue(ink.resolve(0, with: point(0, force: 0.6)))
        XCTAssertEqual(ink.committed.map(\.force), [0.6])
    }

    func testCorrectionMovesOnlyPointsWithEstimatedLocation() {
        var ink = StrokeAccumulator(style: style)
        ink.append([
            StrokeAccumulator.Sample(point: point(0), estimationIndex: 0),
            StrokeAccumulator.Sample(point: point(1), estimationIndex: 1, awaitsLocation: true),
        ])
        XCTAssertTrue(ink.resolve(0, with: point(0, x: 50)))
        XCTAssertTrue(ink.resolve(1, with: point(1, x: 60)))
        XCTAssertEqual(ink.stroke.points.map(\.x), [0, 60])
    }

    func testNewSamplesDropOldPredictions() {
        var ink = StrokeAccumulator(style: style)
        ink.append([StrokeAccumulator.Sample(point: point(0))])
        ink.replacePredictions([point(1), point(2)])
        ink.append([StrokeAccumulator.Sample(point: point(1, x: 7))])
        XCTAssertTrue(ink.live.predicted.isEmpty)
        XCTAssertEqual(ink.live.committed.map(\.x), [0, 7])
    }

    func testSampleRate() throws {
        var meter = SampleRateMeter()
        var measured: Double?
        for frame in 0..<12 {
            let stamps = (0..<4).map { Double(frame * 4 + $0) / 240 }
            measured = meter.record(stamps) ?? measured
        }
        XCTAssertEqual(try XCTUnwrap(measured), 240, accuracy: 0.5)
    }

    @MainActor
    func testAttachingAgainReplacesTheCaptureView() {
        let input = InputCoordinator(mailbox: LiveInkMailbox(), counters: PerformanceCounters())
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        input.attach(to: view)
        input.attach(to: view)
        XCTAssertEqual(view.subviews.count, 1)
        XCTAssertEqual(view.subviews.first?.frame, view.bounds)
        XCTAssertEqual(view.subviews.first?.isMultipleTouchEnabled, true)
    }
}
