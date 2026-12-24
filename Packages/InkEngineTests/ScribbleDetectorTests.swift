import CoreContracts
import CoreGraphics
import XCTest
@testable import InkEngine

final class ScribbleDetectorTests: XCTestCase {
    private typealias Vector = SIMD2<Double>

    private let detector = ScribbleDetector()

    /// Back and forth around `center`, drawn at `rate` passes a second.
    private func scribble(passes: Int, length: Double, advance: Double, rate: Double, degrees: Double = 0,
                          center: Vector = Vector(200, 200), tool: InkTool = .ballPen, seed: Int = 1) -> Stroke {
        var random = RichInk.Random(seed)
        let height = Double(passes) * advance
        let path = (0...(passes * 20)).map { i -> Vector in
            let t = Double(i) / 20
            return Vector(-length / 2 * cos(t * Double.pi), t * advance - height / 2)
        }
        let duration = Double(passes) / rate
        let even = PlaneMath.resample(RichInk.rotated(path, by: degrees * Double.pi / 180),
                                      count: max(Int(duration * 240), 8))
        let shaky = even.map { p -> Vector in
            let x = 0.15 * random.signed(), y = 0.15 * random.signed()
            return p + center + Vector(x, y)
        }
        return RichInk.stroke(shaky, tool: tool, duration: duration)
    }

    /// Five short upright strokes around (200, 200), like small letters.
    private var word: [Stroke] {
        (0..<5).map { RichInk.line(180 + Double($0) * 10, 196, 182 + Double($0) * 10, 205) }
    }

    func testScribbleOverAWordTakesEveryLetter() {
        let word = self.word
        let apart = RichInk.line(300, 196, 302, 205)
        let page = RichInk.page([apart] + word)
        for seed in 1...5 {
            let stroke = scribble(passes: 8, length: 60, advance: 2, rate: 9, seed: seed)
            XCTAssertEqual(detector.targets(of: stroke, in: page), word.map(\.id))
        }
    }

    func testScribblesInEveryDirectionAndSize() {
        let dot = RichInk.stroke([Vector(200, 200), Vector(201, 201)])
        let page = RichInk.page([dot])
        for degrees in stride(from: 0.0, to: 180, by: 30) {
            for (passes, length, advance, rate) in [(7, 60.0, 3.0, 8.0), (8, 20.0, 2.0, 10.0), (12, 120.0, 3.0, 9.0)] {
                let stroke = scribble(passes: passes, length: length, advance: advance, rate: rate, degrees: degrees)
                XCTAssertEqual(detector.targets(of: stroke, in: page), [dot.id], "\(degrees), \(passes)")
            }
        }
    }

    func testStrokeOnlyPartlyCoveredStays() {
        let long = RichInk.line(100, 200, 400, 200)
        let page = RichInk.page([long] + word)
        let hit = detector.targets(of: scribble(passes: 8, length: 60, advance: 2, rate: 9), in: page)
        XCTAssertFalse(hit.contains(long.id))
        XCTAssertEqual(hit.count, 5)
    }

    func testScribbleAlreadyOnThePageIsNotItsOwnTarget() {
        let stroke = scribble(passes: 8, length: 60, advance: 2, rate: 9)
        XCTAssertEqual(detector.targets(of: stroke, in: RichInk.page(word + [stroke])).count, 5)
    }

    func testScribbleOverEmptyPaperDoesNothing() {
        let page = RichInk.page([RichInk.line(400, 400, 420, 420)])
        XCTAssertEqual(detector.targets(of: scribble(passes: 8, length: 60, advance: 2, rate: 9), in: page), [])
    }

    func testHatchingAtNormalSpeedIsKept() {
        let page = RichInk.page(word)
        XCTAssertEqual(detector.targets(of: scribble(passes: 10, length: 60, advance: 2, rate: 4), in: page), [])
    }

    func testHighlighterAndTapeNeverErase() {
        let page = RichInk.page(word)
        for tool in [InkTool.highlighter, .tape] {
            let stroke = scribble(passes: 8, length: 60, advance: 2, rate: 9, tool: tool)
            XCTAssertEqual(detector.targets(of: stroke, in: page), [])
        }
    }

    func testTapeIsNeverATarget() {
        let tape = RichInk.line(180, 200, 220, 200, tool: .tape, width: 10)
        let page = RichInk.page([tape])
        XCTAssertEqual(detector.targets(of: scribble(passes: 8, length: 60, advance: 2, rate: 9), in: page), [])
    }

    func testUnderliningAndCrossingOutOnceOrTwiceIsKept() {
        let page = RichInk.page(word)
        for passes in 1...5 {
            let stroke = scribble(passes: passes, length: 60, advance: 1, rate: 9)
            XCTAssertEqual(detector.targets(of: stroke, in: page), [], "\(passes) passes")
        }
    }

    /// Writing quickly over ink that is already there, the hardest case.
    func testLettersWrittenOverOtherInkAreKept() {
        let m = [Vector(0, -1), Vector(0, 0), Vector(0.1, -0.7), Vector(0.3, -1), Vector(0.5, -0.6), Vector(0.5, 0),
                 Vector(0.6, -0.7), Vector(0.8, -1), Vector(1, -0.6), Vector(1, 0)]
        let w = [Vector(0, -1), Vector(0.25, 0), Vector(0.5, -0.9), Vector(0.75, 0), Vector(1, -1)]
        let z = [Vector(0, -1), Vector(0.7, -1), Vector(0, 0), Vector(0.7, 0)]
        for letter in [m, w, z] {
            for repeats in 1...4 {
                for size in [8.0, 14, 30] {
                    var path: [Vector] = []
                    for i in 0..<repeats {
                        path += letter.map { Vector(($0.x + Double(i) * 1.15) * size, $0.y * size) + Vector(180, 200) }
                    }
                    let duration = 0.2 * Double(repeats)
                    let even = PlaneMath.resample(path, count: Int(duration * 240))
                    let stroke = RichInk.stroke(even, duration: duration)
                    let page = RichInk.page([RichInk.stroke(even)] + word)
                    XCTAssertEqual(detector.targets(of: stroke, in: page), [], "\(repeats) at size \(size)")
                }
            }
        }
    }

    func testStrokeWithoutTimingIsIgnored() {
        let page = RichInk.page(word)
        let stroke = RichInk.stroke(scribble(passes: 8, length: 60, advance: 2, rate: 9).points.map {
            Vector(Double($0.x), Double($0.y))
        }, duration: 0)
        XCTAssertEqual(detector.targets(of: stroke, in: page), [])
        XCTAssertEqual(detector.targets(of: RichInk.stroke([]), in: page), [])
    }
}
