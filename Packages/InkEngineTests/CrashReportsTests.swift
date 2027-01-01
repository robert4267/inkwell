import Foundation
import XCTest
@testable import UI

final class CrashReportsTests: XCTestCase {
    func testOnlyTheLastTenAreKept() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        CrashReports.keep([], in: folder, at: Date())
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
        for i in 0..<12 {
            CrashReports.keep([Data("\(i)".utf8)], in: folder, at: Date(timeIntervalSince1970: Double(i) * 60))
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).sorted()
        XCTAssertEqual(names.count, 10)
        let newest = try Data(contentsOf: folder.appending(path: try XCTUnwrap(names.last)))
        XCTAssertEqual(String(decoding: newest, as: UTF8.self), "11")
    }
}
