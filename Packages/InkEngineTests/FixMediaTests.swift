import CoreContracts
import CoreGraphics
@testable import UI
import UIKit
import XCTest

/// Pictures that arrive late, drops, and copying to other apps.
@MainActor
final class FixMediaTests: XCTestCase {
    private func makeModel() throws -> EditorModel {
        let model = try EditorModel()
        model.layout(in: CGSize(width: 820, height: 1046))
        return model
    }

    private func picture() -> PageAsset {
        PageAsset(kind: .image, data: UIGraphicsImageRenderer(size: CGSize(width: 60, height: 40)).pngData { context in
            context.fill(CGRect(x: 0, y: 0, width: 60, height: 40))
        })
    }

    private func pdf(pages: Int) -> PageAsset {
        let sheet = CGRect(x: 0, y: 0, width: 200, height: 300)
        return PageAsset(kind: .pdf, data: UIGraphicsPDFRenderer(bounds: sheet).pdfData { context in
            for _ in 0..<pages {
                context.beginPage()
                context.fill(sheet.insetBy(dx: 20, dy: 20))
            }
        })
    }

    private func text(_ words: String) -> PageItem {
        PageItem(frame: CGRect(x: 50, y: 60, width: 120, height: 30), content: .text(TextBox(text: words)))
    }

    private func waitForProblem(in model: EditorModel) async throws {
        for _ in 0..<100 where model.media.problem == nil { try await Task.sleep(for: .milliseconds(50)) }
    }

    // MARK: Arriving

    /// What the camera does: one picture between a beginning and an end.
    func testAPhotoLandsOnThePage() throws {
        let model = try makeModel()
        model.beginPictures()
        model.addPicture(picture())
        model.endPictures()
        XCTAssertNil(model.media.problem)
        XCTAssertEqual(model.page.items.count, 1)
        XCTAssertEqual(model.selection?.items, model.page.items.map(\.id))
        XCTAssertNil(model.media.batch)
    }

    func testAPictureDoesNotLandOnAnotherPage() throws {
        let model = try makeModel()
        model.beginPictures()
        model.addPage()
        model.addPicture(picture())
        model.endPictures()
        XCTAssertNotNil(model.media.problem)
        XCTAssertTrue(model.page.items.isEmpty)
    }

    func testAPictureDoesNotLandOnAPageThatIsOnlyRead() throws {
        let model = try makeModel()
        model.beginPictures()
        model.send(.setReadOnly(true))
        model.addPicture(picture())
        XCTAssertNotNil(model.media.problem)
        XCTAssertTrue(model.page.items.isEmpty)
    }

    func testADropDoesNotLandOnAnotherPage() async throws {
        let model = try makeModel()
        MediaTransfer.insert([NSItemProvider(object: "words" as NSString)], into: model, at: CGPoint(x: 100, y: 100))
        model.addPage()
        try await waitForProblem(in: model)
        XCTAssertNotNil(model.media.problem)
        XCTAssertTrue(model.page.items.isEmpty)
    }

    func testAPageDroppedOnTheCanvasWritesNothing() async throws {
        let model = try makeModel()
        let dragged = MediaTransfer.pagePrefix + UUID().uuidString
        MediaTransfer.insert([NSItemProvider(object: dragged as NSString)], into: model, at: CGPoint(x: 100, y: 100))
        try await waitForProblem(in: model)
        XCTAssertEqual(model.media.problem, MediaSession.pagesStay)
        XCTAssertTrue(model.page.items.isEmpty)
    }

    func testOnlyALongPDFIsMentioned() throws {
        let model = try makeModel()
        model.beginPictures()
        model.addPicture(pdf(pages: 1))
        XCTAssertNil(model.media.problem)
        model.addPicture(pdf(pages: 3))
        XCTAssertEqual(model.media.problem, MediaSession.onlyFirstPage)
        XCTAssertEqual(model.page.items.count, 2)
    }

    func testTheSameStickerTwiceDoesNotCoverItself() throws {
        let model = try makeModel()
        let sticker = try XCTUnwrap(Sticker(items: [text("To do")]))
        model.insert(sticker)
        model.insert(sticker)
        XCTAssertEqual(model.page.items.count, 2)
        XCTAssertEqual(model.page.items[1].frame.minX - model.page.items[0].frame.minX, 16, accuracy: 0.001)
        XCTAssertEqual(model.page.items[1].frame.minY - model.page.items[0].frame.minY, 16, accuracy: 0.001)
    }

    // MARK: Copying

    func testCopiedTextIsReadyForOtherApps() throws {
        let model = try makeModel()
        model.insert(text("one"))
        model.copySelection()
        XCTAssertTrue(model.canPaste)
        XCTAssertEqual(UIPasteboard.general.string, "one", "other apps get the words")
        XCTAssertTrue(PageClipboard.shared.isNewest)
    }

    func testOtherAppsGetAPicture() async throws {
        let clipboard = PageClipboard()
        let copied = PageDocument(size: CGSize(width: 595, height: 842), items: [PageItem(
            frame: CGRect(x: 100, y: 100, width: 80, height: 40), content: .shape(ShapeItem(kind: .rectangle)))])
        clipboard.keep(copied)
        let isShared = await clipboard.sharePicture(of: copied)
        XCTAssertTrue(isShared)
        let image = try XCTUnwrap(UIPasteboard.general.image)
        XCTAssertEqual(image.size.width / image.size.height, 2, accuracy: 0.15)
        XCTAssertTrue(clipboard.isNewest, "Inkwell still pastes its own copy")
        UIPasteboard.general.string = "newer"
        XCTAssertFalse(clipboard.isNewest)
    }
}
