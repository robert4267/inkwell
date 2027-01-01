import CoreContracts
import SwiftUI
@testable import UI
import XCTest

/// Dragging several pages, working on many pages, and the pictures of pages.
@MainActor
final class FixPagesTests: XCTestCase {
    private func makeModel(_ count: Int) throws -> EditorModel {
        let pages = (0..<count).map { _ in PageDocument(size: CGSize(width: 400, height: 600)) }
        let model = try EditorModel(document: .temporary(title: "Biology", pages: pages))
        model.layout(in: CGSize(width: 820, height: 1046))
        return model
    }

    private func ids(_ model: EditorModel) -> [PageID] { model.document.pages.map(\.id) }

    private func finishes(_ manager: PageManager) async throws {
        for _ in 0..<1000 where manager.progress != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(manager.progress, "the work comes to an end")
    }

    // MARK: Dragging

    func testDraggedPagesAsText() {
        let pages = [PageID(), PageID()]
        let text = PageDrag.text(for: pages)
        XCTAssertTrue(text.hasPrefix("inkwell-page:"), "the canvas refuses text that starts like this")
        XCTAssertEqual(PageDrag.pages(in: text), pages)
        XCTAssertTrue(PageDrag.pages(in: pages[0].rawValue.uuidString).isEmpty, "other text moves nothing")
        XCTAssertTrue(PageDrag.pages(in: "inkwell-page:milk").isEmpty)
    }

    func testOnePageTakesThePlaceOfAnother() throws {
        let model = try makeModel(4)
        let p = ids(model)
        XCTAssertTrue(model.movePages([p[0]], onto: p[2]))
        XCTAssertEqual(ids(model), [p[1], p[2], p[0], p[3]])
        XCTAssertEqual(model.document.currentPageID, p[0], "the page on screen stays on screen")
        XCTAssertTrue(model.movePages([p[3]], onto: p[1]))
        XCTAssertEqual(ids(model), [p[3], p[1], p[2], p[0]])
    }

    func testSeveralPagesMoveTogether() throws {
        let model = try makeModel(6)
        let p = ids(model)
        XCTAssertTrue(model.movePages([p[0], p[2]], onto: p[4]))
        XCTAssertEqual(ids(model), [p[1], p[3], p[4], p[0], p[2], p[5]])
        XCTAssertTrue(model.movePages([p[2], p[5]], onto: p[3]))
        XCTAssertEqual(ids(model), [p[1], p[2], p[5], p[3], p[4], p[0]])
        let before = ids(model)
        XCTAssertFalse(model.movePages([p[1], p[2]], onto: p[2]), "not onto one of themselves")
        XCTAssertFalse(model.movePages([PageID()], onto: p[2]), "not from another notebook")
        XCTAssertEqual(ids(model), before)
    }

    // MARK: Many pages

    func testTurningManyPages() async throws {
        let model = try makeModel(30), manager = PageManager()
        let all = Set(ids(model))
        manager.turn(all, in: model)
        XCTAssertEqual(manager.progress?.text, "Turning pages: 0 of 30")
        manager.turn(all, in: model)
        try await finishes(manager)
        XCTAssertTrue(model.document.pages.allSatisfy { $0.size == CGSize(width: 600, height: 400) }, "turned once")
        XCTAssertEqual(model.page.size, CGSize(width: 600, height: 400))
        XCTAssertTrue(all.allSatisfy { manager.turns[$0] == 1 })
    }

    func testDuplicatingAndCopyingManyPages() async throws {
        let model = try makeModel(12), manager = PageManager()
        let before = ids(model)
        manager.duplicate(Set(before), in: model)
        try await finishes(manager)
        XCTAssertEqual(ids(model).count, 24)
        XCTAssertEqual(ids(model).enumerated().filter { $0.offset.isMultiple(of: 2) }.map(\.element), before,
                       "each copy is right behind its page")
        let outcome = await manager.send(Set(before), to: .end, moving: false, in: model, library: nil)
        XCTAssertEqual(outcome, .done)
        XCTAssertEqual(Set(ids(model)).count, 36)
    }

    // MARK: Pictures

    func testAPictureIsKeptUntilThePageChanges() async throws {
        let model = try makeModel(2)
        let id = ids(model)[1]
        let first = await model.thumbnail(of: id, maxPixels: 100)
        let second = await model.thumbnail(of: id, maxPixels: 100)
        XCTAssertNotNil(first)
        XCTAssertTrue(first === second, "nothing is drawn again")
        model.turnPages([id])
        let third = await model.thumbnail(of: id, maxPixels: 100)
        XCTAssertFalse(first === third)
        XCTAssertGreaterThan(try XCTUnwrap(third).size.width, try XCTUnwrap(third).size.height)
    }

    func testOnlyTheOldestPicturesGo() {
        var pictures = PagePictures()
        let pages = (0..<81).map { _ in PageID() }
        for page in pages.prefix(80) { pictures.keep(UIImage(), of: page, revision: 0, pixels: 400) }
        XCTAssertNotNil(pictures.image(of: pages[0], revision: 0, pixels: 400))
        pictures.keep(UIImage(), of: pages[80], revision: 0, pixels: 400)
        XCTAssertNotNil(pictures.image(of: pages[0], revision: 0, pixels: 400), "used a moment ago")
        XCTAssertNil(pictures.image(of: pages[1], revision: 0, pixels: 400), "the oldest one")
        XCTAssertNil(pictures.image(of: pages[2], revision: 1, pixels: 400), "the page has changed")
        XCTAssertNil(pictures.image(of: pages[2], revision: 0, pixels: 800), "too small")
    }

    // MARK: Paper

    func testChangingOtherPaperKeepsThePageOfAPDF() {
        let asset = PageAsset(kind: .pdf, data: Data())
        let paper = Paper(template: PaperTemplate(kind: .imported, asset: asset, assetPage: 3))
        XCTAssertEqual(TemplateChoice(paper: paper, size: CGSize(width: 400, height: 600)).paper.template.assetPage, 3)
    }
}
