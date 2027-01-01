import Compression
import CoreContracts
@testable import DocumentStore
import ImageIO
import UniformTypeIdentifiers
import XCTest

/// The archives are built here from what is publicly known about the format. No real file was at hand.
final class GoodNotesImporterTests: XCTestCase {
    // MARK: Building

    private struct Proto {
        var data = Data()

        private mutating func varint(_ value: UInt64) {
            var rest = value
            while rest > 0x7F {
                data.append(UInt8(rest & 0x7F) | 0x80)
                rest >>= 7
            }
            data.append(UInt8(rest))
        }

        func number(_ field: Int, _ value: UInt64) -> Proto {
            var copy = self
            copy.varint(UInt64(field) << 3)
            copy.varint(value)
            return copy
        }

        func float(_ field: Int, _ value: Float) -> Proto {
            var copy = self
            copy.varint(UInt64(field) << 3 | 5)
            withUnsafeBytes(of: value.bitPattern.littleEndian) { copy.data.append(contentsOf: $0) }
            return copy
        }

        func bytes(_ field: Int, _ value: Data) -> Proto {
            var copy = self
            copy.varint(UInt64(field) << 3 | 2)
            copy.varint(UInt64(value.count))
            copy.data.append(value)
            return copy
        }

        func string(_ field: Int, _ value: String) -> Proto { bytes(field, Data(value.utf8)) }
        func message(_ field: Int, _ value: Proto) -> Proto { bytes(field, value.data) }
        func pair(_ field: Int, _ a: Float, _ b: Float) -> Proto { message(field, Proto().float(1, a).float(2, b)) }

        static func stream(_ messages: [Proto]) -> Data {
            messages.reduce(into: Data()) { result, message in
                var length = Proto()
                length.varint(UInt64(message.data.count))
                result += length.data + message.data
            }
        }
    }

    private static func pack(_ data: Data) throws -> Data {
        var packed = Data()
        try StreamCodec(.pack, COMPRESSION_LZ4).process(data, isLast: true) { packed.append($0) }
        return packed
    }

    private enum Part {
        case numbers([UInt16])
        case value(UInt16)
        case float(Float)
        case floats([Float], each: Int)
    }

    private static func table(_ layout: String, _ parts: [Part]) throws -> Data {
        var body = ZipRecord()
        for part in parts {
            switch part {
            case .value(let value): body.add(value)
            case .float(let value): body.add(value.bitPattern)
            case .numbers(let values):
                body.add(UInt32(values.count))
                values.forEach { body.add($0) }
            case .floats(let values, let each):
                body.add(UInt32(values.count / each))
                values.forEach { body.add($0.bitPattern) }
            }
        }
        var table = ZipRecord()
        table.add(Data("tpl\0".utf8))
        table.add(UInt32(8 + layout.utf8.count + 1 + body.data.count))
        table.add(Data((layout + "\0").utf8))
        table.add(body.data)
        return try pack(table.data)
    }

    /// A ball pen line from (110, 220) to (330, 220) by way of one curve.
    private static func ballLine() throws -> Proto {
        Proto().string(1, UUID().uuidString)
            .bytes(2, try table("vuA(v)A(S(uu))A(S(uuuu))vA(f)", [
                .value(2), .float(11), .numbers([0, 1]), .floats([110, 220], each: 2),
                .floats([220, 440, 330, 220], each: 4), .value(1), .numbers([]),
            ]))
            .message(4, Proto().float(1, 1).float(4, 1))
    }

    private static func about(_ id: String = UUID().uuidString, isDeleted: Bool = false) -> Proto {
        let about = Proto().string(1, id)
        return (isDeleted ? about.number(3, 1) : about).number(9, 5).number(16, 24)
    }

    private struct PageSpec {
        var id = UUID().uuidString
        var key: String?
        var background: (id: String, page: UInt64)?
        var elements: [Proto] = []
    }

    private func save(_ pages: [PageSpec], attachments: [String: Data] = [:], events more: [Proto] = [], title: String? = nil,
                      root: String = "", name: String = "My notes") throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "\(name).goodnotes", directoryHint: .notDirectory)
        let writer = try ZipWriter(url: url)

        var events: [Proto] = [], notes: [Proto] = []
        if let title {
            events.append(Proto().string(1, UUID().uuidString).message(30, Proto().message(2, Proto().string(1, title))))
        }
        for page in pages {
            let layer = UUID().uuidString
            var paper = Proto().string(1, UUID().uuidString).string(2, layer).pair(8, 1100, 2200)
            if let background = page.background { paper = paper.string(4, background.id).number(5, background.page) }
            events.append(Proto().string(1, layer).message(2, paper))
            var body = Proto().string(2, page.id).message(3, Proto().string(1, layer))
            if let key = page.key { body = body.message(4, Proto().string(1, key)) }
            events.append(Proto().string(1, page.id).message(54, body))

            let ink = try XCTUnwrap(GoodNotesIndex.next(after: page.id))
            notes.append(Proto().string(1, ink).string(2, "notes/\(ink)"))
            try writer.add("\(root)notes/\(ink)", data: Proto.stream(page.elements))
        }
        var index: [Proto] = []
        for (id, data) in attachments {
            let file = UUID().uuidString
            index.append(Proto().string(1, id).string(2, "attachments/\(file)"))
            try writer.add("\(root)attachments/\(file)", data: data)
        }
        try writer.add("\(root)index.events.pb", data: Proto.stream(events + more))
        try writer.add("\(root)index.notes.pb", data: Proto.stream(notes))
        try writer.add("\(root)index.attachments.pb", data: Proto.stream(index))
        try writer.add("\(root)schema.pb", data: Proto().number(1, 24).data)
        try writer.finish()
        return url
    }

    /// One page per size, each filled with its grey.
    private func pdf(_ pages: [(size: CGSize, gray: CGFloat)]) throws -> Data {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: nil, nil))
        for page in pages {
            var box = CGRect(origin: .zero, size: page.size)
            context.beginPage(mediaBox: &box)
            context.setFillColor(gray: page.gray, alpha: 1)
            context.fill(box)
            context.endPage()
        }
        context.closePDF()
        return data as Data
    }

    private func image(width: Int, height: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let data = NSMutableData()
        let file = try XCTUnwrap(CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(file))
        return data as Data
    }

    // MARK: Pages

    func testPagesComeInTheirOrderWithTheirPaper() async throws {
        let sizes = [CGSize(width: 600, height: 1200), CGSize(width: 300, height: 600), CGSize(width: 200, height: 400)]
        let paper = UUID().uuidString
        let document = try pdf([(sizes[0], 1), (sizes[1], 1), (sizes[2], 0.05)])
        // Created in another order than shown. Capitals sort before small letters.
        let url = try save([
            PageSpec(key: "a", background: (paper, 3)), PageSpec(key: "Z", background: (paper, 2)),
            PageSpec(key: "B", background: (paper, 2)),
        ], attachments: [paper: document], title: "Biology")

        let notebook = try await GoodNotesImporter.read(url)
        XCTAssertEqual(notebook.title, "Biology")
        XCTAssertEqual(notebook.notes, [])
        XCTAssertEqual(notebook.pages.count, 3)
        let assets = notebook.pages.compactMap(\.paper.template.asset)
        XCTAssertEqual(Set(assets.map(\.id)).count, 1, "the PDF is kept once")
        XCTAssertEqual(notebook.pages.map(\.paper.template.assetPage), [2, 2, 3])
        XCTAssertEqual(notebook.pages.map(\.paper.isDark), [false, false, true])
        for page in notebook.pages {
            XCTAssertEqual(page.size.width, 600, accuracy: 0.01)
            XCTAssertEqual(page.size.height, 1200, accuracy: 0.01)
        }
        XCTAssertEqual(try XCTUnwrap(assets.first).data, document)
    }

    func testLaterEventsCount() async throws {
        let first = PageSpec(key: "a"), second = PageSpec(key: "b"), gone = PageSpec(key: "c")
        let url = try save([first, second, gone], events: [
            Proto().message(55, Proto().string(2, first.id).message(3, Proto().string(1, "x"))),
            Proto().message(56, Proto().string(2, gone.id)),
            Proto().string(1, second.id).message(63, Proto().message(3, Proto().number(1, 1))),
            Proto().message(65, Proto().string(5, "Chapter")),
        ])
        let index = try self.index(of: url)
        XCTAssertEqual(index.pages.map(\.notes), [second, first].map { "notes/\(GoodNotesIndex.next(after: $0.id) ?? "")" })
        XCTAssertEqual(index.pages.map(\.isTurned), [true, false])

        let notebook = try await GoodNotesImporter.read(url)
        XCTAssertEqual(notebook.title, "My notes")
        XCTAssertEqual(notebook.pages.count, 2)
        XCTAssertEqual(notebook.notes, [
            "2 pages came over without their background.", "1 page was turned in GoodNotes and is shown unturned.",
            "Bookmarks and the outline were left out.",
        ])
    }

    private func index(of url: URL) throws -> GoodNotesIndex {
        let reader = try ZipReader(url: url)
        func data(_ name: String) throws -> Data { try reader.data(try XCTUnwrap(reader.entry(name)), limit: 1 << 20) }
        return GoodNotesIndex(notes: try data("index.notes.pb"), attachments: try data("index.attachments.pb"),
                              events: try data("index.events.pb"))
    }

    func testTheNextIDCarriesOver() {
        XCTAssertEqual(GoodNotesIndex.next(after: "00000000-0000-0000-0000-0000000000FF"), "00000000-0000-0000-0000-000000000100")
        XCTAssertEqual(GoodNotesIndex.next(after: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF"), "00000000-0000-0000-0000-000000000000")
        XCTAssertNil(GoodNotesIndex.next(after: "page"))
    }

    func testAFileThatWasPackedAgain() async throws {
        let url = try save([PageSpec(key: "a", elements: [Self.about(), Proto().message(7, try Self.ballLine())])],
                           root: "My notes/")
        let notebook = try await GoodNotesImporter.read(url)
        XCTAssertEqual(notebook.pages.first?.strokes.count, 1)
    }

    // MARK: Things on a page

    func testBallPen() async throws {
        let deleted = UUID().uuidString
        let url = try save([PageSpec(key: "a", elements: [
            Self.about(), Proto().message(7, try Self.ballLine()),
            Self.about(), Proto().message(7, try Self.ballLine().number(5, 1).pair(6, 11, 22)),
            Self.about(deleted), Proto().message(7, try Self.ballLine()),
            Self.about(deleted, isDeleted: true),
        ])])
        let notebook = try await GoodNotesImporter.read(url)
        let strokes = notebook.pages[0].strokes
        XCTAssertEqual(strokes.map(\.style.tool), [.ballPen, .highlighter])
        let points = strokes[0].points
        XCTAssertEqual(strokes[0].style.width, 6, accuracy: 0.001)
        XCTAssertEqual(strokes[0].style.color, InkColor(red: 1, green: 0, blue: 0))
        XCTAssertGreaterThan(points.count, 5)
        XCTAssertEqual(points[0].x, 60, accuracy: 0.001)
        XCTAssertEqual(points[0].y, 120, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(points.last).x, 180, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(points.map(\.y).max()), 180, accuracy: 1, "half way to the control point")
        XCTAssertEqual(strokes[1].points[0].x, 66, accuracy: 0.001, "moved strokes")
        XCTAssertEqual(strokes[1].points[0].y, 132, accuracy: 0.001)
    }

    func testPensWithTheirOwnWidthsAndPressure() async throws {
        let fountain = Proto().number(3, 1).bytes(2, try Self.table("vA(v)A(u)A(u)A(v)A(v)A(u)A(u)A(u)A(u)A(v)", [
            .value(2), .numbers([0, 1, 0, 1]), .floats([0, 0, 2, 100, 0, 2], each: 1),
            .floats([5, 0, 3, 10, 0, 4, 105, 0, 2, 110, 0, 2], each: 1),
        ]))
        let pencil = Proto().number(3, 5).bytes(2, try Self.table("vuA(v)A(S(uuuuu))A(S(uuuuuuuuuuu))A(S(uu))", [
            .value(1), .float(1.1), .numbers([0, 1]), .floats([11, 22, 0.5, 1, 0.6], each: 5),
            .floats([.nan, 22, 22, 0.5, 1, 0.7, 33, 22, 0.5, 1, 0.8], each: 11),
        ]))
        let url = try save([PageSpec(key: "a", elements: [Self.about(), Proto().message(7, fountain),
                                                          Self.about(), Proto().message(7, pencil)])])
        let notebook = try await GoodNotesImporter.read(url)
        let strokes = notebook.pages[0].strokes
        XCTAssertEqual(strokes.map(\.style.tool), [.fountainPen, .fountainPen, .pencil])
        let forces = strokes[0].points.map(\.force)
        XCTAssertEqual(forces, forces.sorted(), "it gets wider")
        XCTAssertLessThan(try XCTUnwrap(forces.first), try XCTUnwrap(forces.last))
        XCTAssertEqual(strokes[1].style.width, 4 * 72 / 132, accuracy: 0.001)
        XCTAssertEqual(strokes[2].style.width, 1.2, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(strokes[2].points.last).force, 0.8, accuracy: 0.001)
        XCTAssertEqual(strokes[2].points[0].altitude, 1, accuracy: 0.001)
    }

    func testPicturesAndText() async throws {
        let picture = UUID().uuidString
        let place = Proto().pair(1, 220, 440).pair(2, 110, 55).float(3, 0.5)
        let bold = Proto().float(40, 22).number(60, UInt64(bitPattern: -30))
        let text = Proto().message(1, Proto().string(1, "Hello ").message(2, Proto().float(40, 22)))
            .message(1, Proto().string(1, "world").message(2, bold))
        let box = Proto().message(20, Proto().pair(1, 22, 44)).message(21, Proto().pair(2, 220, 110))
            .message(32, Proto().message(1, Proto().bytes(2, try Self.pack(text.data))))
        let url = try save([PageSpec(key: "a", elements: [
            Self.about(), Proto().message(1, Proto().message(3, place).string(4, picture).number(6, 0)),
            Self.about(), Proto().message(21, box),
            Self.about(), Proto().message(21, Proto().message(20, Proto().pair(1, 1, 1))),
            Self.about(), Proto().message(20, Proto().number(2, 35)),
            Self.about(), Proto().message(1, Proto().message(3, place).string(4, UUID().uuidString)),
            Self.about(), Proto().message(7, Proto().bytes(2, Data("nonsense".utf8))),
            Self.about(), Proto().message(99, Proto().number(1, 1)),
        ])], attachments: [picture: try image(width: 20, height: 10)])

        let notebook = try await GoodNotesImporter.read(url)
        let items = notebook.pages[0].items
        XCTAssertEqual(items.count, 2)
        guard case .image(let photo) = items[0].content, case .text(let words) = items[1].content else { return XCTFail("\(items)") }
        XCTAssertEqual(AssetDrawing.naturalSize(of: photo.asset), CGSize(width: 20, height: 10))
        XCTAssertEqual(items[0].frame.midX, 120, accuracy: 0.001)
        XCTAssertEqual(items[0].frame.height, 30, accuracy: 0.001)
        XCTAssertEqual(items[0].rotation, 0.5, accuracy: 0.001)
        XCTAssertEqual(words.text, "Hello world")
        XCTAssertEqual(words.style.size, 12, accuracy: 0.001)
        XCTAssertEqual(words.spans, [TextSpan(start: 6, length: 5, isBold: true, isItalic: false, isUnderlined: false, color: .black)])
        XCTAssertEqual(items[1].frame.minX, 12, accuracy: 0.001)
        XCTAssertEqual(items[1].frame.width, 120, accuracy: 0.001)
        XCTAssertEqual(notebook.notes, [
            "1 pen stroke could not be read.", "1 picture could not be read.", "1 page came over without its background.",
            "1 shape or line was left out.", "1 sticky note was left out.",
            "1 other thing was left out, such as a formula.", "Typed text is shown in the standard font.",
        ])
    }

    /// Two points and a half width each, then the tilt of the pen, as tape has it.
    func testTape() async throws {
        let tape = Proto().message(20, Proto().number(1, 1)).message(4, Proto().float(1, 1).float(4, 1))
            .bytes(2, try Self.table("vA(v)A(u)A(u)A(v)A(v)A(u)A(u)A(u)A(u)A(v)", [
                .value(2), .numbers([4, 5]), .floats([110, 220, 9, 0], each: 1),
                .floats([220, 220, 9, 330, 220, 9, 0, 0, 0.1], each: 1),
            ]))
        let url = try save([PageSpec(key: "a", elements: [Self.about(), Proto().message(7, tape)])])
        let notebook = try await GoodNotesImporter.read(url)
        let stroke = try XCTUnwrap(notebook.pages[0].strokes.first)
        XCTAssertEqual(stroke.style.tool, .tape)
        XCTAssertEqual(stroke.style.width, 18 * 72 / 132, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(stroke.points.last).x, 180, accuracy: 0.01)
    }

    /// The outline is described, and the path is empty.
    private static func shape(_ geometry: Proto, place: UInt64? = nil) throws -> Proto {
        let stroke = Proto().bytes(2, try table("vuA(v)A(S(uu))A(S(uuuu))vA(f)", [
            .value(2), .float(0), .numbers([]), .floats([], each: 2), .floats([], each: 4), .value(1), .numbers([]),
        ])).message(4, Proto().float(3, 1).float(4, 1)).message(9, geometry.float(15, 11))
        return place.map { stroke.message(7, order($0)) } ?? stroke
    }

    private static func order(_ counter: UInt64) -> Proto {
        Proto().message(1, Proto().number(1, counter).number(2, 7))
    }

    func testShapes() async throws {
        let box = Proto().message(3, Proto().pair(1, 220, 220).pair(2, 220, 110))
        let fill = Proto().message(4, box).message(7, Proto().float(1, 1).float(4, 0.1))
        let card = Proto().message(20, Proto().pair(1, 110, 110)).message(21, Proto().pair(2, 220, 110)).bytes(22, Proto().message(2, Proto()).data)
            .message(30, Proto().message(1, Proto().message(1, Proto().float(2, 1).float(4, 1))))
        let ends = Proto().message(1, Proto().pair(1, 110, 110)).message(3, Proto().pair(1, 330, 110))
        let arrow = Proto().message(20, ends).number(31, 2)
            .message(32, Proto().float(1, 11).message(3, Proto().message(1, Proto().float(1, 1).float(4, 1))))
        let url = try save([PageSpec(key: "a", elements: [
            Self.about(), Proto().message(7, try Self.shape(Proto().pair(1, 110, 110).pair(1, 330, 110).pair(1, 330, 220))),
            Self.about(), Proto().message(7, try Self.shape(box)),
            Self.about(), Proto().message(7, try Self.shape(Proto().message(4, Proto().pair(1, 220, 220).pair(2, 110, 55)))),
            Self.about(), Proto().message(9, fill),
            Self.about(), Proto().message(21, card),
            Self.about(), Proto().message(22, arrow),
        ])])
        let notebook = try await GoodNotesImporter.read(url)
        XCTAssertEqual(notebook.notes, ["1 page came over without its background."])
        XCTAssertEqual(notebook.summary, "Brought in: 1 page, 3 pen strokes and 3 shapes.")
        let page = notebook.pages[0]
        func bounds(_ stroke: Stroke) -> CGRect {
            let x = stroke.points.map { CGFloat($0.x) }, y = stroke.points.map { CGFloat($0.y) }
            let left: CGFloat = x.min() ?? 0, right: CGFloat = x.max() ?? 0
            let top: CGFloat = y.min() ?? 0, bottom: CGFloat = y.max() ?? 0
            return CGRect(x: left, y: top, width: right - left, height: bottom - top)
        }
        let expected = [CGRect(x: 60, y: 60, width: 120, height: 60), CGRect(x: 60, y: 90, width: 120, height: 60),
                        CGRect(x: 60, y: 90, width: 120, height: 60)]
        for (stroke, place) in zip(page.strokes, expected) {
            let found = bounds(stroke)
            XCTAssertEqual(found.minX, place.minX, accuracy: 0.1)
            XCTAssertEqual(found.minY, place.minY, accuracy: 0.1)
            XCTAssertEqual(found.width, place.width, accuracy: 0.1)
            XCTAssertEqual(found.height, place.height, accuracy: 0.1)
            XCTAssertEqual(stroke.style.width, 6, accuracy: 0.001)
        }
        let shapes = page.items.compactMap { item -> ShapeItem? in
            guard case .shape(let shape) = item.content else { return nil }
            return shape
        }
        XCTAssertEqual(shapes.map(\.kind), [.rectangle, .ellipse, .arrow])
        XCTAssertEqual(shapes[0].fill?.alpha ?? 0, 0.1, accuracy: 0.001)
        XCTAssertEqual(shapes[1].fill, InkColor(red: 0, green: 1, blue: 0))
        XCTAssertEqual(shapes[2].end, CGPoint(x: 1, y: 0))
        XCTAssertEqual(page.items[2].frame.width, 120, accuracy: 0.001)
    }

    func testStickyNotesCarryWhatLiesOnThem() async throws {
        let words = Proto().message(1, Proto().string(1, "Buy milk").message(2, Proto().float(40, 22)))
        let note = Proto().message(20, Proto().pair(1, 220, 440)).message(21, Proto().pair(2, 220, 220))
            .message(30, Proto().float(1, 1).float(4, 1))
            .message(31, Proto().message(1, Proto().bytes(2, try Self.pack(words.data))))
        let id = UUID().uuidString
        let url = try save([PageSpec(key: "a", elements: [
            Self.about(id), Proto().message(20, note),
            Self.about().string(20, id), Proto().message(7, try Self.ballLine()),
        ])])
        let notebook = try await GoodNotesImporter.read(url)
        let item = try XCTUnwrap(notebook.pages[0].items.first)
        guard case .stickyNote(let read) = item.content else { return XCTFail("\(item)") }
        XCTAssertEqual(read.text.text, "Buy milk")
        XCTAssertEqual(read.color, InkColor(red: 1, green: 0, blue: 0))
        XCTAssertEqual(item.frame.minX, 120, accuracy: 0.001)
        XCTAssertEqual(item.frame.width, 120, accuracy: 0.001)
        let first = try XCTUnwrap(notebook.pages[0].strokes.first?.points.first)
        XCTAssertEqual(first.x, 60 + 120, accuracy: 0.001)
        XCTAssertEqual(first.y, 120 + 240, accuracy: 0.001)
    }

    func testTextOfOlderVersions() async throws {
        let rich = #"{\rtf1\ansi{\fonttbl{\f0 Helvetica;}}{\colortbl;\red255\green0\blue0;}\f0\fs44 Old \b\cf1 words}"#
        let box = Proto().message(2, Proto().pair(1, 110, 110).pair(2, 240, 130)).message(3, Proto().pair(1, 120, 120).pair(2, 220, 110))
            .bytes(6, Data(rich.utf8))
        let url = try save([PageSpec(key: "a", elements: [Self.about(), Proto().message(8, box)])])
        let notebook = try await GoodNotesImporter.read(url)
        let item = try XCTUnwrap(notebook.pages[0].items.first)
        guard case .text(let text) = item.content else { return XCTFail("\(item)") }
        XCTAssertEqual(text.text, "Old words")
        XCTAssertEqual(text.style.size, 12, accuracy: 0.01)
        XCTAssertEqual(text.spans.map(\.isBold), [true])
        XCTAssertEqual(text.spans.first?.start, 4)
        XCTAssertEqual(text.spans.first?.color?.red ?? 0, 1, accuracy: 0.01)
        XCTAssertEqual(item.frame.width, 120, accuracy: 0.001)
    }

    func testThingsLieInTheirOrder() async throws {
        func line(_ x: Float) -> Proto { Proto().pair(1, x, 110).pair(1, 330, 110) }
        let url = try save([PageSpec(key: "a", elements: [
            Self.about(), Proto().message(7, try Self.shape(line(33), place: 9)),
            Self.about(), Proto().message(7, try Self.shape(line(11), place: 2)),
            Self.about(), Proto().message(7, try Self.shape(line(22))),
        ])])
        let notebook = try await GoodNotesImporter.read(url)
        let starts = notebook.pages[0].strokes.compactMap { $0.points.first?.x }
        XCTAssertEqual(starts.map { Int($0.rounded()) }, [6, 12, 18])
    }

    func testAPageThatGotOtherPaper() async throws {
        let paper = UUID().uuidString, layer = UUID().uuidString, page = PageSpec(key: "a")
        let document = try pdf([(CGSize(width: 300, height: 600), 1), (CGSize(width: 200, height: 400), 0.05)])
        let url = try save([page], attachments: [paper: document], events: [
            Proto().string(1, layer).message(2, Proto().string(2, layer).string(4, paper).number(5, 2).pair(8, 1100, 2200)),
            Proto().string(1, page.id).message(3, Proto().message(3, Proto().string(1, layer))),
        ])
        let notebook = try await GoodNotesImporter.read(url)
        XCTAssertEqual(notebook.pages[0].paper.template.assetPage, 2)
        XCTAssertTrue(notebook.pages[0].paper.isDark)
        XCTAssertEqual(notebook.notes, [])
    }

    // MARK: Trouble

    func testOtherFilesAreRefused() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "x.goodnotes", directoryHint: .notDirectory)
        try Data("not an archive".utf8).write(to: url)
        await assertFails(url)
        let writer = try ZipWriter(url: url)
        try writer.add("hello.txt", data: Data([1]))
        try writer.finish()
        await assertFails(url)
    }

    private func assertFails(_ url: URL, line: UInt = #line) async {
        do {
            _ = try await GoodNotesImporter.read(url)
            XCTFail("was read", line: line)
        } catch {}
    }

    func testDamagedContentNeverStopsTheImport() throws {
        let line = Proto.stream([Self.about(), Proto().message(7, try Self.ballLine())])
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "x", directoryHint: .notDirectory)
        try ZipWriter(url: url).finish()
        let assets = GoodNotesAssets(reader: try ZipReader(url: url), root: "", paths: [:], folder: folder)

        var damaged = [Data(repeating: 0xFF, count: 100)]
        damaged += (0..<line.count).map { line.prefix($0) }
        for i in line.indices {
            for change: UInt8 in [0x01, 0x08, 0x80, 0xFF] {
                var copy = line
                copy[i] ^= change
                damaged.append(copy)
            }
        }
        for data in damaged {
            var losses = GoodNotesLosses()
            let page = try GoodNotesPage(data, assets: assets, losses: &losses)
            XCTAssertLessThanOrEqual(page.strokes.count, 1)
            _ = GoodNotesIndex(notes: data, attachments: data, events: data)
        }
    }
}
