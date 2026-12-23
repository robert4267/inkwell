import CoreContracts
import Foundation
import XCTest

/// Deterministic stand-in for Apple Pencil events: 240 Hz samples delivered in
/// 60 Hz batches, with force estimates that are corrected one frame later.
struct PencilReplay {
    struct Sample {
        let estimationIndex: Int
        let estimated: StrokePoint
        let final: StrokePoint
    }

    struct Frame {
        let coalesced: [Sample]
        let predicted: [StrokePoint]
        /// Indices from the previous frame whose final values arrive now.
        let resolved: [Int]
    }

    static let sampleRate = 240.0
    static let samplesPerFrame = 4

    let frames: [Frame]

    /// A sine wave drawn left to right with rising and falling pressure.
    static func wave(frameCount: Int = 30) -> PencilReplay {
        func point(_ i: Int, force: Float?) -> StrokePoint {
            let progress = Float(i) / Float(frameCount * samplesPerFrame - 1)
            return StrokePoint(x: 50 + 400 * progress, y: 200 + 60 * sin(progress * 4 * .pi),
                               force: force ?? max(0, sin(progress * .pi)),
                               altitude: 1, azimuth: 0.5, rollAngle: progress,
                               timestamp: Double(i) / sampleRate)
        }
        let frames = (0..<frameCount).map { f -> Frame in
            let start = f * samplesPerFrame
            let samples = (start..<start + samplesPerFrame).map {
                Sample(estimationIndex: $0, estimated: point($0, force: 0.33),
                       final: point($0, force: nil))
            }
            let next = start + samplesPerFrame
            return Frame(coalesced: samples,
                         predicted: (next..<next + 2).map { point($0, force: 0.33) },
                         resolved: f == 0 ? [] : Array(start - samplesPerFrame..<start))
        }
        return PencilReplay(frames: frames)
    }
}

final class PencilReplayTests: XCTestCase {
    func testDeliversEverySampleOnceAt240Hz() {
        let samples = PencilReplay.wave().frames.flatMap(\.coalesced)
        XCTAssertEqual(samples.map(\.estimationIndex), Array(0..<120))
        for (a, b) in zip(samples, samples.dropFirst()) {
            XCTAssertEqual(b.final.timestamp - a.final.timestamp, 1 / 240, accuracy: 1e-9)
        }
    }

    func testCorrectionsArriveOneFrameLate() {
        let frames = PencilReplay.wave().frames
        XCTAssertTrue(frames[0].resolved.isEmpty)
        for (previous, current) in zip(frames, frames.dropFirst()) {
            XCTAssertEqual(current.resolved, previous.coalesced.map(\.estimationIndex))
        }
    }
}
