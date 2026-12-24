import CoreContracts
@testable import InkEngine
import SwiftUI
@testable import UI
import XCTest

/// Selecting, turning, moving and deleting pages.
@MainActor
final class PageManagerTests: XCTestCase {
    private func line(_ x: Float, _ y: Float, to endX: Float, _ endY: Float) -> Stroke {
        Stroke(style: InkStyle(tool: .ballPen, color: .black, width: 2), points: (0...10).map { i in
            let t = Float(i) / 10
            return StrokePoint(x: x + (endX - x) * t, y: y + (endY - y) * t, force: 0.5, altitude: 1,
                               azimuth: 0.4, rollAngle: 0.2, timestamp: Double(i) / 60)
        })
    }

    /// The page at index i has i + 1 strokes, so that copies can be told apart.
    private func pages(_ count: Int) -> [PageDocument] {
        (0..<count).map { i in
            PageDocument(size: CGSize(width: 400, height: 600),
                         strokes: (0...i).map { line(20, Float($0) * 20 + 20, to: 380, Float($0) * 20 + 30) })
        }
    }

    private func makeModel(_ count: Int = 5) throws -> EditorModel {
        let model = try EditorModel(document: .temporary(title: "Biology", pages: pages(count)))
        model.layout(in: CGSize(width: 820, height: 1046))
        return model
    }

    private func ids(_ model: EditorModel) -> [PageID] { model.document.pages.map(\.id) }

    private func strokeCounts(_ document: EditorDocument) throws -> [Int] {
        try document.pages.map { try document.session.page($0.id).strokes.count }
    }

    // MARK: Selecting

    func testTicks() {
        let all = (0..<4).map { _ in PageID() }
        var ticks = PageTicks()
        XCTAssertEqual(ticks.title, "Select pages")
        XCTAssertFalse(ticks.hasAll(of: []))
        ticks.toggle(all[1])
        ticks.toggle(all[2])
        ticks.toggle(all[1])
        XCTAssertEqual(ticks.ids, [all[2]])
        XCTAssertEqual(ticks.title, "1 selected")
        ticks.toggleAll(of: all)
        XCTAssertTrue(ticks.hasAll(of: all))
        ticks.keep([all[0], all[3]])
        XCTAssertEqual(ticks.ids, [all[0], all[3]])
        ticks.toggleAll(of: [all[0], all[3]])
        XCTAssertTrue(ticks.ids.isEmpty)
    }

    func testSelectingEndsAfterDeletingButNotAfterTurning() throws {
        let model = try makeModel(), manager = PageManager()
        manager.toggle(ids(model)[0])
        XCTAssertNil(manager.ticks, "a tap ticks nothing before selecting starts")
        let chosen = Set(ids(model)[1...2])
        manager.startSelecting(with: ids(model)[1])
        manager.toggle(ids(model)[2])
        manager.turn(chosen, in: model)
        XCTAssertEqual(manager.ticks?.ids, chosen)
        manager.delete(chosen, in: model)
        XCTAssertNil(manager.ticks)
    }

    // MARK: Deleting

    func testAPageAlwaysStays() async throws {
        let model = try makeModel(3), manager = PageManager()
        let before = ids(model)
        manager.delete(Set(before), in: model)
        XCTAssertEqual(ids(model), before)
        XCTAssertNil(manager.notice(in: model.document))
        let outcome = await manager.send(Set(before), to: .end, moving: true, in: model, library: nil)
        XCTAssertEqual(outcome, .cancelled)
        XCTAssertEqual(ids(model), before)
    }

    func testRecoveredPagesReturnToTheirPlace() throws {
        let model = try makeModel()
        let before = ids(model)
        model.goToPage(3)
        model.deletePages([before[1], before[2], before[4]])
        XCTAssertEqual(ids(model), [before[0], before[3]])
        XCTAssertEqual(model.document.deleted.map(\.index), [1, 2, 4])
        model.recoverPages([before[1], before[2], before[4]])
        XCTAssertEqual(ids(model), before)
        XCTAssertTrue(model.document.deleted.isEmpty)
        XCTAssertEqual(model.document.currentPageID, before[3])
        XCTAssertEqual(try strokeCounts(model.document), [1, 2, 3, 4, 5])
    }

    func testUndoingADeletionBringsEverythingBack() throws {
        let model = try makeModel(), manager = PageManager()
        let before = ids(model)
        model.goToPage(2)
        model.document.toggleBookmark(before[2])
        manager.delete([before[2], before[3]], in: model)
        XCTAssertEqual(ids(model), [before[0], before[1], before[4]])
        XCTAssertNotNil(manager.notice(in: model.document)?.deletion)
        manager.undoDeletion(in: model)
        XCTAssertEqual(ids(model), before)
        XCTAssertEqual(model.document.bookmarks, [before[2]])
        XCTAssertEqual(model.page.id, before[2])
        XCTAssertNil(manager.notice(in: model.document))
    }

    // MARK: Copying and moving

    func testMovingWithinTheNotebook() async throws {
        let model = try makeModel(), manager = PageManager()
        let p = ids(model)
        model.goToPage(2)
        var outcome = await manager.send([p[0], p[4]], to: .afterCurrent, moving: true, in: model, library: nil)
        XCTAssertEqual(outcome, .done)
        XCTAssertEqual(ids(model), [p[1], p[2], p[0], p[4], p[3]])
        XCTAssertEqual(model.document.currentPageID, p[2])
        outcome = await manager.send([p[1], p[2]], to: .end, moving: true, in: model, library: nil)
        XCTAssertEqual(outcome, .done)
        XCTAssertEqual(ids(model), [p[0], p[4], p[3], p[1], p[2]])
        XCTAssertEqual(model.document.currentPageID, p[2])
        // The current page is one of them: the others line up behind it.
        outcome = await manager.send([p[2], p[0], p[3]], to: .afterCurrent, moving: true, in: model, library: nil)
        XCTAssertEqual(outcome, .done)
        XCTAssertEqual(ids(model), [p[4], p[1], p[2], p[0], p[3]])
    }

    func testCopyingAndDuplicatingWithinTheNotebook() async throws {
        let model = try makeModel(3), manager = PageManager()
        let p = ids(model)
        let outcome = await manager.send([p[1], p[2]], to: .afterCurrent, moving: false, in: model, library: nil)
        XCTAssertEqual(outcome, .done)
        XCTAssertEqual(try strokeCounts(model.document), [1, 2, 3, 2, 3])
        XCTAssertEqual(Set(ids(model)).count, 5)
        XCTAssertEqual(model.document.currentPageID, p[0])
        manager.duplicate([p[1], p[2]], in: model)
        XCTAssertEqual(try strokeCounts(model.document), [1, 2, 3, 2, 2, 3, 3])
    }

    func testMovingToAnotherNotebook() async throws {
        let library = LibraryModel(store: MemoryLibrary())
        let target = library.createNotebook(title: "Chemistry", cover: nil, in: nil, pages: pages(1))
        let model = try makeModel(), manager = PageManager()
        let p = ids(model)
        manager.startSelecting(with: p[1])
        manager.toggle(p[3])
        let outcome = await manager.send([p[1], p[3]], to: .notebook(target), moving: true, in: model, library: library)
        XCTAssertEqual(outcome, .done)
        XCTAssertNil(manager.ticks)
        XCTAssertEqual(ids(model), [p[0], p[2], p[4]])
        XCTAssertEqual(model.document.deleted.map(\.id), [p[1], p[3]], "they can still be recovered")
        let opened = await library.document(for: target)
        XCTAssertEqual(try strokeCounts(try XCTUnwrap(opened)), [1, 2, 4])
        XCTAssertEqual(manager.notice(in: model.document)?.text, "2 pages moved to \u{201C}Chemistry\u{201D}.")
    }

    func testPagesStayWhenTheOtherNotebookCannotTakeThem() async throws {
        let library = LibraryModel(store: MemoryLibrary())
        let model = try makeModel(), manager = PageManager()
        let before = ids(model)
        let outcome = await manager.send([before[0]], to: .notebook(NotebookID()), moving: true, in: model,
                                         library: library)
        guard case .failed = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(ids(model), before)
        XCTAssertTrue(model.document.deleted.isEmpty)
    }

    func testOtherNotebooksOnOffer() {
        let library = LibraryModel(store: MemoryLibrary())
        let university = library.createFolder(name: "University", look: FolderLook(), in: nil)
        let year = library.createFolder(name: "Year 1", look: FolderLook(), in: university)
        let bin = library.createFolder(name: "Old", look: FolderLook(), in: nil)
        let open = library.createNotebook(title: "Biology", cover: nil, in: university, pages: pages(1))
        let maths = library.createNotebook(title: "Maths", cover: nil, in: year, pages: pages(1))
        let diary = library.createNotebook(title: "Diary", cover: nil, in: nil, pages: pages(1))
        let gone = library.createNotebook(title: "Gone", cover: nil, in: nil, pages: pages(1))
        library.createNotebook(title: "In the bin", cover: nil, in: bin, pages: pages(1))
        library.change(diary) { $0.isLocked = true }
        library.moveToTrash(folders: [bin], notebooks: [gone])

        let all = library.pageTargets(except: open, matching: "")
        XCTAssertEqual(Set(all.map(\.id)), [maths, diary])
        XCTAssertEqual(all.first { $0.id == maths }?.folder, "University \u{203A} Year 1")
        XCTAssertEqual(all.first { $0.id == diary }?.folder, "Documents")
        XCTAssertEqual(all.first { $0.id == diary }?.isLocked, true)
        XCTAssertEqual(library.pageTargets(except: open, matching: "univ mat").map(\.id), [maths])
        XCTAssertTrue(library.pageTargets(except: open, matching: "history").isEmpty)
    }

    // MARK: Turning

    private func turnablePage() -> PageDocument {
        PageDocument(size: CGSize(width: 595.28, height: 841.89),
                     paper: Paper(template: PaperTemplate(kind: .ruledMargin)),
                     items: [PageItem(frame: CGRect(x: 60, y: 90, width: 200, height: 50), rotation: 0.3,
                                      content: .text(TextBox(text: "Cells", style: TextStyle()))),
                             PageItem(frame: CGRect(x: 300, y: 500, width: 120, height: 80),
                                      content: .shape(ShapeItem(kind: .rectangle)))],
                     strokes: [line(4, 5, to: 590, 836), line(500, 30, to: 520, 300)])
    }

    func testTurningSwapsTheSidesAndKeepsInkOnThePaper() throws {
        let source = turnablePage()
        let model = try EditorModel(document: .temporary(title: "Biology", pages: [source]))
        let manager = PageManager()
        for turn in 1...3 {
            manager.turn([source.id], in: model)
            let page = model.page
            let isSideways = turn % 2 == 1
            XCTAssertEqual(page.size.width, isSideways ? source.size.height : source.size.width)
            XCTAssertEqual(page.size.height, isSideways ? source.size.width : source.size.height)
            XCTAssertEqual(page.paper.quarterTurns, turn)
            XCTAssertEqual(model.document.pages[0].size, page.size)
            let paper = CGRect(origin: .zero, size: page.size)
            for stroke in page.strokes {
                XCTAssertTrue(stroke.points.allSatisfy { paper.contains($0.location) }, "turn \(turn)")
            }
            for item in page.items {
                XCTAssertTrue(paper.contains(CGPoint(x: item.frame.midX, y: item.frame.midY)), "turn \(turn)")
            }
        }
        XCTAssertEqual(manager.turns[source.id], 3)
        // The top left corner ends up at the top right after one turn.
        let once = PageTurner.turned(source)
        let start = try XCTUnwrap(once.strokes[0].points.first).location
        XCTAssertEqual(start.x, 841.89 - 5, accuracy: 0.01)
        XCTAssertEqual(start.y, 4, accuracy: 0.01)
    }

    func testFourTurnsGiveTheSamePage() throws {
        let source = turnablePage()
        let model = try EditorModel(document: .temporary(title: "Biology", pages: [source]))
        for _ in 0..<4 { model.turnPages([source.id]) }
        let page = model.page
        XCTAssertEqual(page.id, source.id)
        XCTAssertEqual(page.size, source.size)
        XCTAssertEqual(page.paper, source.paper)
        XCTAssertEqual(page.strokes.map(\.id), source.strokes.map(\.id))
        for (new, old) in zip(page.strokes, source.strokes) {
            XCTAssertEqual(new.style, old.style)
            for (a, b) in zip(new.points, old.points) {
                XCTAssertEqual(a.location.x, b.location.x, accuracy: 0.01)
                XCTAssertEqual(a.location.y, b.location.y, accuracy: 0.01)
            }
        }
        XCTAssertEqual(page.items.map(\.id), source.items.map(\.id))
        for (new, old) in zip(page.items, source.items) {
            XCTAssertEqual(new.frame.minX, old.frame.minX, accuracy: 0.01)
            XCTAssertEqual(new.frame.minY, old.frame.minY, accuracy: 0.01)
            XCTAssertEqual(new.frame.width, old.frame.width, accuracy: 0.01)
            XCTAssertEqual(new.frame.height, old.frame.height, accuracy: 0.01)
            let extra = (new.rotation - old.rotation).remainder(dividingBy: 2 * .pi)
            XCTAssertEqual(extra, 0, accuracy: 0.0001)
        }
    }

    // MARK: Layout

    func testATurnedPicturePutsTheNewOneInExactlyItsPlace() {
        for page in [CGSize(width: 595, height: 842), CGSize(width: 900, height: 300), CGSize(width: 500, height: 500)] {
            let room = CGSize(width: 180, height: 255)
            let turned = PageGridLayout.fitted(CGSize(width: page.height, height: page.width), in: room)
            XCTAssertLessThanOrEqual(turned.width, room.width + 0.001)
            XCTAssertLessThanOrEqual(turned.height, room.height + 0.001)
            // The old picture lies there sideways, so its proportions must be those of the old page.
            XCTAssertEqual(turned.height / turned.width, page.width / page.height, accuracy: 0.0001)
        }
    }

    func testSlotsFitTheTallestPage() {
        func info(_ width: CGFloat, _ height: CGFloat) -> PageInfo {
            PageInfo(id: PageID(), size: CGSize(width: width, height: height), background: .black)
        }
        XCTAssertEqual(PageGridLayout.slotRatio(for: [info(400, 300), info(400, 560)]), 1.4, accuracy: 0.001)
        XCTAssertEqual(PageGridLayout.slotRatio(for: [info(400, 300)]), 0.75, accuracy: 0.001)
        XCTAssertEqual(PageGridLayout.slotRatio(for: [info(100, 900)]), 1.5)
        XCTAssertGreaterThan(PageGridLayout.slotRatio(for: []), 1)
    }

    func testTheActionBarFitsNarrowWindows() throws {
        let model = try makeModel()
        let choices: [Set<PageID>] = [Set(ids(model)), [ids(model)[0]], []]
        for chosen in choices {
            let host = UIHostingController(rootView: PageActionBar(model: model, manager: PageManager(), ids: chosen) { _ in })
            for width in [320, 375, 507, 820, 1366] as [CGFloat] {
                XCTAssertLessThanOrEqual(host.sizeThatFits(in: CGSize(width: width, height: 400)).width, width + 0.5)
            }
        }
    }

    private func scrollViews(in view: UIView) -> [UIScrollView] {
        view.subviews.reduce(into: (view as? UIScrollView).map { [$0] } ?? []) { $0 += scrollViews(in: $1) }
    }

    func testTheOverviewFitsEveryWidth() throws {
        let model = try makeModel(), manager = PageManager()
        manager.startSelecting(with: ids(model)[0])
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: PageOverview(model: model, manager: manager))
        // A child of fixed size, because the simulator's own screen may be smaller.
        let root = UIViewController()
        root.addChild(host)
        host.view.autoresizingMask = []
        root.view.addSubview(host.view)
        host.didMove(toParent: root)
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for width in [320, 375, 507, 678, 820, 1024, 1366] as [CGFloat] {
            host.view.frame = CGRect(x: 0, y: 0, width: width, height: 900)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
            let grids = scrollViews(in: host.view)
            XCTAssertFalse(grids.isEmpty, "\(width)")
            for grid in grids {
                XCTAssertLessThanOrEqual(grid.contentSize.width, width + 0.5, "\(width)")
                XCTAssertLessThanOrEqual(grid.convert(grid.bounds, to: host.view).maxX, width + 0.5, "\(width)")
            }
            let columns = CGFloat(PageGridLayout.columns(for: width))
            let room = width - 2 * PageGridLayout.padding - (columns - 1) * PageGridLayout.spacing
            XCTAssertGreaterThan(room / columns, 100, "\(width)")
        }
    }

    func testEverySymbolExists() {
        for icon in PageIcon.allCases { XCTAssertNotNil(UIImage(systemName: icon.rawValue), icon.rawValue) }
    }

    func testDatesInWords() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Amsterdam"))
        func date(_ day: Int, _ hour: Int) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour)))
        }
        let now = try date(24, 1)
        XCTAssertEqual(PageDateWords.deleted(try date(24, 0), now: now, calendar: calendar), "Deleted today")
        XCTAssertEqual(PageDateWords.deleted(try date(23, 23), now: now, calendar: calendar), "Deleted yesterday")
        XCTAssertEqual(PageDateWords.deleted(try date(20, 12), now: now, calendar: calendar), "Deleted 4 days ago")
        XCTAssertEqual(PageDateWords.deleted(try date(3, 12), now: now, calendar: calendar),
                       "Deleted on 3 December 2026")
    }
}
