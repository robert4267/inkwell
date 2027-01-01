import CoreContracts
import CoreGraphics
import DocumentStore
@testable import InkEngine
@testable import UI
import UIKit
import XCTest

/// Short moves on the page, and what a drag may reuse.
@MainActor
final class MediaMotionTests: XCTestCase {
    private let size = CGSize(width: 595, height: 842)

    private func makeModel() throws -> EditorModel {
        let model = try EditorModel()
        model.layout(in: CGSize(width: 820, height: 1046))
        return model
    }

    private func note(rotation: CGFloat = 0) -> PageItem {
        PageItem(frame: CGRect(x: 100, y: 200, width: 130, height: 104), rotation: rotation,
                 content: .stickyNote(StickyNote(color: .white)))
    }

    private func line(from start: CGPoint, to end: CGPoint, tool: InkTool) -> Stroke {
        Stroke(style: InkStyle(tool: tool, color: .black, width: 12), points: (0...10).map { i in
            let t = CGFloat(i) / 10
            return StrokePoint(x: Float(start.x + (end.x - start.x) * t), y: Float(start.y + (end.y - start.y) * t),
                               force: 0.5, altitude: 1, azimuth: 0, rollAngle: 0, timestamp: Double(i) / 60)
        })
    }

    func testANoteFoldsTowardsItsMarker() {
        for rotation in [CGFloat(0), 0.7] {
            let item = note(rotation: rotation)
            let corner = item.frame.origin.applying(item.rotationTransform)
            let folding = PageMotion.folding(item)
            XCTAssertEqual(corner.applying(folding).x, corner.x, accuracy: 0.001)
            XCTAssertEqual(corner.applying(folding).y, corner.y, accuracy: 0.001)
            let width = BackdropRenderer.markerFrame(ofNoteIn: item.frame).width
            XCTAssertEqual(hypot(folding.a, folding.b) * item.frame.width, width, accuracy: 0.001)
        }
    }

    func testFoldingANoteKeepsTheClosedPageBehindIt() throws {
        let model = try makeModel()
        model.insert(note())
        let open = model.page
        model.toggleCollapsed(try XCTUnwrap(model.singleItem))
        let closed = model.page
        let folds = try XCTUnwrap(model.media.motion)
        XCTAssertEqual(folds.page, closed)
        XCTAssertEqual(folds.still, closed)
        XCTAssertEqual(folds.picture.items, open.items)
        XCTAssertEqual(folds.to.opacity, 0)

        model.toggleCollapsed(try XCTUnwrap(model.singleItem))
        let opens = try XCTUnwrap(model.media.motion)
        XCTAssertNotEqual(opens.id, folds.id)
        XCTAssertEqual(opens.still, closed)
        XCTAssertEqual(opens.page, model.page)
        XCTAssertEqual(opens.to, PageMotion.Pose())
    }

    func testOnlyRevealingTapeFades() throws {
        let model = try makeModel()
        let tape = line(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 300, y: 100), tool: .tape)
        model.inkInput(didFinish: tape)
        let covered = model.page
        model.toggleTape(tape.id)
        XCTAssertTrue(TapeEditor.isRevealed(try XCTUnwrap(model.page.strokes.first)))
        XCTAssertEqual(try XCTUnwrap(model.media.motion).picture.strokes, covered.strokes)
        model.toggleTape(tape.id)
        XCTAssertNil(model.media.motion)
        XCTAssertEqual(model.page, covered)
    }

    func testAMotionEndsWhenThePageMovesOrChanges() throws {
        let old = PageDocument(size: size), new = PageDocument(id: old.id, size: size, items: [note()])
        let motion = try XCTUnwrap(PageMotion.placed(items: new.items, strokes: [], from: old, to: new))
        let view = PageMotionView(frame: CGRect(origin: .zero, size: size))
        view.play(motion, camera: .identity)
        view.check(page: new, camera: .identity)
        XCTAssertNotNil(view.playing)
        view.check(page: new, camera: PageTransform(zoom: 1, origin: CGPoint(x: 0, y: -5)))
        XCTAssertNil(view.playing)
        view.play(motion, camera: .identity)
        view.check(page: old, camera: .identity)
        XCTAssertNil(view.playing)
        XCTAssertTrue(view.isHidden)
    }

    func testWhichDragsReuseThePicture() {
        let shape = PageItem(frame: CGRect(x: 10, y: 10, width: 80, height: 40), content: .shape(ShapeItem(kind: .rectangle)))
        let image = PageItem(frame: CGRect(x: 10, y: 90, width: 80, height: 40),
                             content: .image(ImageItem(asset: PageAsset(kind: .image, data: Data()))))
        let page = PageDocument(size: size, items: [shape, image, note()])
        func reuses(_ index: Int, _ transform: CGAffineTransform) -> Bool {
            let item = page.items[index]
            return SelectionPreview(PageSelection(strokes: [], items: [item.id], bounds: item.bounds), in: page)
                .reusesPicture(for: transform)
        }
        let move = CGAffineTransform(translationX: 5, y: 9), turn = CGAffineTransform(rotationAngle: 0.4)
        let growth = CGAffineTransform(scaleX: 1.2, y: 1.2)
        XCTAssertEqual([move, turn, growth].map { reuses(0, $0) }, [true, true, false])
        XCTAssertEqual([move, turn, growth].map { reuses(1, $0) }, [true, true, true])
        // Its shadow falls down the page, however the note is turned.
        XCTAssertEqual([move, turn, growth].map { reuses(2, $0) }, [true, false, false])
    }

    func testPicturesOfABatchFanOutAndEndUpSelected() throws {
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 40)).pngData { context in
            context.fill(CGRect(x: 0, y: 0, width: 60, height: 40))
        }
        let model = try makeModel()
        var batch = PlacedBatch(at: CGPoint(x: 200, y: 300), on: model.page.id)
        for _ in 0..<3 {
            batch.add(model.insert(PageAsset(kind: .image, data: picture), at: batch.place))
        }
        batch.add(nil)
        batch.finish(in: model)
        XCTAssertEqual(model.page.items.count, 3)
        XCTAssertEqual(model.page.items[2].frame.minX - model.page.items[0].frame.minX, 32, accuracy: 0.001)
        XCTAssertEqual(model.page.items[2].frame.minY - model.page.items[0].frame.minY, 32, accuracy: 0.001)
        XCTAssertEqual(model.selection?.items, model.page.items.map(\.id))

        model.clearSelection()
        batch.finish(in: model)
        XCTAssertNil(model.selection, "the user has moved on")
    }
}
