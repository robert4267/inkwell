import CoreContracts
@testable import DocumentStore
import XCTest

final class BackupTests: XCTestCase {
    private var folder = URL(filePath: "/")
    private var suite = ""

    override func setUpWithError() throws {
        suite = "BackupTests-\(UUID().uuidString)"
        folder = FileManager.default.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        UserDefaults().removePersistentDomain(forName: suite)
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: Helpers

    private func place(_ name: String) -> URL { folder.appending(path: name, directoryHint: .isDirectory) }

    private func store(_ name: String = "Library") -> NotebookStore { NotebookStore(root: place(name)) }

    private func backup(of store: NotebookStore) -> LibraryBackup {
        LibraryBackup(store: store, backups: place("Backups"), defaults: UserDefaults(suiteName: suite)!,
                      temporary: place("Temporary"))
    }

    private func names(in folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: place(folder).path(percentEncoded: false))) ?? []).sorted()
    }

    private func date(_ day: Int, hour: Int = 12) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: 2040, month: 3, day: day, hour: hour))!
    }

    private func page(_ text: String) -> PageDocument {
        let points = (0..<20).map {
            StrokePoint(x: Float($0), y: 10, force: 0.5, altitude: 1, azimuth: 0, rollAngle: 0, timestamp: Double($0) / 240)
        }
        return PageDocument(size: CGSize(width: 400, height: 500),
                            items: [PageItem(frame: CGRect(x: 1, y: 2, width: 100, height: 50), content: .text(TextBox(text: text)))],
                            strokes: [Stroke(style: InkStyle(tool: .ballPen, color: .black, width: 2), points: points)])
    }

    /// Changes the library in a way that shows in the list of notebooks.
    private func rename(_ notebook: NotebookInfo, to title: String, in store: NotebookStore) async throws {
        var changed = notebook
        changed.title = title
        try await store.save(changed)
    }

    // MARK: On demand

    func testABackupBringsEverythingBack() async throws {
        let source = store()
        let parent = LibraryFolder(name: "Universit\u{00E4}t")
        try await source.save(parent)
        let info = NotebookInfo(title: "Notes", folder: parent.id, isFavorite: true)
        let pages = [page("one"), page("two")]
        try await source.create(info, pages: pages)

        let file = try await backup(of: source).makeBackup()
        XCTAssertEqual(file.pathExtension, "inkwellbackup")
        XCTAssertEqual(names(in: "Temporary/Work"), [], "nothing temporary is left")

        let target = store("Other")
        let report = try await backup(of: target).restore(from: file)
        XCTAssertEqual(report, MergeReport(notebooks: 1, folders: 1))
        XCTAssertEqual(names(in: "Temporary/Work"), [])

        let library = try await target.contents().library
        XCTAssertEqual(library.folders.map(\.id), [parent.id])
        XCTAssertEqual(library.notebooks.map(\.title), ["Notes"])
        let session = try await target.open(info.id)
        XCTAssertEqual(session.outline.pages.map(\.id), pages.map(\.id))
        let text = try session.page(pages[1].id).items.first?.content
        XCTAssertEqual(text, .text(TextBox(text: "two")))
        XCTAssertEqual(try session.page(pages[0].id).strokes.count, 1)
    }

    func testRestoringTwiceAddsNothingNew() async throws {
        let source = store()
        try await source.create(NotebookInfo(title: "Notes"), pages: [page("one")])
        let backup = self.backup(of: source)
        let file = try await backup.makeBackup()
        let report = try await backup.restore(from: file)
        XCTAssertEqual(report.notebooks, 0)
        let library = try await source.contents().library
        XCTAssertEqual(library.notebooks.count, 1)
    }

    func testAnEmptyLibraryCanBeBackedUp() async throws {
        let file = try await backup(of: store()).makeBackup()
        let report = try await backup(of: store("Other")).restore(from: file)
        XCTAssertEqual(report, MergeReport())
    }

    func testOtherFilesAreNotRestored() async throws {
        let backup = self.backup(of: store())
        let text = folder.appending(path: "text.inkwellbackup", directoryHint: .notDirectory)
        try Data("Hello".utf8).write(to: text)
        await assertThrows(ZipError.damaged) { _ = try await backup.restore(from: text) }

        let archive = folder.appending(path: "zip.inkwellbackup", directoryHint: .notDirectory)
        var writer = try ZipWriter(url: archive)
        try writer.add("library/x", data: Data([1]))
        try writer.finish()
        await assertThrows(BackupError.notABackup) { _ = try await backup.restore(from: archive) }

        writer = try ZipWriter(url: archive)
        try writer.add(BackupManifest.fileName, data: Data(#"{"format": 99}"#.utf8))
        try writer.finish()
        await assertThrows(BackupError.tooNew) { _ = try await backup.restore(from: archive) }
        XCTAssertEqual(names(in: "Temporary/Work"), [])
    }

    private func assertThrows<Failure: Error & Equatable>(_ expected: Failure, line: UInt = #line,
                                                          _ work: @Sendable () async throws -> Void) async {
        do {
            try await work()
            XCTFail("nothing was thrown", line: line)
        } catch {
            XCTAssertEqual(error as? Failure, expected, line: line)
        }
    }

    // MARK: Daily

    func testOneBackupPerDayAndFiveKept() async throws {
        let store = self.store()
        let notebook = NotebookInfo(title: "Notes")
        try await store.create(notebook, pages: [page("one")])
        let backup = self.backup(of: store)
        try FileManager.default.createDirectory(at: place("Backups"), withIntermediateDirectories: true)
        let own = place("Backups").appending(path: "my own file.txt", directoryHint: .notDirectory)
        try Data([1]).write(to: own)

        for day in 1...7 {
            try await rename(notebook, to: "Day \(day)", in: store)
            try await backup.backUpIfDue(now: date(day))
            try await rename(notebook, to: "Day \(day), later", in: store)
            try await backup.backUpIfDue(now: date(day, hour: 20))
            let status = await backup.status()
            XCTAssertEqual(status, BackupStatus(isOn: true, last: date(day)), "only the first one of the day counts")
        }
        XCTAssertEqual(names(in: "Backups"), (3...7).map { "Inkwell 2040-03-0\($0).inkwellbackup" } + ["my own file.txt"])
        XCTAssertEqual(names(in: "Temporary/Work"), [])

        // The newest one is whole.
        let newest = place("Backups").appending(path: "Inkwell 2040-03-07.inkwellbackup", directoryHint: .notDirectory)
        let other = self.store("Other")
        _ = try await self.backup(of: other).restore(from: newest)
        let library = try await other.contents().library
        XCTAssertEqual(library.notebooks.map(\.title), ["Day 7"])
    }

    func testNothingNewNeedsNoBackup() async throws {
        let store = self.store()
        let notebook = NotebookInfo(title: "Notes")
        try await store.create(notebook, pages: [page("one")])
        let backup = self.backup(of: store)
        try await backup.backUpIfDue(now: date(1))
        try await backup.backUpIfDue(now: date(2))
        XCTAssertEqual(names(in: "Backups"), ["Inkwell 2040-03-01.inkwellbackup"])

        try await rename(notebook, to: "New", in: store)
        try await backup.backUpIfDue(now: date(3))
        XCTAssertEqual(names(in: "Backups").count, 2)
    }

    func testSwitchedOffMeansNoBackup() async throws {
        let backup = self.backup(of: store())
        await backup.setOn(false)
        try await backup.backUpIfDue(now: date(1))
        XCTAssertEqual(names(in: "Backups"), [])
        await backup.setOn(true)
        try await backup.backUpIfDue(now: date(1))
        XCTAssertEqual(names(in: "Backups").count, 1)
    }

    func testACancelledBackupLeavesNothingAndIsTriedAgain() async throws {
        let store = self.store()
        try await store.create(NotebookInfo(title: "Notes"), pages: [page("one")])
        let backup = self.backup(of: store)
        let now = date(1)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await backup.backUpIfDue(now: now)
        }
        do {
            try await task.value
            XCTFail("was not cancelled")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertEqual(names(in: "Backups"), [])
        XCTAssertEqual(names(in: "Temporary/Work"), [])
        try await backup.backUpIfDue(now: now)
        XCTAssertEqual(names(in: "Backups").count, 1)
    }

    // MARK: Outside folder

    func testCopiesGoToTheOutsideFolder() async throws {
        let store = self.store()
        let notebook = NotebookInfo(title: "Notes")
        try await store.create(notebook, pages: [page("one")])
        let outside = place("Outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        // Files of someone else, one of them in the way.
        let foreign = ["Inkwell 2040-03-01.inkwellbackup", "Inkwell 2039-01-01.inkwellbackup"]
        for name in foreign { try Data("foreign".utf8).write(to: outside.appending(path: name, directoryHint: .notDirectory)) }

        let backup = self.backup(of: store)
        try await backup.setOutsideFolder(outside)
        for day in 1...7 {
            try await rename(notebook, to: "Day \(day)", in: store)
            try await backup.backUpIfDue(now: date(day))
        }
        let status = await backup.status()
        XCTAssertEqual(status.outsideFolder, "Outside")
        XCTAssertNil(status.outsideProblem)
        XCTAssertEqual(names(in: "Outside"), (["Inkwell 2039-01-01", "Inkwell 2040-03-01"]
            + (3...7).map { "Inkwell 2040-03-0\($0)" }).map { "\($0).inkwellbackup" })
        for name in foreign {
            let data = try Data(contentsOf: outside.appending(path: name, directoryHint: .notDirectory))
            XCTAssertEqual(data, Data("foreign".utf8))
        }
        let newest = "Inkwell 2040-03-07.inkwellbackup"
        XCTAssertEqual(try Data(contentsOf: outside.appending(path: newest, directoryHint: .notDirectory)),
                       try Data(contentsOf: place("Backups").appending(path: newest, directoryHint: .notDirectory)))
    }

    func testAMissingOutsideFolderIsReportedAndNothingElse() async throws {
        let backup = self.backup(of: store())
        let outside = place("Outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try await backup.setOutsideFolder(outside)
        try FileManager.default.removeItem(at: outside)

        try await backup.backUpIfDue(now: date(1))
        XCTAssertEqual(names(in: "Backups").count, 1)
        var status = await backup.status()
        XCTAssertEqual(status.last, date(1))
        XCTAssertEqual(status.outsideProblem, BackupError.folderMissing.errorDescription)

        // Choosing a folder again makes up for the copy on the same day.
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try await backup.setOutsideFolder(outside)
        try await backup.backUpIfDue(now: date(1, hour: 13))
        status = await backup.status()
        XCTAssertNil(status.outsideProblem)
        XCTAssertEqual(names(in: "Outside"), names(in: "Backups"))

        try await backup.setOutsideFolder(nil)
        status = await backup.status()
        XCTAssertNil(status.outsideFolder)
        XCTAssertEqual(names(in: "Outside").count, 1, "copies stay")
    }
}
