import CoreContracts
import CoreGraphics
import XCTest
@testable import InkEngine

final class ShapeRecognizerTests: XCTestCase {
    private typealias Vector = SIMD2<Double>
    private typealias Random = RichInk.Random

    private let recognizer = ShapeRecognizer()

    private struct Sample {
        let name: String
        let kind: RecognizedShape.Kind
        var corners = 0
        var needsRoom = false
        let path: (inout Random) -> [Vector]
    }

    // MARK: Drawing

    private static func regular(_ count: Int) -> [Vector] {
        (0..<count).map { PlaneMath.direction(2 * Double.pi * Double($0) / Double(count)) }
    }

    /// Starts at a corner and stops a little early or runs a little over.
    private static func closed(_ corners: [Vector], _ random: inout Random) -> [Vector] {
        let path = PlaneMath.resample(corners + [corners[0]], count: 400)
        let extra = Int((random.signed() * 0.03 * 400).rounded())
        return extra < 0 ? Array(path.prefix(400 + extra)) : path + path[1..<(1 + extra)]
    }

    private static func ellipse(_ a: Double, _ b: Double, _ random: inout Random) -> [Vector] {
        let start = random.unit() * 6.28
        let direction: Double = random.unit() < 0.5 ? 1 : -1
        let sweep = 2 * Double.pi * (1 + random.signed() * 0.05)
        return (0..<200).map { i in
            let t = start + direction * sweep * Double(i) / 199
            return Vector(a * cos(t), b * sin(t))
        }
    }

    private static func arc(_ degrees: Double) -> [Vector] {
        (0..<100).map { PlaneMath.direction(Double($0) / 99 * degrees * Double.pi / 180) }
    }

    private static var samples: [Sample] {
        let tip = Vector(1, 0), left = Vector(0.65, -0.22), right = Vector(0.65, 0.22), tail = Vector(-1, 0)
        let square = [Vector(-0.7, -0.7), Vector(0.7, -0.7), Vector(0.7, 0.7), Vector(-0.7, 0.7)]
        let oblong = [Vector(-1, -0.5), Vector(1, -0.5), Vector(1, 0.5), Vector(-1, 0.5)]
        let diamond = [Vector(0, -1), Vector(0.6, 0), Vector(0, 1), Vector(-0.6, 0)]
        let rightAngled = [Vector(-1, -0.7), Vector(1, 0.7), Vector(-1, 0.7)]
        let bracket = [Vector(-1, -1), Vector(0, -1), Vector(0, 0), Vector(1, 0), Vector(1, 1), Vector(-1, 1)]
        return [
            Sample(name: "line", kind: .line) { _ in [tail, tip] },
            Sample(name: "triangle", kind: .polygon, corners: 3) { closed(regular(3), &$0) },
            Sample(name: "right triangle", kind: .polygon, corners: 3) { closed(rightAngled, &$0) },
            Sample(name: "square", kind: .polygon, corners: 4) { closed(square, &$0) },
            Sample(name: "rectangle", kind: .polygon, corners: 4) { closed(oblong, &$0) },
            Sample(name: "diamond", kind: .polygon, corners: 4) { closed(diamond, &$0) },
            Sample(name: "pentagon", kind: .polygon, corners: 5) { closed(regular(5), &$0) },
            Sample(name: "hexagon", kind: .polygon, corners: 6) { closed(regular(6), &$0) },
            Sample(name: "L shape", kind: .polygon, corners: 6) { closed(bracket, &$0) },
            Sample(name: "circle", kind: .ellipse) { ellipse(1, 1, &$0) },
            Sample(name: "ellipse", kind: .ellipse) { ellipse(1, 0.6, &$0) },
            Sample(name: "flat ellipse", kind: .ellipse) { ellipse(1, 0.35, &$0) },
            Sample(name: "heptagon", kind: .polygon, corners: 7, needsRoom: true) { closed(regular(7), &$0) },
            Sample(name: "octagon", kind: .polygon, corners: 8, needsRoom: true) { closed(regular(8), &$0) },
            Sample(name: "arc 60", kind: .arc, needsRoom: true) { _ in arc(60) },
            Sample(name: "arc 120", kind: .arc, needsRoom: true) { _ in arc(120) },
            Sample(name: "arc 180", kind: .arc, needsRoom: true) { _ in arc(180) },
            Sample(name: "arc 270", kind: .arc, needsRoom: true) { _ in arc(270) },
            Sample(name: "arrow", kind: .arrow, corners: 5, needsRoom: true) { _ in [tail, tip, left, tip, right] },
            Sample(name: "arrow with a triangle", kind: .arrow, corners: 5, needsRoom: true) { _ in
                [tail, tip, left, right]
            },
        ]
    }

    private func drawn(_ path: [Vector], size: Double, degrees: Double, _ random: inout Random,
                       wobble: Double = 0.01) -> [StrokePoint] {
        let placed = RichInk.rotated(path, by: degrees * Double.pi / 180, scale: size)
        return RichInk.points(RichInk.handDrawn(placed, &random, wobble: wobble))
    }

    // MARK: Shapes

    func testEveryShapeAtSeveralSizesAndRotations() {
        for (i, sample) in Self.samples.enumerated() {
            for size in [18, 40, 120, 250] where size > 18 || !sample.needsRoom {
                for turn in 0..<8 {
                    var random = Random(1000 * i + 10 * turn + size)
                    let path = sample.path(&random)
                    let points = drawn(path, size: Double(size), degrees: Double(turn) * 20, &random)
                    let name = "\(sample.name), size \(size), turn \(turn)"
                    guard let shape = recognizer.recognize(points) else {
                        XCTFail("not recognised: \(name)")
                        continue
                    }
                    XCTAssertEqual(shape.kind, sample.kind, name)
                    if sample.corners > 0 { XCTAssertEqual(shape.corners.count, sample.corners, name) }
                    XCTAssertEqual(shape.isClosed, sample.kind == .polygon || sample.kind == .ellipse, name)
                    checkOutline(shape, name)
                }
            }
        }
    }

    private func checkOutline(_ shape: RecognizedShape, _ name: String) {
        let outline = shape.outline.map { PlaneMath.vector($0) }
        let gaps = zip(outline, outline.dropFirst()).map { PlaneMath.distance($0, $1) }
        XCTAssertLessThanOrEqual(gaps.max() ?? 0, 4.01, name)
        XCTAssertGreaterThan(gaps.min() ?? 0, 0, name)
        if shape.isClosed { XCTAssertEqual(shape.outline.first, shape.outline.last, name) }
        for corner in shape.corners { XCTAssertTrue(shape.outline.contains(corner), name) }
    }

    func testNearlyLevelSquareBecomesExact() throws {
        let corners = [Vector(-1, -1), Vector(1, -1), Vector(1, 1), Vector(-1, 1)]
        for seed in 0..<5 {
            var random = Random(500 + seed)
            let path = Self.closed(corners, &random)
            let shape = try XCTUnwrap(recognizer.recognize(drawn(path, size: 80, degrees: 3, &random, wobble: 0.008)))
            let sides = self.sides(of: shape)
            XCTAssertEqual(sides.count, 4)
            for side in sides {
                XCTAssertEqual(min(abs(side.x), abs(side.y)), 0, accuracy: 1e-6)
                XCTAssertEqual(PlaneMath.length(side), PlaneMath.length(sides[0]), accuracy: 1e-6)
                XCTAssertEqual(PlaneMath.length(side), 160, accuracy: 6)
            }
        }
    }

    func testRightTriangleGetsAnExactRightAngle() throws {
        let corners = [Vector(-1, -0.6), Vector(1, 0.6), Vector(-1, 0.6)]
        for seed in 0..<5 {
            var random = Random(500 + seed)
            let path = Self.closed(corners, &random)
            let shape = try XCTUnwrap(recognizer.recognize(drawn(path, size: 80, degrees: 3, &random, wobble: 0.008)))
            let level = sides(of: shape).filter { abs($0.y) < 1e-6 }.count
            let upright = sides(of: shape).filter { abs($0.x) < 1e-6 }.count
            XCTAssertEqual(level, 1)
            XCTAssertEqual(upright, 1)
        }
    }

    func testTiltedRectangleKeepsItsAngle() throws {
        var random = Random(9)
        let path = Self.closed([Vector(-1, -0.5), Vector(1, -0.5), Vector(1, 0.5), Vector(-1, 0.5)], &random)
        let shape = try XCTUnwrap(recognizer.recognize(drawn(path, size: 100, degrees: 25, &random)))
        let sides = self.sides(of: shape)
        XCTAssertEqual(PlaneMath.dot(sides[0], sides[1]), 0, accuracy: 1e-6)
        let long = try XCTUnwrap(sides.max { PlaneMath.length($0) < PlaneMath.length($1) })
        let angle = PlaneMath.angle(long).remainder(dividingBy: Double.pi)
        XCTAssertEqual(angle, 25 * Double.pi / 180, accuracy: 0.05)
    }

    func testNearlyRoundEllipseBecomesACircle() throws {
        for seed in 0..<5 {
            var random = Random(600 + seed)
            let path = RichInk.rotated(Self.ellipse(80, 75, &random), by: 0.3)
            let shape = try XCTUnwrap(recognizer.recognize(RichInk.points(RichInk.handDrawn(path, &random))))
            XCTAssertEqual(shape.kind, .ellipse)
            let outline = shape.outline.dropLast().map { PlaneMath.vector($0) }
            let center = PlaneMath.mean(outline)
            for p in outline { XCTAssertEqual(PlaneMath.distance(p, center), 77.5, accuracy: 4) }
            let radii = outline.map { PlaneMath.distance($0, center) }
            XCTAssertEqual(try XCTUnwrap(radii.max()), try XCTUnwrap(radii.min()), accuracy: 1e-6)
        }
    }

    func testTurnedEllipseKeepsItsAxes() throws {
        for seed in 0..<5 {
            var random = Random(700 + seed)
            let path = RichInk.rotated(Self.ellipse(80, 45, &random), by: 0.6)
            let shape = try XCTUnwrap(recognizer.recognize(RichInk.points(RichInk.handDrawn(path, &random))))
            let radii = shape.outline.map { PlaneMath.length(PlaneMath.vector($0)) }
            XCTAssertEqual(try XCTUnwrap(radii.max()), 80, accuracy: 5)
            XCTAssertEqual(try XCTUnwrap(radii.min()), 45, accuracy: 5)
        }
    }

    func testNearlyLevelLineIsLevelled() throws {
        for seed in 0..<5 {
            var random = Random(800 + seed)
            let path = RichInk.rotated([Vector(-60, 0), Vector(60, 0)], by: 3 * Double.pi / 180)
            let points = RichInk.points(RichInk.handDrawn(path, &random, wobble: 0.005))
            let shape = try XCTUnwrap(recognizer.recognize(points))
            XCTAssertEqual(shape.kind, .line)
            XCTAssertEqual(shape.corners[0].y, shape.corners[1].y, accuracy: 1e-9)
            XCTAssertEqual(shape.corners[1].x - shape.corners[0].x, 120, accuracy: 2)
        }
    }

    // MARK: Writing

    /// Letters one unit tall with their baseline at 0. "s" is a smooth curve, "p" a polyline.
    private static let letters: [(name: String, path: String)] = [
        ("a", "s 0.8,-0.8 0.4,-1 0.05,-0.6 0.1,-0.1 0.45,0 0.75,-0.35 0.8,-0.9 0.78,-0.3 0.95,0"),
        ("b", "s 0,-1.8 0,-0.9 0,0 0.05,-0.5 0.4,-0.9 0.75,-0.5 0.4,0 0,-0.1"),
        ("d", "s 0.7,-0.8 0.35,-1 0,-0.5 0.35,0 0.7,-0.4 0.75,-1.8 0.75,-0.9 0.8,0"),
        ("e", "s 0.05,-0.5 0.4,-0.55 0.7,-0.65 0.4,-1 0.05,-0.5 0.35,0 0.75,-0.2"),
        ("g", "s 0.7,-0.8 0.35,-1 0,-0.5 0.35,0 0.7,-0.5 0.7,0.4 0.3,0.8 0,0.5"),
        ("h", "s 0,-1.8 0,-0.9 0,0 0.1,-0.6 0.4,-1 0.65,-0.6 0.65,0"),
        ("k", "p 0,-1.8 0,0 0,-0.6 0.6,-1 0.15,-0.5 0.7,0"),
        ("m", "s 0,-1 0,0 0.1,-0.7 0.3,-1 0.5,-0.6 0.5,0 0.6,-0.7 0.8,-1 1,-0.6 1,0"),
        ("n", "s 0,-1 0,0 0.1,-0.7 0.4,-1 0.65,-0.6 0.65,0"),
        ("r", "s 0,-1 0,0 0.05,-0.6 0.3,-0.95 0.55,-0.9"),
        ("s", "s 0.65,-0.85 0.35,-1 0.1,-0.75 0.4,-0.5 0.6,-0.25 0.3,0 0,-0.15"),
        ("u", "s 0,-1 0.05,-0.3 0.35,0 0.65,-0.4 0.65,-1 0.65,-0.3 0.8,0"),
        ("w", "p 0,-1 0.25,0 0.5,-0.9 0.75,0 1,-1"),
        ("y", "p 0,-1 0.35,-0.2 0.7,-1 0.1,0.8"),
        ("z", "p 0,-1 0.7,-1 0,0 0.7,0"),
        ("A", "p 0,0 0.6,-1.8 1.2,0 0.9,-0.7 0.3,-0.7"),
        ("B", "s 0,0 0,-1.8 0.7,-1.6 0.6,-1 0.1,-0.95 0.8,-0.8 0.7,-0.1 0,0"),
        ("G", "s 1,-1.5 0.5,-1.8 0,-0.9 0.5,0 1.1,-0.4 1.1,-0.8 0.7,-0.8"),
        ("M", "p 0,0 0.1,-1.8 0.6,-0.6 1.1,-1.8 1.2,0"),
        ("N", "p 0,0 0,-1.8 1,0 1,-1.8"),
        ("R", "s 0,0 0,-1.8 0.8,-1.6 0.7,-1 0.1,-0.9 0.5,-0.5 0.9,0"),
        ("S", "s 1,-1.6 0.5,-1.8 0.1,-1.4 0.5,-0.95 0.9,-0.5 0.5,0 0,-0.2"),
        ("W", "p 0,-1.8 0.35,0 0.7,-1.3 1.05,0 1.4,-1.8"),
        ("2", "s 0.1,-1.5 0.5,-1.8 0.8,-1.4 0.4,-0.6 0,0 0.4,-0.02 0.9,0"),
        ("3", "s 0.1,-1.7 0.6,-1.8 0.7,-1.2 0.3,-1 0.8,-0.7 0.6,0 0,-0.1"),
        ("4", "p 0.5,-1.8 0,-0.6 0.9,-0.6"),
        ("5", "s 0.8,-1.8 0.1,-1.8 0.1,-1.1 0.7,-1 0.7,-0.2 0,-0.1"),
        ("8", "s 0.7,-1.5 0.4,-1.8 0.1,-1.4 0.7,-0.6 0.4,0 0.05,-0.5 0.7,-1.4"),
        ("9", "s 0.7,-1.4 0.35,-1.8 0,-1.3 0.4,-0.9 0.7,-1.4 0.65,0"),
    ]

    private static func letter(_ name: String) -> [Vector] {
        guard let entry = letters.first(where: { $0.name == name }) else { return [] }
        let control = entry.path.dropFirst(2).split(separator: " ").map { pair -> Vector in
            let parts = pair.split(separator: ",").map { Double($0) ?? .nan }
            return Vector(parts[0], parts[1])
        }
        return entry.path.hasPrefix("s") ? smooth(control) : control
    }

    private static func word(_ text: String) -> [Vector] {
        var path: [Vector] = [], x = 0.0
        for character in text {
            for p in letter(String(character)) { path.append(Vector(p.x * 0.9 + x - p.y * 0.15, p.y)) }
            x += 1.05
        }
        return smooth(path.enumerated().filter { $0.offset % 3 == 0 }.map(\.element))
    }

    /// Catmull-Rom through the control points.
    private static func smooth(_ control: [Vector]) -> [Vector] {
        func blend(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ t: Double) -> Double {
            let linear = (c - a) * t
            let square = (2 * a - 5 * b + 4 * c - d) * t * t
            let cube = (3 * b - a - 3 * c + d) * t * t * t
            return (2 * b + linear + square + cube) / 2
        }
        var result: [Vector] = []
        for i in control.indices.dropLast() {
            let a = control[max(0, i - 1)], b = control[i], c = control[i + 1]
            let d = control[min(control.count - 1, i + 2)]
            for k in 0..<12 {
                let t = Double(k) / 12
                result.append(Vector(blend(a.x, b.x, c.x, d.x, t), blend(a.y, b.y, c.y, d.y, t)))
            }
        }
        return result + control.suffix(1)
    }

    func testLettersAndWordsAreNotShapes() {
        let words = ["men", "hau", "sum", "nu", "deed", "ran"]
        let writing = Self.letters.map { ($0.name, Self.letter($0.name)) } + words.map { ($0, Self.word($0)) }
        for (i, entry) in writing.enumerated() {
            XCTAssertGreaterThan(entry.1.count, 2, entry.0)
            XCTAssertTrue(entry.1.allSatisfy { $0.x.isFinite && $0.y.isFinite }, entry.0)
            for size in [8, 11, 30] {
                for take in 0..<6 {
                    var random = Random(100 * i + take + size * 7)
                    let slant = random.signed() * 0.1
                    let path = RichInk.rotated(entry.1, by: slant, scale: Double(size))
                    let points = RichInk.points(RichInk.handDrawn(path, &random, step: Double(size) / 8,
                                                                  rests: take % 2 == 0))
                    XCTAssertNil(recognizer.recognize(points), "\(entry.0), size \(size), take \(take)")
                }
            }
        }
    }

    func testRoundLettersAtWritingSizeAreNotShapes() {
        for size in [4.0, 5, 6] {
            XCTAssertNil(recognizer.recognize(RichInk.points(RichInk.ellipse(SIMD2(50, 50), size, size * 1.2))))
        }
    }

    func testScribblesAreNotShapes() {
        for (passes, advance) in [(5, 6.0), (9, 3.0), (14, 8.0)] {
            var random = Random(passes)
            let path = (0...(passes * 20)).map { i in
                Vector(30 * cos(Double(i) / 20 * Double.pi), Double(i) / 20 * advance)
            }
            XCTAssertNil(recognizer.recognize(RichInk.points(RichInk.handDrawn(path, &random))))
        }
    }

    func testDegenerateInput() {
        XCTAssertNil(recognizer.recognize([]))
        XCTAssertNil(recognizer.recognize(RichInk.points([SIMD2(1, 1)])))
        XCTAssertNil(recognizer.recognize(RichInk.points([SIMD2<Double>](repeating: SIMD2(1, 1), count: 200))))
    }

    // MARK: Rebuilt samples

    func testPointsHaveEvenPressureAndIncreasingTimes() throws {
        var random = Random(3)
        let original = drawn(Self.closed(Self.regular(5), &random), size: 80, degrees: 10, &random)
        let shape = try XCTUnwrap(recognizer.recognize(original))
        let points = recognizer.points(for: shape, like: original)
        XCTAssertEqual(points.count, shape.outline.count)
        XCTAssertEqual(Set(points.map(\.force)), [0.3])
        XCTAssertEqual(points[0].azimuth, 0.5, accuracy: 0.001)
        XCTAssertEqual(points[0].timestamp, original[0].timestamp)
        XCTAssertEqual(try XCTUnwrap(points.last).timestamp, try XCTUnwrap(original.last).timestamp, accuracy: 1e-6)
        for (a, b) in zip(points, points.dropFirst()) { XCTAssertLessThan(a.timestamp, b.timestamp) }
        XCTAssertTrue(recognizer.points(for: shape, like: []).isEmpty)
    }

    func testStoredShapeKeepsItsCornersWhenDrawn() throws {
        var random = Random(4)
        let original = drawn(Self.closed(Self.regular(4), &random), size: 80, degrees: 45, &random)
        let shape = try XCTUnwrap(recognizer.recognize(original))
        let pen = InkStyle(tool: .ballPen, color: .black, width: 2, stabilization: 1)
        let nodes = StrokeShaper().nodes(for: recognizer.points(for: shape, like: original),
                                         style: ShapeRecognizer.style(for: pen))
        for corner in shape.corners {
            let nearest = nodes.map { hypot($0.location.x - corner.x, $0.location.y - corner.y) }.min()
            XCTAssertLessThan(try XCTUnwrap(nearest), 0.01)
        }
        for node in nodes {
            let p = PlaneMath.vector(node.location)
            var gap = Double.infinity
            for (i, corner) in shape.corners.enumerated() {
                let next = shape.corners[(i + 1) % shape.corners.count]
                gap = min(gap, PlaneMath.distance(from: p, toSegment: PlaneMath.vector(corner), PlaneMath.vector(next)))
            }
            XCTAssertLessThan(gap, 0.1)
        }
    }

    private func sides(of shape: RecognizedShape) -> [Vector] {
        let corners = shape.corners.map { PlaneMath.vector($0) }
        return corners.indices.map { corners[($0 + 1) % corners.count] - corners[$0] }
    }
}
