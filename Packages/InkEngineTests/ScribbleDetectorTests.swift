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

    /// Writing quickly over ink that is already there, the hardest case. "mm" and "ww" on top of ink look
    /// just like a zigzag that crosses it out, so they erase. On blank paper they stay.
    func testLettersWrittenOverOtherInk() {
        let m = [Vector(0, -1), Vector(0, 0), Vector(0.1, -0.7), Vector(0.3, -1), Vector(0.5, -0.6), Vector(0.5, 0),
                 Vector(0.6, -0.7), Vector(0.8, -1), Vector(1, -0.6), Vector(1, 0)]
        let w = [Vector(0, -1), Vector(0.25, 0), Vector(0.5, -0.9), Vector(0.75, 0), Vector(1, -1)]
        let z = [Vector(0, -1), Vector(0.7, -1), Vector(0, 0), Vector(0.7, 0)]
        for (name, letter) in [("m", m), ("w", w), ("z", z)] {
            for repeats in 1...4 {
                for size in [8.0, 14, 30] {
                    var path: [Vector] = []
                    for i in 0..<repeats {
                        path += letter.map { Vector(($0.x + Double(i) * 1.15) * size, $0.y * size) + Vector(180, 200) }
                    }
                    let duration = 0.2 * Double(repeats)
                    let even = PlaneMath.resample(path, count: Int(duration * 240))
                    let stroke = RichInk.stroke(even, duration: duration)
                    XCTAssertEqual(detector.targets(of: stroke, in: RichInk.page([stroke])), [], "blank paper")
                    let before = RichInk.stroke(even)
                    let hit = detector.targets(of: stroke, in: RichInk.page([before]))
                    let erases = name != "z" && repeats > 1
                    XCTAssertEqual(hit, erases ? [before.id] : [], "\(name) \(repeats) times at size \(size)")
                }
            }
        }
    }

    /// A wavy line to the right, like joined writing.
    private func wave(x: Double, step: Double, y: Double, height: Double, turn: Double, count: Int) -> [Vector] {
        (0...count).map { i -> Vector in
            let t = Double(i)
            let px = x + t * step, py = y + height * sin(t * turn)
            return Vector(px, py)
        }
    }

    /// The ways people cross out a word: flat or upright, large or small, not very fast.
    func testOrdinaryScribblesErase() {
        // Passes, length of a pass, advance, passes a second, degrees, and whether the word is a large one.
        let scribbles: [(Int, Double, Double, Double, Double, Bool)] = [
            (8, 66, 2, 5, 0, true), (10, 22, 6.6, 6, 90, true), (14, 22, 4.7, 6, 90, true),
            (8, 14, 3.5, 6, 90, false), (8, 28, 1.4, 5, 0, false)
        ]
        for (passes, length, advance, rate, degrees, isLarge) in scribbles {
            let joined = RichInk.stroke(isLarge ? wave(x: 172, step: 0.7, y: 200, height: 5, turn: 0.45, count: 80)
                : wave(x: 188, step: 0.3, y: 200, height: 4, turn: 0.35, count: 80))
            let left: Double = isLarge ? 174 : 189, gap: Double = isLarge ? 10 : 7
            let letters = (0..<(isLarge ? 6 : 4)).map { i -> Stroke in
                let x = left + Double(i) * gap
                return RichInk.line(x, 196, x + 1, 204)
            }
            for seed in 1...5 {
                let stroke = scribble(passes: passes, length: length, advance: advance, rate: rate, degrees: degrees, seed: seed)
                let name = "\(passes) passes of \(length) at \(degrees)"
                XCTAssertEqual(detector.targets(of: stroke, in: RichInk.page([joined])), [joined.id], name)
                XCTAssertEqual(detector.targets(of: stroke, in: RichInk.page(letters)), letters.map(\.id), name)
            }
        }
    }

    func testWavyUnderlineAndJoinedWritingStay() {
        let underline = wave(x: 150, step: 0.5, y: 202, height: 2, turn: 0.25, count: 200)
        let joined = wave(x: 172, step: 0.7, y: 200, height: 5, turn: 0.45, count: 80)
        for (path, duration) in [(underline, 0.8), (joined, 1.0)] {
            let stroke = RichInk.stroke(path, duration: duration)
            XCTAssertEqual(detector.targets(of: stroke, in: RichInk.page([RichInk.stroke(path)] + word)), [])
        }
    }

    func testShadingInsideADrawnFrameKeepsTheFrame() {
        let corners = [Vector(160, 184), Vector(240, 184), Vector(240, 216), Vector(160, 216), Vector(160, 184)]
        let frame = RichInk.stroke(PlaneMath.resample(corners, count: 120))
        let stroke = scribble(passes: 14, length: 74, advance: 2, rate: 6), word = self.word
        XCTAssertEqual(detector.targets(of: stroke, in: RichInk.page([frame] + word)), word.map(\.id))
    }

    // MARK: Items

    func testTypedTextIsErasedWhenItsLettersAreCovered() {
        // "Hello" is far shorter than its box.
        let box = RichInk.text(CGRect(x: 175, y: 188, width: 300, height: 40))
        let stroke = scribble(passes: 14, length: 90, advance: 2, rate: 6, center: Vector(200, 203))
        XCTAssertEqual(detector.itemTargets(of: stroke, in: RichInk.page(items: [box])), [box.id])
        let beside = scribble(passes: 14, length: 90, advance: 2, rate: 6, center: Vector(380, 203))
        XCTAssertEqual(detector.itemTargets(of: beside, in: RichInk.page(items: [box])), [])
        XCTAssertEqual(detector.targets(of: stroke, in: RichInk.page(items: [box])), [])
    }

    func testShapesAreErasedButNotByShadingThem() {
        let small = RichInk.shape(.ellipse, CGRect(x: 180, y: 190, width: 40, height: 20))
        let large = RichInk.shape(.rectangle, CGRect(x: 150, y: 170, width: 100, height: 60))
        let arrow = RichInk.arrow(from: CGPoint(x: 175, y: 200), to: CGPoint(x: 225, y: 202))
        let stroke = scribble(passes: 14, length: 66, advance: 2, rate: 6)
        XCTAssertEqual(detector.itemTargets(of: stroke, in: RichInk.page(items: [large, small, arrow])), [small.id, arrow.id])
    }

    func testPicturesAndNotesAreNeverErased() {
        let place = CGRect(x: 185, y: 195, width: 30, height: 10)
        let page = RichInk.page(items: [RichInk.image(place), RichInk.note(place)])
        XCTAssertEqual(detector.itemTargets(of: scribble(passes: 14, length: 66, advance: 2, rate: 6), in: page), [])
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
