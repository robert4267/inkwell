import CoreContracts
import CoreGraphics
import XCTest
@testable import DocumentStore

/// Content for the storage tests. All values are whole storage units, so pages read back are equal to the originals.
enum StorageSamples {
    static func stroke(points: Int = 5, tool: InkTool = .ballPen, x: Float = 10, y: Float = 20) -> Stroke {
        Stroke(style: InkStyle(tool: tool, color: .black, width: 1.5),
               points: (0..<points).map { i in
                   StrokePoint(x: x + Float(i) * 0.25, y: y - Float(i) * 0.5, force: 0.5, altitude: 1, azimuth: -0.5,
                               rollAngle: 0.25, timestamp: Double(i) / 250)
               })
    }

    static func page(strokes: Int = 3, items: [PageItem] = [], paper: Paper = Paper()) -> PageDocument {
        PageDocument(size: CGSize(width: 595.28, height: 841.89), paper: paper, items: items,
                     strokes: (0..<strokes).map { stroke(x: Float($0)) })
    }

    static func asset(_ text: String = "picture") -> PageAsset { PageAsset(kind: .image, data: Data(text.utf8)) }

    static func image(_ asset: PageAsset) -> PageItem {
        PageItem(frame: CGRect(x: 5, y: 6, width: 70, height: 80), content: .image(ImageItem(asset: asset)))
    }

    /// One of every kind, with every setting used.
    static func everyItem(_ asset: PageAsset) -> [PageItem] {
        let frame = CGRect(x: 1.1, y: 2.2, width: 300.3, height: 40.4)
        let style = TextStyle(fontFamily: "Georgia", size: 17.5, isBold: true, isItalic: true, isUnderlined: true,
                              color: InkColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 0.4), alignment: .trailing,
                              background: .white, borderColor: .black, borderWidth: 2, cornerRadius: 3, padding: 4,
                              hasShadow: true, lineHeight: 22.6)
        let text = TextBox(text: "Z\u{FC}rich \u{1F58B} \"a\"\n\u{2022} b", style: style, link: .page(PageID()),
                           spans: [TextSpan(start: 0, length: 3, isBold: false, isItalic: true, isUnderlined: false,
                                            color: .white)])
        let link = TextBox(text: "", link: URL(string: "https://example.com/a?b=c%20d").map { ItemLink.url($0) })
        var items = [
            PageItem(frame: frame, rotation: 0.3, content: .text(text)),
            PageItem(frame: frame, content: .text(link)),
            PageItem(frame: frame, content: .image(ImageItem(asset: asset, crop: [.zero, CGPoint(x: 0.5, y: 1)]))),
            PageItem(frame: frame, content: .stickyNote(StickyNote(color: .white, text: text, isCollapsed: true,
                                                                   ink: [stroke(), stroke(points: 0)]))),
        ]
        items += ShapeItem.Kind.allCases.map { kind in
            PageItem(frame: frame, content: .shape(ShapeItem(
                kind: kind, color: .white, width: 3, pattern: .dotted, fill: .black, text: text,
                start: CGPoint(x: 0.25, y: 0.5), end: CGPoint(x: 1, y: 0), startItem: ItemID(), endItem: ItemID())))
        }
        return items
    }
}

final class PageCodecTests: XCTestCase {
    private func roundTrip(_ page: PageDocument, assets: [PageAsset] = []) throws -> PageDocument {
        let bytes = try PageCodec.encode(page, revision: 7)
        let read = try PageCodec.decode(bytes) { bare in
            XCTAssertTrue(bare.data.isEmpty, "bytes of assets do not belong in a page file")
            return assets.first { $0.id == bare.id } ?? bare
        }
        XCTAssertEqual(read.revision, 7)
        return read.page
    }

    func testEmptyPage() throws {
        let page = StorageSamples.page(strokes: 0)
        XCTAssertEqual(try roundTrip(page), page)
    }

    func testEveryItemAndItsAssetBytes() throws {
        let asset = StorageSamples.asset()
        let page = StorageSamples.page(items: StorageSamples.everyItem(asset))
        let read = try roundTrip(page, assets: [asset])
        XCTAssertEqual(read, page)
        let images = read.items.compactMap { item -> Data? in
            if case .image(let image) = item.content { image.asset.data } else { nil }
        }
        XCTAssertEqual(images, [asset.data])
        XCTAssertEqual(try PageCodec.head(of: Data(PageCodec.encode(page, revision: 1))).assets, [asset.id])
    }

    func testEveryStyle() throws {
        var strokes: [Stroke] = []
        for tool in InkTool.allCases {
            for pattern in StrokePattern.allCases {
                for flag in [false, true] {
                    let style = InkStyle(tool: tool, color: InkColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 0.7),
                                         width: 5.67, pattern: pattern, tipSharpness: 0.11, pressureSensitivity: 0.22,
                                         tipFlatness: 0.33, stabilization: 0.44, reactsToRoll: flag,
                                         adjustsWidthBySpeed: !flag)
                    strokes.append(Stroke(style: style, points: StorageSamples.stroke().points))
                }
            }
        }
        let page = PageDocument(size: CGSize(width: 10, height: 10), strokes: strokes)
        XCTAssertEqual(try roundTrip(page), page)
    }

    func testEveryPaper() throws {
        let asset = PageAsset(kind: .pdf, data: Data("pdf".utf8))
        for (i, kind) in PaperTemplate.Kind.allCases.enumerated() {
            let paper = Paper(color: PaperColor.allCases[i % 3],
                              template: PaperTemplate(kind: kind, background: i % 2 == 0 ? .white : nil, lineColor: .black,
                                                      asset: kind == .imported ? asset : nil),
                              quarterTurns: i % 4)
            let read = try roundTrip(StorageSamples.page(strokes: 0, paper: paper), assets: [asset])
            XCTAssertEqual(read.paper, paper)
            XCTAssertEqual(read.paper.template.asset?.data, kind == .imported ? asset.data : nil)
        }
    }

    func testPointsStayWithinTheirTolerance() throws {
        var points: [StrokePoint] = []
        for i in 0..<500 {
            func wave(_ period: Float) -> Float { sin(Float(i) / period) }
            points.append(StrokePoint(x: 300 + 250 * wave(9), y: 400 - 390 * wave(7), force: abs(wave(5)),
                                      altitude: 0.7 + 0.5 * wave(11), azimuth: 3 * wave(13), rollAngle: -3 * wave(17),
                                      timestamp: 123_456.789 + Double(i) / 240))
        }
        let page = PageDocument(size: CGSize(width: 600, height: 800),
                                strokes: [Stroke(style: StorageSamples.stroke().style, points: points)])
        let read = try roundTrip(page)
        XCTAssertEqual(read.strokes[0].points.count, points.count)
        for (a, b) in zip(points, read.strokes[0].points) {
            XCTAssertEqual(a.x, b.x, accuracy: 0.0051)
            XCTAssertEqual(a.y, b.y, accuracy: 0.0051)
            XCTAssertEqual(a.force, b.force, accuracy: 0.000_051)
            XCTAssertEqual(a.altitude, b.altitude, accuracy: 0.000_051)
            XCTAssertEqual(a.azimuth, b.azimuth, accuracy: 0.000_051)
            XCTAssertEqual(a.rollAngle, b.rollAngle, accuracy: 0.000_051)
            XCTAssertEqual(a.timestamp, b.timestamp, accuracy: 0.000_001)
        }
        XCTAssertEqual(try roundTrip(read), read, "saving again must not move anything")
    }

    func testValuesThatAreNotNumbers() throws {
        func point(_ value: Float, _ time: Double) -> StrokePoint {
            StrokePoint(x: value, y: value, force: value, altitude: value, azimuth: value, rollAngle: value,
                        timestamp: time)
        }
        let strange = [point(.nan, .nan), point(4, 1), point(.infinity, .infinity), point(-.infinity, -.infinity),
                       point(.greatestFiniteMagnitude, .greatestFiniteMagnitude),
                       point(-.greatestFiniteMagnitude, -.greatestFiniteMagnitude)]
        let item = PageItem(frame: CGRect(x: CGFloat.nan, y: .infinity, width: -.infinity, height: 1), rotation: .nan,
                            content: .shape(ShapeItem(kind: .line)))
        let page = PageDocument(size: CGSize(width: 10, height: 10), items: [item],
                                strokes: [Stroke(style: StorageSamples.stroke().style, points: strange)])
        let read = try roundTrip(page)
        XCTAssertEqual(read.strokes[0].points.count, strange.count)
        XCTAssertEqual(read.strokes[0].points[0].x, 0)
        XCTAssertEqual(read.strokes[0].points[2].x, 4)
        XCTAssertTrue(read.strokes[0].points.allSatisfy { $0.x.isFinite && $0.timestamp.isFinite })
        XCTAssertEqual(read.items.map(\.id), [item.id])
    }

    func testTenThousandStrokesInGoodTime() throws {
        let page = PageDocument(size: CGSize(width: 600, height: 800),
                                strokes: (0..<10_000).map { StorageSamples.stroke(points: 20, x: Float($0 % 500)) })
        let start = ContinuousClock.now
        let read = try roundTrip(page)
        XCTAssertLessThan(start.duration(to: .now), .seconds(30))
        XCTAssertEqual(read, page)
    }

    func testEveryDamagedByteIsNoticed() throws {
        let bytes = try PageCodec.encode(
            StorageSamples.page(strokes: 2, items: [StorageSamples.image(StorageSamples.asset())]), revision: 1)
        for i in bytes.indices {
            for mask: UInt8 in [0x01, 0x80, 0xFF] {
                var damaged = bytes
                damaged[i] ^= mask
                XCTAssertThrowsError(try PageCodec.decode(damaged) { $0 }, "byte \(i)")
                _ = try? PageCodec.head(of: Data(damaged))
            }
        }
    }

    func testCutFilesAreNoticed() throws {
        let bytes = try PageCodec.encode(StorageSamples.page(strokes: 2), revision: 1)
        for length in 0..<bytes.count {
            XCTAssertThrowsError(try PageCodec.decode(Array(bytes.prefix(length))) { $0 }, "\(length) bytes")
        }
        XCTAssertThrowsError(try PageCodec.decode(bytes + [0]) { $0 })
    }

    /// The checksum is right here, so only the checks of each length can help.
    func testHostileLengthsThrow() {
        for size: UInt64 in [1_000, UInt64(Int32.max), UInt64.max] {
            var out = PageByteWriter()
            out.putHeader()
            out.record(.pageInfo) {
                $0.put(UInt64(1))
                $0.put(UUID())
                $0.put(Double(1))
                $0.put(Double(1))
                $0.put(varint: size)
            }
            XCTAssertThrowsError(try PageCodec.decode(out.bytes) { $0 })
            XCTAssertThrowsError(try PageCodec.head(of: Data(out.bytes)))
        }
        var reader = PageByteReader([UInt8](repeating: 0xFF, count: 12))
        XCTAssertThrowsError(try reader.varint())
    }

    func testUnknownRecordsAreSkippedAndNewerVersionsRefused() throws {
        let page = StorageSamples.page()
        var bytes = try PageCodec.encode(page, revision: 1)
        var unknown = PageByteWriter()
        unknown.record(.link) { $0.put(raw: [1, 2, 3]) }
        // Before the last record, which is ten bytes long.
        bytes.insert(contentsOf: unknown.bytes, at: bytes.count - 10)
        XCTAssertEqual(try PageCodec.decode(bytes) { $0 }.page, page)

        bytes[4] = 2
        XCTAssertThrowsError(try PageCodec.decode(bytes) { $0 }) { XCTAssertEqual($0 as? StorageError, .newerVersion) }
    }

    // MARK: Change log

    /// Edits of every kind, and the page after each.
    private func history(_ start: PageDocument) -> (edits: [PageEdit], pages: [PageDocument]) {
        let first = StorageSamples.stroke(), items = StorageSamples.everyItem(StorageSamples.asset())
        var edits: [PageEdit] = [], pages = [start]
        func add(_ edit: (PageDocument) -> PageEdit) {
            let page = pages[pages.count - 1], new = edit(page)
            edits.append(new)
            pages.append(page.applying(new))
        }
        add { $0.appending(first) }
        add { page in
            PageEdit(removals: [2, 0].map { .init(index: $0, stroke: page.strokes[$0]) },
                     insertions: [3, 0, 1].map { .init(index: $0, stroke: StorageSamples.stroke(x: Float($0))) })
        }
        for item in items { add { $0.appending(item) } }
        add { $0.replacing([items[1].with(rotation: 1)]) }
        add { page in PageEdit(itemRemovals: [.init(index: 0, item: page.items[0])]) }
        add { $0.changingPaper(to: Paper(color: .dark, template: PaperTemplate(kind: .music), quarterTurns: 3)) }
        add { _ in edits[edits.count - 1].inverse }
        return (edits, pages)
    }

    func testEditsReplayExactly() throws {
        let (edits, pages) = history(StorageSamples.page())
        var bytes = PageCodec.logStart(revision: 9)
        for edit in edits { bytes += try PageCodec.encode(edit) }
        let log = PageCodec.decodeLog(bytes) { $0 }
        XCTAssertEqual(log.revision, 9)
        XCTAssertFalse(log.isDamaged)
        XCTAssertEqual(log.edits.count, edits.count)
        var replay = PageReplay(pages[0])
        for (edit, expected) in zip(log.edits, pages.dropFirst()) {
            XCTAssertTrue(replay.apply(edit))
            XCTAssertEqual(replay.result, expected)
        }
    }

    func testEditForAnotherPageChangesNothing() throws {
        let page = StorageSamples.page(), other = StorageSamples.page(strokes: 9)
        let wrong = [
            PageEdit(removals: [.init(index: 0, stroke: other.strokes[0])]),
            PageEdit(removals: [.init(index: 8, stroke: other.strokes[8])]),
            PageEdit(removals: [0, 0].map { .init(index: $0, stroke: page.strokes[0]) }),
            PageEdit(insertions: [.init(index: 4, stroke: other.strokes[0])]),
        ]
        for edit in wrong {
            let log = try PageCodec.decodeLog(PageCodec.logStart(revision: 1) + PageCodec.encode(edit)) { $0 }
            var replay = PageReplay(page)
            XCTAssertFalse(replay.apply(try XCTUnwrap(log.edits.first)))
            XCTAssertEqual(replay.result, page)
        }
    }

    func testTornTailAtEveryLength() throws {
        let page = StorageSamples.page()
        let whole = try PageCodec.logStart(revision: 1) + PageCodec.encode(page.appending(StorageSamples.stroke()))
        let last = try PageCodec.encode(page.appending(StorageSamples.stroke()))
        for length in 0..<last.count {
            let log = PageCodec.decodeLog(whole + last.prefix(length)) { $0 }
            XCTAssertEqual(log.edits.count, 1, "\(length) bytes")
            XCTAssertFalse(log.isDamaged)
            // The file can have its new length already, without the content.
            let zeros = [UInt8](repeating: 0, count: last.count - length)
            let padded = PageCodec.decodeLog(whole + Array(last.prefix(length)) + zeros) { $0 }
            XCTAssertFalse(padded.isDamaged)
            XCTAssertLessThanOrEqual(padded.edits.count, 2)
        }
    }

    func testDamageInsideALogIsNoticed() throws {
        let page = StorageSamples.page()
        let start = PageCodec.logStart(revision: 1)
        let record = try PageCodec.encode(page.appending(StorageSamples.stroke()))
        var bytes = start + record + record
        // In the payload of the first of two edits.
        bytes[start.count + 20] ^= 0x10
        let log = PageCodec.decodeLog(bytes) { $0 }
        XCTAssertTrue(log.isDamaged)
        XCTAssertTrue(log.edits.isEmpty)
    }
}
