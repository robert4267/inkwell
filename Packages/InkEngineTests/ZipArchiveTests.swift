import Compression
@testable import DocumentStore
import XCTest

final class ZipArchiveTests: XCTestCase {
    private var folder = URL(filePath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "Zip-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    // MARK: Helpers

    private func file(_ name: String = UUID().uuidString) -> URL { folder.appending(path: name, directoryHint: .notDirectory) }

    private func save(_ data: Data) throws -> URL {
        let url = file()
        try data.write(to: url)
        return url
    }

    private func write(_ files: [(String, Data)], largeFrom: UInt64 = 0xF000_0000) throws -> URL {
        let url = file()
        let writer = try ZipWriter(url: url, largeFrom: largeFrom)
        for (name, data) in files { try writer.add(name, data: data) }
        try writer.finish()
        return url
    }

    private func contents(_ url: URL) throws -> [String: Data] {
        let reader = try ZipReader(url: url)
        var result: [String: Data] = [:]
        for entry in reader.entries where !entry.isDirectory { result[entry.name] = try reader.data(entry, limit: 64 << 20) }
        return result
    }

    private func extracted(_ url: URL, freeSpace: UInt64? = nil) throws -> [String: Data] {
        let target = file()
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: target) }
        try ZipReader(url: url).extract(folder: "a", to: target, freeSpace: freeSpace)
        var result: [String: Data] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: target.path(percentEncoded: false)) {
            let place = target.appending(path: path, directoryHint: .notDirectory)
            if let data = try? Data(contentsOf: place) { result[path] = data }
        }
        return result
    }

    /// Looks random, but is the same every time.
    private func noise(_ count: Int) -> Data {
        var state: UInt32 = 1
        return Data((0..<count).map { _ in
            state = state &* 1_664_525 &+ 1_013_904_223
            return UInt8(truncatingIfNeeded: state >> 24)
        })
    }

    /// An archive with one file, put together byte by byte.
    private func handmade(name: String, data: Data, method: UInt16 = 0, size: UInt32? = nil,
                          attributes: UInt32 = 0) -> Data {
        func little(_ values: [(UInt32, Int)]) -> Data {
            Data(values.flatMap { value, count in (0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * UInt32($0))) } })
        }
        var checksum = ZipChecksum()
        checksum.add(data)
        let packed = UInt32(data.count), size = size ?? packed, length = UInt32(name.utf8.count)
        let shared: [(UInt32, Int)] = [(20, 2), (0x800, 2), (UInt32(method), 2), (0, 2), (0x21, 2), (checksum.value, 4),
                                       (packed, 4), (size, 4), (length, 2), (0, 2)]
        let local = little([(0x0403_4B50, 4)] + shared) + Data(name.utf8) + data
        let entry = little([(0x0201_4B50, 4), (0x031E, 2)] + shared + [(0, 2), (0, 2), (0, 2), (attributes, 4), (0, 4)])
            + Data(name.utf8)
        let end = little([(0x0605_4B50, 4), (0, 2), (0, 2), (1, 2), (1, 2), (UInt32(entry.count), 4),
                          (UInt32(local.count), 4), (0, 2)])
        return local + entry + end
    }

    private func assertThrows(_ expected: ZipError, line: UInt = #line, _ work: () throws -> Void) {
        XCTAssertThrowsError(try work(), line: line) { XCTAssertEqual($0 as? ZipError, expected, line: line) }
    }

    // MARK: Round trips

    func testChecksumMatchesThePublishedExample() {
        var checksum = ZipChecksum()
        checksum.add(Data("1234".utf8))
        checksum.add(Data("56789".utf8))
        XCTAssertEqual(checksum.value, 0xCBF4_3926)
    }

    func testAnEmptyArchive() throws {
        XCTAssertEqual(try contents(try write([])), [:])
        XCTAssertEqual(try contents(try write([], largeFrom: 0)), [:])
    }

    func testFilesComeBackAsTheyWere() throws {
        let files = [
            ("empty", Data()), ("small.txt", Data("Hello".utf8)), ("\u{00DC}bung/\u{65E5}\u{8A18} \u{1F4D3}.txt", Data("abc".utf8)),
            ("random", noise(StreamCodec.pieceSize * 2 + 77)), ("even", Data(repeating: 7, count: 3_000_000)),
            ("exact", noise(StreamCodec.pieceSize)),
        ]
        let expected = Dictionary(uniqueKeysWithValues: files)
        XCTAssertEqual(try contents(try write(files)), expected)
        XCTAssertEqual(try contents(try write(files, largeFrom: 0)), expected, "64-bit sizes")
        XCTAssertEqual(try contents(try write(files, largeFrom: 1000)), expected, "some 64-bit sizes")
    }

    func testManyFiles() throws {
        let files = (0..<3000).map { ("folder \($0 % 7)/\($0)", Data("\($0)".utf8)) }
        XCTAssertEqual(try contents(try write(files)), Dictionary(uniqueKeysWithValues: files))
    }

    func testFilesFromDiskAndImagesStayPacked() throws {
        let text = try save(Data(repeating: 65, count: 400_000))
        let image = try save(Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data(repeating: 0, count: 400_000))
        let url = file()
        let writer = try ZipWriter(url: url)
        try writer.addFolder("a")
        try writer.addFolder("a/nothing")
        try writer.add("a/text", from: text)
        let before = try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[.size] as? Int
        try writer.add("a/b/image", from: image)
        try writer.finish()
        let after = try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[.size] as? Int
        XCTAssertLessThan(try XCTUnwrap(before), 10_000)
        XCTAssertGreaterThan(try XCTUnwrap(after), 400_000)
        XCTAssertEqual(try extracted(url), ["text": try Data(contentsOf: text), "b/image": try Data(contentsOf: image)])
    }

    // MARK: Archives of others

    func testArchivesMadeByPython() throws {
        // zipfile of Python 3.14: stored, packed, a name in UTF-8.
        let plain = try XCTUnwrap(Data(base64Encoded: "UEsDBBQAAAAAAIMYIlgY/uJWHAAAABwAAAAJAAAAaGVsbG8udHh0SGVsbG8gZnJvbSBhbm90aGVyIHByb2dyYW0uClBLAwQUAAAICACDGCJYh7isqxAAAACwBAAAEgAAAE5vdGl6ZW4vw5xidW5nLnR4dEtMSlZIHMWjeBSP4qTBjwFQSwECFAAUAAAAAACDGCJYGP7iVhwAAAAcAAAACQAAAAAAAAAAAAAApIEAAAAAaGVsbG8udHh0UEsBAhQAFAAACAgAgxgiWIe4rKsQAAAAsAQAABIAAAAAAAAAAAAAAKSBQwAAAE5vdGl6ZW4vw5xidW5nLnR4dFBLBQYAAAAAAgACAHcAAACDAAAAAAA="))
        XCTAssertEqual(try contents(try save(plain)), [
            "hello.txt": Data("Hello from another program.\n".utf8),
            "Notizen/\u{00DC}bung.txt": Data(String(repeating: "abc ", count: 300).utf8),
        ])
        // Written as a stream, so the sizes follow the data.
        let stream = try XCTUnwrap(Data(base64Encoded: "UEsDBBQACAAIAIMYIlgAAAAAAAAAAAAAAAAKAAAAc3RyZWFtLnR4dCsuKUpNzE1NUSgeZaQMSQYAUEsHCDcqRNIRAAAAwgEAAFBLAQIUABQACAAIAIMYIlg3KkTSEQAAAMIBAAAKAAAAAAAAAAAAAACAAQAAAABzdHJlYW0udHh0UEsFBgAAAAABAAEAOAAAAEkAAAAAAA=="))
        XCTAssertEqual(try contents(try save(stream)), ["stream.txt": Data(String(repeating: "streamed ", count: 50).utf8)])
        // With 64-bit sizes everywhere.
        let large = try XCTUnwrap(Data(base64Encoded: "UEsDBC0AAAAIAIMYIljrN15K//////////8JABQAbGFyZ2UudHh0AQAQALgBAAAAAAAAEwAAAAAAAAArzqwoqdRNyy8tUigeZaYNGSYAUEsBAi0ALQAAAAgAgxgiWOs3Xkr//////////wkAFAAAAAAAAAAAAKSBAAAAAGxhcmdlLnR4dAEAEAC4AQAAAAAAABMAAAAAAAAAUEsGBiwAAAAAAAAALQAtAAAAAAAAAAAAAQAAAAAAAAABAAAAAAAAAEsAAAAAAAAATgAAAAAAAABQSwYHAAAAAJkAAAAAAAAAAQAAAFBLBQYAAAAAAQABAEsAAABOAAAAAAA="))
        XCTAssertEqual(try contents(try save(large)), ["large.txt": Data(String(repeating: "sixty-four ", count: 40).utf8)])
    }

    func testAnArchiveMadeByHand() throws {
        let data = Data("by hand".utf8)
        XCTAssertEqual(try contents(try save(handmade(name: "a/x", data: data))), ["a/x": data])
        XCTAssertEqual(try extracted(try save(handmade(name: "a/x", data: data))), ["x": data])
    }

    // MARK: Damage

    func testDamageNeverGoesUnnoticed() throws {
        let files = [("a/one", Data("The first file, stored or packed".utf8)), ("a/two", Data(repeating: 9, count: 5000)),
                     ("a/b/three", noise(60))]
        let url = file()
        let writer = try ZipWriter(url: url)
        try writer.addFolder("a")
        for (name, data) in files { try writer.add(name, data: data) }
        try writer.finish()
        let whole = try Data(contentsOf: url)
        let expected = Dictionary(uniqueKeysWithValues: files.map { (String($0.0.dropFirst(2)), $0.1) })
        XCTAssertEqual(try extracted(url), expected)

        for i in whole.indices {
            for change: UInt8 in [0x01, 0x80, 0xFF] {
                var damaged = whole
                damaged[i] ^= change
                // Some bytes, such as dates, mean nothing here. All others must be noticed.
                if let result = try? extracted(try save(damaged)) { XCTAssertEqual(result, expected, "byte \(i)") }
            }
        }
        for length in 0..<whole.count { XCTAssertThrowsError(try contents(try save(whole.prefix(length))), "\(length) bytes") }
    }

    func testOtherFilesAreRefused() throws {
        assertThrows(.damaged) { _ = try ZipReader(url: try save(Data())) }
        assertThrows(.damaged) { _ = try ZipReader(url: try save(noise(200_000))) }
        assertThrows(.unsupported) { _ = try contents(try save(handmade(name: "x", data: Data([1, 2, 3]), method: 14))) }
    }

    // MARK: Tricks

    func testPathsCannotLeaveTheFolder() throws {
        for name in ["/a/x", "a/../../x", "../x", "a/..", "a//x", "a/./x", "a\\..\\x", "a/\0x"] {
            assertThrows(.suspicious) { _ = try extracted(try save(handmade(name: name, data: Data("x".utf8)))) }
        }
    }

    func testLinksAndDevicesAreRefused() throws {
        for kind: UInt32 in [0o120777, 0o020666, 0o010666, 0o040755] {
            assertThrows(.suspicious) {
                _ = try extracted(try save(handmade(name: "a/x", data: Data("/etc".utf8), attributes: kind << 16)))
            }
        }
    }

    func testTheSameNameTwiceIsRefused() throws {
        let url = try write([("a/x", Data("1".utf8)), ("a/x", Data("2".utf8))])
        assertThrows(.damaged) { _ = try ZipReader(url: url) }
    }

    func testFalseSizesAreRefused() throws {
        let codec = try StreamCodec(.pack, COMPRESSION_ZLIB)
        var packed = Data()
        try codec.process(Data(repeating: 0, count: 4_000_000), isLast: true) { packed.append($0) }
        // Unpacks to far more than it says.
        assertThrows(.damaged) { _ = try contents(try save(handmade(name: "x", data: packed, method: 8, size: 10))) }
        // Says far more than deflate could hold.
        assertThrows(.damaged) { _ = try contents(try save(handmade(name: "x", data: Data([3, 0]), method: 8, size: 1 << 30))) }
        assertThrows(.damaged) { _ = try contents(try save(handmade(name: "x", data: Data([1]), size: 2))) }
    }

    func testAFullDiskIsNoticedFirst() throws {
        let url = try write([("a/x", Data(repeating: 1, count: 1_000_000))])
        assertThrows(.noSpace) { _ = try extracted(url, freeSpace: 64 << 20) }
        XCTAssertEqual(try extracted(url, freeSpace: 66 << 20).count, 1)
    }

    func testACancelledTaskStops() async throws {
        let url = file()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            let writer = try ZipWriter(url: url)
            try writer.add("x", data: Data([1]))
        }
        do {
            try await task.value
            XCTFail("was not cancelled")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }
}
