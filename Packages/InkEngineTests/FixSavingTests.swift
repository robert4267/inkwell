import CoreContracts
import CoreGraphics
import InkEngine
import UIKit
import XCTest
@testable import DocumentStore
@testable import UI

/// Windows that are closed or lose their notebook to another one.
@MainActor
final class FixSavingWindowTests: XCTestCase {
    private var root = URL.temporaryDirectory

    override func setUp() async throws {
        root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private func library() async -> LibraryModel {
        let library = LibraryModel(store: NotebookStore(root: root))
        await library.load()
        return library
    }

    private func addNotebook(to library: LibraryModel) -> NotebookID {
        library.createNotebook(title: "Notes", cover: nil, in: nil, pages: [EditorDocument.firstPage])
    }

    private func texts(_ page: PageDocument) -> [String] {
        page.items.compactMap { if case .text(let box) = $0.content { box.text } else { nil } }
    }

    /// Lets go of the window, as iPadOS does when the user closes it.
    private func close(_ window: inout AppWindow?) async throws {
        weak var gone = window
        window = nil
        // Tasks that the window started may hold it for a moment.
        for _ in 0..<100 where gone != nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(gone, "the window goes away")
    }

    func testTypingIsThereAfterItsWindowWasClosed() async throws {
        let library = await self.library()
        let id = addNotebook(to: library)
        var window: AppWindow? = AppWindow(library: library)
        await window?.open(id)
        let empty = PageItem(frame: CGRect(x: 50, y: 50, width: 200, height: 40), content: .text(TextBox(text: "")))
        window?.editor?.insert(empty, editsText: true)
        window?.editor?.keepDraft(empty.with(content: .text(TextBox(text: "Milk"))))
        window?.editor?.keepDraftNow()
        try await close(&window)

        let other = AppWindow(library: library)
        await other.open(id)
        let editor = try XCTUnwrap(other.editor)
        XCTAssertEqual(texts(editor.page), ["Milk"])
        editor.inkInput(didFinish: StorageSamples.stroke())
        await library.flush()
        let page = editor.page.id
        let saved = try await NotebookStore(root: root).open(id).page(page)
        XCTAssertEqual(texts(saved), ["Milk"], "writing on does not take it away")
        XCTAssertEqual(saved.strokes.count, 1)
    }

    func testANotebookIsLetGoWithItsWindow() async throws {
        let library = await self.library()
        let id = addNotebook(to: library)
        var window: AppWindow? = AppWindow(library: library)
        await window?.open(id)
        weak var document = window?.editor?.document
        XCTAssertNotNil(document)
        try await close(&window)
        await library.flush()
        for _ in 0..<100 where document != nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(document)
    }

    /// Undo in the second window used steps from an earlier visit to the page, and the app stopped.
    func testUndoAfterMovingToAnotherWindow() async throws {
        let library = await self.library()
        let id = addNotebook(to: library)
        let first = AppWindow(library: library), second = AppWindow(library: library)
        await first.open(id)
        let editor = try XCTUnwrap(first.editor)
        editor.inkInput(didFinish: StorageSamples.stroke())
        editor.addPage()
        editor.goToPage(0)
        editor.undo()
        XCTAssertTrue(editor.page.strokes.isEmpty)

        await second.open(id)
        XCTAssertNil(first.editor)
        let next = try XCTUnwrap(second.editor)
        XCTAssertFalse(next.canUndo)
        XCTAssertTrue(next.canRedo)
        next.undo()
        XCTAssertTrue(next.page.strokes.isEmpty)
        next.redo()
        XCTAssertEqual(next.page.strokes.count, 1)
    }

    func testStepsThatDoNotFitAreDropped() throws {
        let page = EditorDocument.firstPage
        let document = EditorDocument.temporary(title: "Notes", pages: [page])
        var stale = UndoStack()
        stale.record(page.appending(StorageSamples.stroke()))
        document.history[page.id] = stale
        let editor = try EditorModel(document: document)
        XCTAssertTrue(editor.canUndo)
        editor.undo()
        XCTAssertEqual(editor.page, page)
        XCTAssertFalse(editor.canUndo)
        XCTAssertFalse(editor.canRedo)
        XCTAssertEqual(editor.media.problem, MediaSession.undoLost)
    }

    /// Turning is no step of its own, and the steps before it turn along.
    func testUndoAfterTurningAPage() throws {
        let editor = try EditorModel(document: .temporary(title: "Notes"))
        editor.inkInput(didFinish: StorageSamples.stroke())
        let before = editor.page
        editor.turnPages([before.id])
        let turned = editor.page
        XCTAssertNotEqual(turned.size, before.size)
        editor.undo()
        XCTAssertTrue(editor.page.strokes.isEmpty, "the stroke is the step before the turn")
        editor.redo()
        let expected = turned
        XCTAssertEqual(editor.page.size, turned.size)
        XCTAssertEqual(editor.page.strokes.map(\.id), expected.strokes.map(\.id))
        for (stroke, other) in zip(editor.page.strokes, expected.strokes) {
            XCTAssertEqual(stroke.points[0].x, other.points[0].x, accuracy: 0.01)
            XCTAssertEqual(stroke.points[0].y, other.points[0].y, accuracy: 0.01)
        }
    }

    func testAProblemShowsAboveASheet() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let root = UIViewController(), sheet = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        root.present(sheet, animated: false)
        let view = ProblemAlertView()
        root.view.addSubview(view)
        view.problem = "No space left."
        for _ in 0..<100 where sheet.presentedViewController == nil { try await Task.sleep(for: .milliseconds(50)) }
        let alert = try XCTUnwrap(sheet.presentedViewController as? UIAlertController)
        XCTAssertEqual(alert.message, "No space left.")
        view.problem = nil
        for _ in 0..<100 where sheet.presentedViewController != nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(sheet.presentedViewController)
        XCTAssertNotNil(root.presentedViewController, "the sheet stays")
    }

    // MARK: Stickers

    func testOneBadStickerDoesNotTakeTheOthersAlong() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appending(path: "stickers.json")
        let good = try XCTUnwrap(Sticker(items: [PageItem(frame: CGRect(x: 0, y: 0, width: 40, height: 30),
                                                          content: .shape(ShapeItem(kind: .diamond)))]))
        let mine = StickerCollection(name: "Mine", stickers: [good])
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode([mine])) as? [[String: Any]])
        let stickers = try XCTUnwrap(saved[0]["stickers"] as? [Any])
        saved[0]["stickers"] = [["id": "nonsense"]] + stickers
        let damaged = try JSONSerialization.data(withJSONObject: saved)
        try damaged.write(to: file)

        let library = StickerLibrary(file: file)
        XCTAssertEqual(library.collections, [mine])
        XCTAssertNotNil(library.damage)
        await library.finishSaving()
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))
        let kept = try XCTUnwrap(names.first { $0.contains("damaged") })
        XCTAssertEqual(try Data(contentsOf: root.appending(path: kept)), damaged)

        let again = StickerLibrary(file: file)
        XCTAssertEqual(again.collections, [mine])
        XCTAssertNil(again.damage, "it is said once")
    }
}

/// Files of a notebook that do not fit together any more, and a full iPad.
final class FixSavingStoreTests: XCTestCase {
    private let place = FileManager.default.temporaryDirectory.appending(path: "fix-\(UUID().uuidString)",
                                                                         directoryHint: .isDirectory)
    private var root: URL { place.appending(path: "Library", directoryHint: .isDirectory) }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: place) }

    private func add(_ pages: [PageDocument]) async throws -> (info: NotebookInfo, folder: NotebookFolder) {
        let info = NotebookInfo(title: "Notes")
        try await NotebookStore(root: root).create(info, pages: pages)
        return (info, LibraryFiles(root: root).notebook(info.id))
    }

    func testAWrittenPageMissingFromTheListIsFound() async throws {
        let first = StorageSamples.page(), lost = StorageSamples.page(), blank = StorageSamples.page(strokes: 0)
        let (info, folder) = try await add([first])
        try folder.save(lost)
        try folder.save(blank)
        let unreadable = PageID(), damage = Data("not a page".utf8)
        try damage.write(to: folder.pageFile(unreadable))

        let session = try await NotebookStore(root: root).open(info.id)
        XCTAssertEqual(session.outline.pages.map(\.id), [first.id])
        XCTAssertEqual(session.outline.deleted.map(\.id), [lost.id])
        XCTAssertEqual(try session.page(lost.id), lost)
        XCTAssertFalse(SafeFile.exists(folder.pageFile(blank.id)))
        XCTAssertEqual(try Data(contentsOf: folder.pageFile(unreadable)), damage, "it may still hold something")
        XCTAssertEqual(try folder.readOutline().deleted.map(\.id), [lost.id])
    }

    func testADamagedListOfPagesIsMadeAnew() async throws {
        let pages = (0..<3).map { _ in StorageSamples.page() }
        let (info, folder) = try await add(pages)
        let damage = Data("{".utf8)
        try damage.write(to: folder.outline)
        let store = NotebookStore(root: root)
        let session = try await store.open(info.id)
        XCTAssertEqual(Set(session.outline.pages.map(\.id)), Set(pages.map(\.id)))
        for page in pages { XCTAssertEqual(try session.page(page.id), page) }
        let isRebuilt = await store.takeRebuilt(info.id), isStillRebuilt = await store.takeRebuilt(info.id)
        XCTAssertTrue(isRebuilt)
        XCTAssertFalse(isStillRebuilt, "the user is told once")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.url.path(percentEncoded: false))
        let kept = try XCTUnwrap(names.first { $0.hasSuffix(".damaged") })
        XCTAssertEqual(try Data(contentsOf: folder.url.appending(path: kept)), damage)
    }

    func testANotebookWithoutItsListOfPagesIsStillThere() async throws {
        let (info, folder) = try await add([StorageSamples.page()])
        try SafeFile.remove(folder.outline)
        let store = NotebookStore(root: root)
        let read = try await store.contents()
        XCTAssertEqual(read.library.notebooks.map(\.id), [info.id])
        XCTAssertEqual(read.problems, [])
        let count = try await store.open(info.id).outline.pages.count
        XCTAssertEqual(count, 1)
    }

    func testNoBackupWhenTheIPadIsNearlyFull() async throws {
        _ = try await add([StorageSamples.page()])
        let suite = "FixSaving-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let backups = place.appending(path: "Backups", directoryHint: .isDirectory)
        func backup(free: Int64) throws -> LibraryBackup {
            LibraryBackup(store: NotebookStore(root: root), backups: backups,
                          defaults: try XCTUnwrap(UserDefaults(suiteName: suite)),
                          temporary: place.appending(path: "Temporary", directoryHint: .isDirectory), freeSpace: { free })
        }
        func files() -> [String] {
            (try? FileManager.default.contentsOfDirectory(atPath: backups.path(percentEncoded: false))) ?? []
        }
        let full = try backup(free: 1_000_000)
        try await full.backUpIfDue(now: Date())
        XCTAssertEqual(files(), [])
        var status = await full.status()
        XCTAssertEqual(status.dailyProblem, BackupError.noRoom.localizedDescription)
        do {
            _ = try await full.makeBackup()
            XCTFail("there is no room")
        } catch {
            XCTAssertEqual(error as? BackupError, .noRoom)
        }

        let roomy = try backup(free: 10_000_000_000)
        try await roomy.backUpIfDue(now: Date())
        XCTAssertEqual(files().count, 1)
        status = await roomy.status()
        XCTAssertNil(status.dailyProblem)
        XCTAssertNil(defaults.string(forKey: "backup.problem"))
    }
}
