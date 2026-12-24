import CoreContracts
import CoreGraphics
import Synchronization
import XCTest
@testable import DocumentStore

/// Collects what hooks and background tasks see.
private final class StoreRecorder<Value: Sendable>: Sendable {
    private let values = Mutex<[Value]>([])
    func add(_ value: Value) { values.withLock { $0.append(value) } }
    var all: [Value] { values.withLock { $0 } }
}

final class NotebookStoreTests: XCTestCase {
    private let place = FileManager.default.temporaryDirectory.appending(path: "store-\(UUID().uuidString)",
                                                                         directoryHint: .isDirectory)
    private var root: URL { place.appending(path: "Library", directoryHint: .isDirectory) }
    private var files: LibraryFiles { LibraryFiles(root: root) }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: place) }

    private func add(_ pages: [PageDocument], title: String = "Notes", to store: NotebookStore,
                     folder: FolderID? = nil) async throws -> NotebookInfo {
        let info = NotebookInfo(title: title, folder: folder)
        try await store.create(info, pages: pages)
        return info
    }

    /// What a start after a crash would find.
    private func reread(_ id: NotebookID, _ page: PageID, in library: URL? = nil) async throws -> PageDocument {
        let copy = place.appending(path: "copy-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.copyItem(at: library ?? root, to: copy)
        return try await NotebookStore(root: copy).open(id).page(page)
    }

    private func fileNames(_ folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).sorted()
    }

    // MARK: Library

    func testLibraryComesBackAsItWasSaved() async throws {
        let store = NotebookStore(root: root)
        let empty = try await store.contents()
        XCTAssertEqual(empty.library, LibraryContents())
        let outer = LibraryFolder(name: "Uni", look: FolderLook(tint: .red, icon: .none))
        var inner = LibraryFolder(name: "Maths", parent: outer.id, trashed: Date())
        try await store.save(outer)
        try await store.save(inner)
        inner.name = "Algebra"
        try await store.save(inner)
        var info = NotebookInfo(title: "A", cover: CoverDesign(style: .cat, tint: .rose), folder: inner.id,
                                isFavorite: true, isLocked: true)
        try await store.create(info, pages: [StorageSamples.page()])
        info.title = "B \u{1F58B}"
        info.trashed = Date()
        try await store.save(info)

        for _ in 0..<2 {
            let read = try await NotebookStore(root: root).contents()
            XCTAssertEqual(read.library, LibraryContents(folders: [outer, inner], notebooks: [info]))
            XCTAssertEqual(read.problems, [])
        }
        try await store.deleteForever(info.id)
        try await store.deleteForever(inner.id)
        let left = try await store.contents()
        XCTAssertEqual(left.library, LibraryContents(folders: [outer]))
        XCTAssertFalse(files.notebook(info.id).exists)
    }

    func testIndexIsNeverTrustedOverTheFiles() async throws {
        let store = NotebookStore(root: root)
        var info = try await add([StorageSamples.page()], title: "Old", to: store)
        _ = try await store.contents()
        XCTAssertNotNil(LibraryIndex(file: files.index).entries()[info.id.rawValue.uuidString])

        info.title = "New"
        try files.write(info, to: files.notebook(info.id))
        let changed = try await store.contents()
        XCTAssertEqual(changed.library.notebooks, [info])

        let good = try Data(contentsOf: files.index)
        var broken = good
        for i in stride(from: 100, to: broken.count, by: 7) { broken[i] ^= 0x55 }
        for content in [Data(), Data("nonsense".utf8), good.prefix(good.count / 2), broken] {
            try Data(content).write(to: files.index)
            let read = try await NotebookStore(root: root).contents()
            XCTAssertEqual(read.library.notebooks, [info])
        }
        try FileManager.default.removeItem(at: files.index)
        let rebuilt = try await store.contents()
        XCTAssertEqual(rebuilt.library.notebooks, [info])
        XCTAssertNotNil(LibraryIndex(file: files.index).entries()[info.id.rawValue.uuidString])
    }

    func testDamagedNotebookIsNamedAndLeftAlone() async throws {
        let store = NotebookStore(root: root)
        let good = try await add([StorageSamples.page()], title: "Good", to: store)
        let bad = try await add([StorageSamples.page()], title: "Bad", to: store)
        _ = try await store.contents()
        let damage = Data("{".utf8)
        try damage.write(to: files.notebook(bad.id).info)
        let read = try await store.contents()
        XCTAssertEqual(read.library.notebooks, [good])
        XCTAssertEqual(read.problems, ["Bad"])
        XCTAssertEqual(try Data(contentsOf: files.notebook(bad.id).info), damage)
        XCTAssertEqual(try fileNames(files.notebook(bad.id).pages).count, 1)
    }

    func testUnknownAndMissingValuesGetDefaults() async throws {
        let store = NotebookStore(root: root)
        let info = try await add([StorageSamples.page()], to: store, folder: FolderID())
        let saved = #"{"version": 9, "title": "Later", "cover": {"style": 250, "tint": 1}, "new": [1]}"#
        try Data(saved.utf8).write(to: files.notebook(info.id).info)
        let read = try await store.contents()
        XCTAssertEqual(read.library.notebooks.map(\.title), ["Later"])
        XCTAssertNil(read.library.notebooks.first?.cover)
        XCTAssertEqual(read.problems, [])
    }

    func testNothingIsHiddenByLostOrCircularFolders() async throws {
        let a = FolderID(), b = FolderID()
        try files.prepare()
        try files.changeFolders {
            $0 = [LibraryFolder(id: a, name: "A", parent: b), LibraryFolder(id: b, name: "B", parent: a),
                  LibraryFolder(name: "C", parent: FolderID())]
        }
        let store = NotebookStore(root: root)
        _ = try await add([StorageSamples.page()], to: store, folder: FolderID())
        let read = try await store.contents().library
        XCTAssertEqual(read.folders.map(\.parent), [nil, a, nil])
        XCTAssertNil(read.notebooks[0].folder)
    }

    // MARK: Pages

    func testChangesAreThereAtOnceAndAfterACrash() async throws {
        let store = NotebookStore(root: root)
        var page = StorageSamples.page(strokes: 200)
        let info = try await add([page], to: store)
        let session = try await store.open(info.id)
        for i in 0..<20 {
            let edit = page.appending(StorageSamples.stroke(x: Float(i)))
            page = page.applying(edit)
            session.record(edit, page: page)
            XCTAssertEqual(try session.page(page.id), page)
        }
        try await session.flush()
        XCTAssertEqual(try session.page(page.id), page)
        XCTAssertTrue(SafeFile.exists(files.notebook(info.id).logFile(page.id)), "a few strokes only go to the log")
        let crashed = try await reread(info.id, page.id)
        XCTAssertEqual(crashed, page)
    }

    func testOutlineIsTheNewestWithoutAFlush() async throws {
        let store = NotebookStore(root: root)
        let first = StorageSamples.page(), second = StorageSamples.page(strokes: 1)
        let info = try await add([first], to: store)
        let session = try await store.open(info.id)
        var outline = session.outline
        XCTAssertEqual(outline.pages, [PageInfo(first)])
        session.write(second)
        outline.pages.append(PageInfo(second))
        session.save(outline)
        let again = try await store.open(info.id)
        XCTAssertTrue(again === session)
        XCTAssertEqual(again.outline.pages.map(\.id), [first.id, second.id])
        XCTAssertEqual(try again.page(second.id), second)
    }

    func testWholeOutlineComesBack() async throws {
        let store = NotebookStore(root: root)
        let pages = (0..<3).map { StorageSamples.page(strokes: $0) }
        let info = try await add(pages, to: store)
        let outline = NotebookOutline(pages: pages.prefix(2).map(PageInfo.init), bookmarks: [pages[1].id],
                                      titles: [pages[0].id: "Start"],
                                      deleted: [.init(page: PageInfo(pages[2]), index: 2)], currentPage: pages[1].id)
        var session: (any NotebookSession)? = try await store.open(info.id)
        session?.save(outline)
        session = nil
        let again = try await store.open(info.id)
        XCTAssertEqual(again.outline, outline)
        XCTAssertEqual(try again.page(pages[2].id), pages[2], "deleted pages can be recovered")
    }

    func testClosingFinishesEverythingAndLeavesNoLogs() async throws {
        let store = NotebookStore(root: root)
        let page = StorageSamples.page(strokes: 100)
        let info = try await add([page], to: store)
        let edit = page.appending(StorageSamples.stroke()), after = page.applying(edit)
        var session: (any NotebookSession)? = try await store.open(info.id)
        session?.record(edit, page: after)
        session = nil
        // Waits for the one before.
        let again = try await store.open(info.id)
        XCTAssertFalse(SafeFile.exists(files.notebook(info.id).logFile(page.id)))
        XCTAssertEqual(try again.page(page.id), after)
    }

    func testOrderOfRecordWriteAndErase() async throws {
        let store = NotebookStore(root: root)
        let page = StorageSamples.page(), other = StorageSamples.page()
        let info = try await add([page, other], to: store)
        let session = try await store.open(info.id)
        let edit = page.appending(StorageSamples.stroke())
        session.record(edit, page: page.applying(edit))
        session.erase([page.id])
        XCTAssertThrowsError(try session.page(page.id))
        let new = PageDocument(id: page.id, size: page.size, strokes: [StorageSamples.stroke()])
        session.write(new)
        let next = new.appending(StorageSamples.stroke())
        session.record(next, page: new.applying(next))
        session.erase([other.id])
        try await session.flush()
        XCTAssertEqual(try session.page(page.id), new.applying(next))
        XCTAssertThrowsError(try session.page(other.id))
        XCTAssertFalse(SafeFile.exists(files.notebook(info.id).pageFile(other.id)))
        let crashed = try await reread(info.id, page.id)
        XCTAssertEqual(crashed, new.applying(next))
    }

    func testOneDamagedPageDoesNotStopTheOthers() async throws {
        let store = NotebookStore(root: root)
        let pages = [StorageSamples.page(), StorageSamples.page()]
        let info = try await add(pages, to: store)
        let folder = files.notebook(info.id)
        var bytes = try Data(contentsOf: folder.pageFile(pages[0].id))
        bytes[bytes.count / 2] ^= 1
        try bytes.write(to: folder.pageFile(pages[0].id))
        let session = try await store.open(info.id)
        XCTAssertThrowsError(try session.page(pages[0].id))
        XCTAssertEqual(try session.page(pages[1].id), pages[1])

        // Even a new page in its place does not destroy it.
        session.write(pages[0])
        try await session.flush()
        XCTAssertEqual(try session.page(pages[0].id), pages[0])
        let kept = try XCTUnwrap(fileNames(folder.pages).first { $0.hasSuffix(".damaged") })
        XCTAssertEqual(try Data(contentsOf: folder.pages.appending(path: kept)), bytes)
    }

    func testRecordingIsQuick() async throws {
        let store = NotebookStore(root: root)
        var page = StorageSamples.page(strokes: 5_000)
        let info = try await add([page], to: store)
        let session = try await store.open(info.id)
        var time = Duration.zero
        for _ in 0..<50 {
            let edit = page.appending(StorageSamples.stroke())
            page = page.applying(edit)
            let start = ContinuousClock.now
            session.record(edit, page: page)
            time += start.duration(to: .now)
        }
        XCTAssertLessThan(time / 50, .milliseconds(1))
        try await session.flush()
        XCTAssertEqual(try session.page(page.id), page)
    }

    func testReadingWhilePagesAreRewritten() async throws {
        let store = NotebookStore(root: root)
        var page = StorageSamples.page(strokes: 1)
        let id = page.id
        let info = try await add([page], to: store)
        let session = try await store.open(info.id)
        let reader = Task.detached {
            var counts: [Int] = []
            while !Task.isCancelled { counts.append(try session.page(id).strokes.count) }
            return counts
        }
        for i in 0..<150 {
            let edit = page.appending(StorageSamples.stroke())
            page = page.applying(edit)
            if i % 5 == 0 { session.write(page) } else { session.record(edit, page: page) }
            if i % 3 == 0 { try await session.flush() }
        }
        try await session.flush()
        reader.cancel()
        let counts = try await reader.value
        XCTAssertEqual(counts, counts.sorted(), "a page never goes back to an older state")
        XCTAssertEqual(try session.page(id), page)
    }

    // MARK: Crashes and errors

    func testCrashAfterEveryStep() async throws {
        let root = self.root, place = self.place
        let page = StorageSamples.page(strokes: 100)
        let first = page.appending(StorageSamples.stroke()), logged = page.applying(first)
        let second = logged.appending(StorageSamples.stroke()), written = logged.applying(second)
        let images = StoreRecorder<(step: SaveStep, copy: URL)>()
        let store = NotebookStore(root: root) { step in
            let copy = place.appending(path: "image-\(UUID().uuidString)", directoryHint: .isDirectory)
            guard (try? FileManager.default.copyItem(at: root, to: copy)) != nil else { return }
            images.add((step, copy))
        }
        let info = try await add([page], to: store)
        let session = try await store.open(info.id)
        session.record(first, page: logged)
        try await session.flush()
        session.write(written)
        try await session.flush()

        XCTAssertEqual(images.all.map(\.step), SaveStep.allCases)
        for (step, copy) in images.all {
            let read = try await NotebookStore(root: copy).open(info.id).page(page.id)
            switch step {
            case .logged, .temporaryWritten, .temporarySynced, .verified: XCTAssertEqual(read, logged, "\(step)")
            case .renamed, .folderSynced, .logRemoved: XCTAssertEqual(read, written, "\(step)")
            }
        }
    }

    func testStaleLogIsIgnored() throws {
        let folder = NotebookFolder(url: place.appending(path: "a", directoryHint: .isDirectory))
        try folder.create()
        let page = StorageSamples.page()
        let revision = try folder.save(page).revision
        let edit = page.appending(StorageSamples.stroke())
        let log = try PageCodec.logStart(revision: revision) + PageCodec.encode(edit)
        try Data(log).write(to: folder.logFile(page.id))
        XCTAssertEqual(try folder.load(page.id).page, page.applying(edit))
        try folder.save(page)
        XCTAssertEqual(try folder.load(page.id).page, page)
        XCTAssertFalse(try folder.load(page.id).isLogDamaged)
    }

    func testWritingGoesOnAfterATornLog() async throws {
        let store = NotebookStore(root: root)
        let page = StorageSamples.page(strokes: 100)
        let info = try await add([page], to: store)
        let folder = files.notebook(info.id)
        let first = page.appending(StorageSamples.stroke()), one = page.applying(first)
        let revision = try XCTUnwrap(folder.continuable(page.id)).revision
        let log = try PageCodec.logStart(revision: revision) + PageCodec.encode(first)
        try Data(log + [0x30, 0, 9]).write(to: folder.logFile(page.id))

        let session = try await store.open(info.id)
        XCTAssertEqual(try session.page(page.id), one)
        let second = one.appending(StorageSamples.stroke()), two = one.applying(second)
        session.record(second, page: two)
        try await session.flush()
        let crashed = try await reread(info.id, page.id)
        XCTAssertEqual(crashed, two)
    }

    func testFlushReportsAFailureAndTriesAgain() async throws {
        let store = NotebookStore(root: root)
        var page = StorageSamples.page()
        let info = try await add([page], to: store)
        let session = try await store.open(info.id)
        let pages = files.notebook(info.id).pages, aside = place.appending(path: "aside", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: pages, to: aside)
        let blocker = files.notebook(info.id).url.appending(path: "pages", directoryHint: .notDirectory)
        try Data("in the way".utf8).write(to: blocker)

        for _ in 0..<3 {
            let edit = page.appending(StorageSamples.stroke())
            page = page.applying(edit)
            session.record(edit, page: page)
            do {
                try await session.flush()
                XCTFail("nothing can have been saved")
            } catch {
                XCTAssertFalse(error.localizedDescription.isEmpty)
            }
            XCTAssertEqual(try session.page(page.id), page, "unsaved pages stay in memory")
        }
        try FileManager.default.removeItem(at: blocker)
        try FileManager.default.moveItem(at: aside, to: pages)
        try await session.flush()
        let crashed = try await reread(info.id, page.id)
        XCTAssertEqual(crashed, page)
    }

    // MARK: Assets

    func testAssetsAreStoredOnceAndLeaveWithTheirLastPage() async throws {
        let store = NotebookStore(root: root)
        let shared = StorageSamples.asset("shared"), single = StorageSamples.asset("single")
        let first = StorageSamples.page(items: [StorageSamples.image(shared), StorageSamples.image(single)])
        let second = StorageSamples.page(strokes: 0)
        let info = try await add([first, second], to: store)
        let folder = files.notebook(info.id)
        let session = try await store.open(info.id)
        let edit = second.appending(StorageSamples.image(shared))
        session.record(edit, page: second.applying(edit))
        XCTAssertEqual(try fileNames(folder.assets).count, 2)

        var outline = session.outline
        outline.pages.removeFirst()
        session.save(outline)
        session.erase([first.id])
        try await session.flush()
        XCTAssertEqual(try fileNames(folder.assets), [shared.id.rawValue.uuidString])

        // Something undone brings the picture back, though its file is gone.
        let undo = second.applying(edit).appending(StorageSamples.image(single))
        session.record(undo, page: second.applying(edit).applying(undo))
        try await session.flush()
        let read = try await reread(info.id, second.id)
        let bytes = read.items.compactMap { item -> Data? in
            if case .image(let image) = item.content { image.asset.data } else { nil }
        }
        XCTAssertEqual(bytes, [shared.data, single.data])
    }

    func testOpeningRemovesUnusedAssetsAndHalfWrittenFiles() async throws {
        let store = NotebookStore(root: root)
        let asset = StorageSamples.asset(), paper = StorageSamples.asset("paper")
        let page = StorageSamples.page(items: [StorageSamples.image(asset)],
                                       paper: Paper(template: PaperTemplate(kind: .imported, asset: paper)))
        let info = try await add([page], to: store)
        let folder = files.notebook(info.id)
        var session: (any NotebookSession)? = try await store.open(info.id)
        let edit = PageEdit(itemRemovals: [.init(index: 0, item: page.items[0])])
        session?.record(edit, page: page.applying(edit))
        session = nil
        try Data("half".utf8).write(to: folder.pages.appending(path: "\(UUID().uuidString).inkp.tmp"))
        session = try await store.open(info.id)
        XCTAssertEqual(try fileNames(folder.assets), [paper.id.rawValue.uuidString])
        let read = try session?.page(page.id)
        XCTAssertEqual(read?.paper.template.asset?.data, paper.data)
    }

    func testDeletedPagesKeepTheirAssets() async throws {
        let store = NotebookStore(root: root)
        let asset = StorageSamples.asset()
        let page = StorageSamples.page(items: [StorageSamples.image(asset)]), other = StorageSamples.page()
        let info = try await add([other, page], to: store)
        var session: (any NotebookSession)? = try await store.open(info.id)
        session?.save(NotebookOutline(pages: [PageInfo(other)], deleted: [.init(page: PageInfo(page), index: 1)]))
        session = nil
        session = try await store.open(info.id)
        XCTAssertEqual(try fileNames(files.notebook(info.id).assets), [asset.id.rawValue.uuidString])
    }

    // MARK: Copies

    func testDuplicateHasTheNewestChangesAndItsOwnLife() async throws {
        let store = NotebookStore(root: root)
        let page = StorageSamples.page(strokes: 100), gone = StorageSamples.page()
        let info = try await add([page, gone], to: store)
        let session = try await store.open(info.id)
        session.save(NotebookOutline(pages: [PageInfo(page)], deleted: [.init(page: PageInfo(gone), index: 1)]))
        let edit = page.appending(StorageSamples.stroke()), after = page.applying(edit)
        session.record(edit, page: after)
        let copy = NotebookInfo(title: "Copy")
        try await store.duplicate(info.id, as: copy)

        let twin = try await store.open(copy.id)
        XCTAssertEqual(twin.outline.pages.map(\.id), [page.id], "page links go on working")
        XCTAssertTrue(twin.outline.deleted.isEmpty)
        XCTAssertEqual(try twin.page(page.id), after)
        twin.write(gone)
        twin.erase([page.id])
        try await twin.flush()
        XCTAssertEqual(try session.page(page.id), after)
        let both = try await store.contents().library.notebooks.map(\.id)
        XCTAssertEqual(Set(both), [info.id, copy.id])
    }

    func testDeletingAnOpenNotebookIsFinal() async throws {
        let store = NotebookStore(root: root)
        let page = StorageSamples.page()
        let info = try await add([page], to: store)
        let session = try await store.open(info.id)
        session.write(page)
        try await store.deleteForever(info.id)
        session.write(page)
        session.save(NotebookOutline(pages: [PageInfo(page)]))
        try await session.flush()
        XCTAssertFalse(files.notebook(info.id).exists)
        XCTAssertFalse(try fileNames(root).contains { $0.hasPrefix(".") })
        do {
            _ = try await store.open(info.id)
            XCTFail("it is gone")
        } catch {
            XCTAssertEqual(error as? StorageError, .missingNotebook)
        }
    }

    func testSnapshotAndMerge() async throws {
        let store = NotebookStore(root: root)
        let folder = LibraryFolder(name: "Uni")
        try await store.save(folder)
        let page = StorageSamples.page(strokes: 100, items: [StorageSamples.image(StorageSamples.asset())])
        let changed = try await add([page], title: "Changed", to: store, folder: folder.id)
        let same = try await add([StorageSamples.page()], title: "Same", to: store)
        let session = try await store.open(changed.id)
        let edit = page.appending(StorageSamples.stroke()), backedUp = page.applying(edit)
        session.record(edit, page: backedUp)
        let backup = place.appending(path: "backup", directoryHint: .isDirectory)
        try await store.snapshot(to: backup)
        XCTAssertFalse(try fileNames(backup).contains("index.sqlite"))
        do {
            try await store.snapshot(to: backup)
            XCTFail("a snapshot never overwrites")
        } catch {}

        // Into an empty library.
        let fresh = NotebookStore(root: place.appending(path: "Fresh", directoryHint: .isDirectory))
        let all = try await fresh.merge(from: backup)
        XCTAssertEqual(all, MergeReport(notebooks: 2, folders: 1))
        let old = try await store.contents().library, new = try await fresh.contents().library
        XCTAssertEqual(new, old)
        let moved = try await fresh.open(changed.id).page(page.id)
        XCTAssertEqual(moved, backedUp)

        // Nothing changed since.
        let nothing = try await store.merge(from: backup)
        XCTAssertEqual(nothing, MergeReport())

        // The notebook of today stays, and the one from the backup is added once.
        let later = backedUp.appending(StorageSamples.stroke())
        session.record(later, page: backedUp.applying(later))
        let one = try await store.merge(from: backup), none = try await store.merge(from: backup)
        XCTAssertEqual(one, MergeReport(notebooks: 1))
        XCTAssertEqual(none, MergeReport())
        XCTAssertEqual(try session.page(page.id), backedUp.applying(later))
        let notebooks = try await store.contents().library.notebooks
        XCTAssertEqual(Set(notebooks.map(\.title)), ["Changed", "Same", "Changed (backup)"])
        let added = try XCTUnwrap(notebooks.first { $0.title == "Changed (backup)" })
        XCTAssertEqual(added.folder, folder.id)
        let restored = try await store.open(added.id).page(page.id)
        XCTAssertEqual(restored, backedUp)
        XCTAssertTrue(files.notebook(same.id).exists)
    }

    func testMergeNamesWhatItCannotRead() async throws {
        let store = NotebookStore(root: root)
        let info = try await add([StorageSamples.page()], title: "Bad", to: store)
        _ = try await add([StorageSamples.page()], title: "Good", to: store)
        let backup = place.appending(path: "backup", directoryHint: .isDirectory)
        try await store.snapshot(to: backup)
        try Data().write(to: LibraryFiles(root: backup).notebook(info.id).outline)
        let fresh = NotebookStore(root: place.appending(path: "Fresh", directoryHint: .isDirectory))
        let report = try await fresh.merge(from: backup)
        XCTAssertEqual(report, MergeReport(notebooks: 1, problems: ["Bad"]))
    }
}
