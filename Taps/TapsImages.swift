import UIKit
import XCTest

/// Pictures, cropping, the elements library and a notebook made from a picture.
/// The simulator brings its own sample photos. It has no camera.
final class TapsImages: TapCase {
    // MARK: Pictures

    func testPickPhotos() throws {
        startInNotebook()
        tap("Image")
        XCTAssertFalse(app.buttons["Take photo"].exists, "there is no camera here")
        XCTAssertFalse(app.buttons["Crop"].firstMatch.isEnabled, "nothing to crop yet")

        tap("Photos")
        cancelPicker()
        expect("a cancelled choice adds nothing") { $0.items == 0 && !$0.canUndo }

        tap("Photos")
        pickPhotos(2)
        expect("both pictures are there and selected", within: 20) {
            $0.kinds == ["image", "image"] && $0.selectedItems == 2
        }
        shoot("two-photos")
        tap("Undo")
        expect("undo takes one away") { $0.items == 1 }
        tap("Redo")
        expect("redo brings it back") { $0.items == 2 }

        tap("Files")
        cancelPicker()
        expect("a cancelled file adds nothing") { $0.items == 2 }

        restart()
        waitForEditor()
        expect("the pictures were saved") { $0.kinds == ["image", "image"] }
        shoot("photos-after-restart")
    }

    func testResizeTurnAndMenu() throws {
        startWithPhoto()
        let first = selectionFrame
        drag(from: CGPoint(x: first.maxX, y: first.maxY - Self.turnRoom), by: CGVector(dx: -120, dy: -80))
        waitForFrame("a corner makes it smaller") { $0.width < first.width - 40 && $0.height < first.height - 20 }

        let small = selectionFrame
        drag(from: CGPoint(x: small.maxX, y: small.minY + (small.height - Self.turnRoom) / 2), by: CGVector(dx: -90, dy: 0))
        waitForFrame("a side changes only the width") {
            $0.width < small.width - 50 && abs($0.height - small.height) < 4
        }

        let before = selectionFrame
        drag(from: CGPoint(x: before.midX, y: before.midY), by: CGVector(dx: 70, dy: 90))
        waitForFrame("it moves") { $0.midX > before.midX + 40 && $0.midY > before.midY + 50 }

        let upright = selectionFrame
        let middle = CGPoint(x: upright.midX, y: upright.minY + (upright.height - Self.turnRoom) / 2)
        drag(from: CGPoint(x: upright.midX, y: upright.maxY), by: CGVector(dx: 160, dy: middle.y - upright.maxY))
        waitForFrame("it lies on its side") {
            abs($0.width - upright.height) < 8 && abs($0.height - upright.width) < 8
        }
        shoot("turned")

        tap("Duplicate")
        expect("there are two") { $0.items == 2 && $0.selectedItems == 1 }
        tap("Cut")
        expect("one was cut") { $0.items == 1 && $0.selectedItems == 0 }
        tap("Undo")
        expect("and is back") { $0.items == 2 }
        tap("Undo")
        expect("the copy is gone") { $0.items == 1 }
        // The pointer of the image tool picks up what it touches.
        at(middle).tap()
        expect("a tap selects the picture") { $0.selectedItems == 1 }
        tap("Delete")
        expect("it was deleted") { $0.items == 0 }
    }

    func testPasteLargePicture() throws {
        defer { UIPasteboard.general.items = [] }
        let picture = Self.picture(CGSize(width: 6000, height: 1500))
        UIPasteboard.general.setData(try XCTUnwrap(picture.jpegData(compressionQuality: 0.7)),
                                     forPasteboardType: "public.jpeg")
        startInNotebook()
        tap("Image")
        tap("Paste")
        expect("a very large picture arrives", within: 20) { $0.kinds == ["image"] && $0.selectedItems == 1 }
        let page = try state
        XCTAssertLessThanOrEqual(Double(selectionFrame.width), page.pageFrame[2] * 0.6 + 4, "it takes at most 60% of the page")
        shoot("large-picture")
        restart()
        waitForEditor()
        expect("it was saved") { $0.kinds == ["image"] }
    }

    func testPasteBrokenPicture() throws {
        defer { UIPasteboard.general.items = [] }
        UIPasteboard.general.setData(Data("this is no picture".utf8), forPasteboardType: "public.png")
        startInNotebook()
        tap("Image")
        tap("Paste")
        expectProblem()
        expect("nothing was added") { $0.items == 0 && !$0.canUndo }
    }

    /// Only the beginning of a file arrived. Its size can be read, its pixels cannot.
    func testPasteHalfPicture() throws {
        defer { UIPasteboard.general.items = [] }
        let whole = try XCTUnwrap(Self.picture(CGSize(width: 800, height: 600)).pngData())
        UIPasteboard.general.setData(whole.prefix(120), forPasteboardType: "public.png")
        startInNotebook()
        tap("Image")
        tap("Paste")
        expectProblem()
        shoot("half-picture")
        expect("no invisible picture is on the page") { $0.items == 0 }
    }

    /// The paste button next to the picture sources knows at once what was copied here.
    func testCopyAndPasteInTheImageTool() throws {
        startWithPhoto()
        tap("Copy")
        tap("Paste")
        expect("the copy is there and selected") { $0.kinds == ["image", "image"] && $0.selectedItems == 1 }
        shoot("copied-picture")
    }

    func testSharePictureAndScreenshot() throws {
        startWithPhoto()
        openSelectionMore()
        tapInMenu("Share image")
        expectShareSheet()
        shoot("share-image")
        closeShareSheet()

        tap("Elements")
        insertSticker(1, from: "Labels")
        openSelectionMore()
        tapInMenu("Take screenshot")
        expectShareSheet()
        shoot("share-screenshot")
        closeShareSheet()
        expect("sharing changes nothing") { $0.items == 2 }
    }

    private var shareSheet: XCUIElement { app.descendants(matching: .any)["ActivityListView"].firstMatch }

    private func expectShareSheet(file: StaticString = #filePath, line: UInt = #line) {
        guard shareSheet.waitForExistence(timeout: 15) else {
            printScreen()
            return XCTFail("the share sheet does not open", file: file, line: line)
        }
    }

    private func closeShareSheet(file: StaticString = #filePath, line: UInt = #line) {
        at(CGPoint(x: 30, y: app.frame.maxY - 60)).tap()
        XCTAssertTrue(shareSheet.waitForNonExistence(timeout: 8), "the share sheet closes", file: file, line: line)
    }

    func testPastePDFWithSeveralPages() throws {
        defer { UIPasteboard.general.items = [] }
        let sheet = CGRect(x: 0, y: 0, width: 300, height: 400)
        let pdf = UIGraphicsPDFRenderer(bounds: sheet).pdfData { context in
            for _ in 0..<3 {
                context.beginPage()
                UIColor.systemTeal.setFill()
                context.fill(sheet.insetBy(dx: 40, dy: 40))
            }
        }
        UIPasteboard.general.setData(pdf, forPasteboardType: "com.adobe.pdf")
        startInNotebook()
        tap("Image")
        tap("Paste")
        let alert = app.alerts["First page added"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "the app says that the other pages are left out")
        shoot("first-page-only")
        if alert.exists { alert.buttons["OK"].tap() }
        expect("the first page is a picture") { $0.kinds == ["image"] }
    }

    // MARK: Cropping

    func testCropRectangle() throws {
        startWithPhoto()
        let whole = selectionFrame

        openCrop()
        shoot("crop")
        dragCropCorner(of: whole)
        tap("Cancel")
        waitForFrame("cancelling changes nothing") { Self.isClose($0, whole) }

        openCrop()
        dragCropCorner(of: whole)
        shoot("crop-dragged")
        tap("Done")
        waitForFrame("a quarter is left") {
            abs($0.width - whole.width / 2) < 12
                && abs($0.height - Self.turnRoom - (whole.height - Self.turnRoom) / 2) < 12
        }
        shoot("cropped")
        let cropped = selectionFrame

        openCrop()
        app.buttons["Freehand"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Freehand"].firstMatch.isSelected, "the shape was switched")
        tap("Done")
        waitForFrame("nothing was drawn, so the crop stays") { Self.isClose($0, cropped) }

        openCrop()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["Reset"].waitForExistence(timeout: 5), "cropping goes on after turning the iPad")
        shoot("crop-landscape")
        XCUIDevice.shared.orientation = .portrait
        tap("Reset")
        tap("Done")
        waitForFrame("the whole picture is back") { abs($0.width / $0.height - whole.width / whole.height) < 0.05
            && $0.width > cropped.width * 1.5 }
    }

    /// One straight line encloses nothing. It must not make the picture disappear.
    func testCropFreehandLine() throws {
        startWithPhoto()
        let whole = selectionFrame
        openCrop()
        app.buttons["Freehand"].firstMatch.tap()
        let place = cropPlace(of: whole)
        drag(from: CGPoint(x: place.minX + place.width * 0.2, y: place.minY + place.height * 0.2),
             by: CGVector(dx: place.width * 0.6, dy: place.height * 0.6))
        shoot("freehand-line")
        tap("Done")
        waitForFrame("the picture is still whole") { Self.isClose($0, whole) }
        shoot("after-freehand-line")
    }

    /// The bars stay in reach while cropping.
    func testLeaveCropInOddWays() throws {
        startWithPhoto()
        openCrop()
        tap("Read only")
        XCTAssertTrue(app.buttons["Reset"].waitForNonExistence(timeout: 4), "a page that is only read cannot be cropped")
        if app.buttons["Reset"].exists { tap("Cancel") }
        tap("Read only")
        tap("Undo")
        expect("the picture is gone") { $0.items == 0 }
        tap("Redo")
        expect("the picture is back") { $0.items == 1 }

        tap("Image")
        at(CGPoint(x: onPage(0.5, 0.5).screenPoint.x, y: app.frame.midY)).tap()
        expect("the picture is selected") { $0.selectedItems == 1 }
        openCrop()
        tap("Undo")
        expect("undo works while cropping") { $0.items == 0 }
        tap("Elements")
        insertSticker(1, from: "Check boxes")
        expect("a sticker is selected") { $0.items == 1 && $0.selectedItems == 1 }
        XCTAssertTrue(app.buttons["Duplicate"].waitForExistence(timeout: 4), "the menu next to the selection still appears")
        shoot("menu-after-crop")
    }

    // MARK: Elements

    func testEveryStarterSticker() throws {
        startInNotebook()
        tap("Elements")
        var count = 0
        for (group, size) in [("Labels", 5), ("Arrows", 5), ("Check boxes", 3)] {
            for number in 1...size {
                insertSticker(number, from: group)
                count += 1
                expect("\(group) \(number) is on the page and selected") { $0.items == count && $0.selectedItems == 1 }
            }
        }
        let kinds = try state.kinds
        XCTAssertEqual(kinds.filter { $0 == "text" }.count, 5)
        XCTAssertEqual(kinds.filter { $0 == "shape" }.count, 8)
        shoot("all-stickers")
        tap("Undo")
        expect("undo takes the last one away") { $0.items == count - 1 }
    }

    func testSameStickerTwiceShowsBoth() throws {
        startInNotebook()
        tap("Elements")
        insertSticker(1, from: "Labels")
        expect("one is there") { $0.items == 1 && $0.selectedItems == 1 }
        let first = selectionFrame
        insertSticker(1, from: "Labels")
        expect("two are there") { $0.items == 2 && $0.selectedItems == 1 }
        waitForFrame("the second lies beside the first") { $0.midX > first.midX + 8 && $0.midY > first.midY + 8 }
        shoot("two-stickers")
    }

    func testOwnCollection() throws {
        startInNotebook()
        tap("Elements")
        tap("New collection")
        tapAlert("Cancel")
        XCTAssertFalse(app.buttons["Mine"].exists)
        tap("New collection")
        typeInAlert("Mine")
        tapAlert("Create")
        tap("Mine")
        XCTAssertTrue(app.staticTexts["No stickers yet"].waitForExistence(timeout: 4))
        shoot("empty-collection")

        tap("Add sticker")
        XCTAssertFalse(app.buttons["From selection"].firstMatch.isEnabled, "nothing is selected")
        tap("From photos")
        pickPhotos(1)
        XCTAssertTrue(app.buttons["Sticker 1"].waitForExistence(timeout: 20), "the photo became a sticker")
        shoot("own-sticker")
        tap("Sticker 1")
        expect("it is on the page") { $0.kinds == ["image"] }

        tap("Mine")
        tap("Collection options")
        tap("Rename")
        typeInAlert(" too")
        tapAlert("Rename")
        closePopover()
        XCTAssertTrue(app.buttons["Mine too"].waitForExistence(timeout: 4), "it has the new name")

        restart()
        waitForEditor()
        tap("Elements")
        tap("Mine too")
        XCTAssertTrue(app.buttons["Sticker 1"].waitForExistence(timeout: 5), "the sticker was saved")
        app.buttons["Sticker 1"].firstMatch.press(forDuration: 1.2)
        tapInMenu("Delete")
        XCTAssertTrue(app.staticTexts["No stickers yet"].waitForExistence(timeout: 5), "the sticker is gone")

        tap("Collection options")
        tap("Delete collection")
        tapAlert("Cancel")
        tap("Collection options")
        tap("Delete collection")
        tapAlert("Delete")
        XCTAssertTrue(app.buttons["Mine too"].waitForNonExistence(timeout: 5), "the collection is gone")
        XCTAssertTrue(app.buttons["Labels"].exists, "the others stay")
        expect("the page keeps its picture") { $0.kinds == ["image"] }
    }

    func testStickerFromSelection() throws {
        startInNotebook()
        tap("Elements")
        insertSticker(1, from: "Check boxes")
        expect("it is selected") { $0.selectedItems == 1 }

        openSelectionMore()
        tapInMenu("Add to elements")
        tapInMenu("Check boxes")
        tap("Check boxes")
        XCTAssertTrue(app.buttons["Sticker 4"].waitForExistence(timeout: 5), "the selection was added to the group")
        tap("Add sticker")
        tap("From selection")
        XCTAssertTrue(app.buttons["Sticker 5"].waitForExistence(timeout: 5), "and once more from the group itself")
        shoot("from-selection")
        closePopover()

        // The way a user goes: choose something with the lasso, then open the elements.
        insertSticker(2, from: "Check boxes")
        tap("Lasso")
        expect("the lasso keeps the selection") { $0.selectedItems == 1 }
        tap("Elements")
        tap("Check boxes")
        tap("Add sticker")
        let button = app.buttons["From selection"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 4))
        XCTAssertTrue(button.isEnabled, "what was selected with the lasso can become a sticker")
        shoot("from-lasso")
    }

    // MARK: Library

    func testNotebookFromPicture() throws {
        startEmpty()
        tap("New")
        XCTAssertFalse(app.buttons["Take photo"].exists, "there is no camera here")
        tap("Image")
        cancelPicker()
        XCTAssertFalse(probe.exists, "a cancelled choice makes no notebook")
        tap("New")
        tap("Image")
        pickPhotos(1, adds: false)
        XCTAssertTrue(probe.waitForExistence(timeout: 20), "the notebook opens")
        expect("its page holds the picture") {
            $0.kinds == ["image"] && $0.pages == 1 && $0.tabs.count == 1 && $0.tabs[0].hasPrefix("Picture ")
        }
        shoot("picture-notebook")
        restart()
        waitForEditor()
        expect("it was saved") { $0.kinds == ["image"] }
    }

    // MARK: Helpers

    /// The turning handle sticks out this far below the picture.
    private static let turnRoom: CGFloat = 32

    private static func isClose(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.width - b.width) < 5 && abs(a.height - b.height) < 5 && abs(a.midX - b.midX) < 5
    }

    private static func picture(_ size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.systemOrange.setFill()
            context.fill(CGRect(x: size.width / 4, y: size.height / 4, width: size.width / 2, height: size.height / 2))
        }
    }

    private func startWithPhoto() {
        startInNotebook()
        tap("Image")
        tap("Photos")
        pickPhotos(1)
        expect("the picture is there and selected", within: 20) { $0.kinds == ["image"] && $0.selectedItems == 1 }
    }

    /// The system's photo picker. With `adds` it takes several and has a button to confirm.
    private func pickPhotos(_ count: Int, adds: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        let photos = app.images.matching(NSPredicate(
            format: "label BEGINSWITH 'Photo' OR identifier == 'PXGGridLayout-Info'"))
        guard photos.firstMatch.waitForExistence(timeout: 25) else {
            printScreen()
            return XCTFail("the picker shows no photos", file: file, line: line)
        }
        for i in 0..<count {
            photos.element(boundBy: i).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        if adds { tap("Add", file: file, line: line) }
    }

    private func cancelPicker(file: StaticString = #filePath, line: UInt = #line) {
        let cancel = app.buttons["Cancel"].firstMatch
        guard cancel.waitForExistence(timeout: 20) else {
            printScreen()
            return XCTFail("the picker cannot be cancelled", file: file, line: line)
        }
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 8), "the picker closes", file: file, line: line)
    }

    private func expectProblem(file: StaticString = #filePath, line: UInt = #line) {
        let alert = app.alerts["Could not add this"]
        guard alert.waitForExistence(timeout: 10) else {
            return XCTFail("the app says that the picture could not be read", file: file, line: line)
        }
        alert.buttons["OK"].tap()
    }

    // MARK: Places on screen

    private func at(_ point: CGPoint) -> XCUICoordinate {
        app.windows.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y))
    }

    private func drag(from start: CGPoint, by way: CGVector) {
        // Holding still at the end keeps the last position from being skipped.
        at(start).press(forDuration: 0.1, thenDragTo: at(CGPoint(x: start.x + way.dx, y: start.y + way.dy)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    /// Outline of the selection with its turning handle, in points of the screen.
    private var selectionFrame: CGRect {
        let element = app.descendants(matching: .any)["Selection"].firstMatch
        return element.waitForExistence(timeout: 5) ? element.frame : .zero
    }

    private func waitForFrame(_ what: String, file: StaticString = #filePath, line: UInt = #line,
                              _ condition: (CGRect) -> Bool) {
        let end = Date().addingTimeInterval(6)
        var frame = CGRect.zero
        repeat {
            frame = selectionFrame
            if frame.width > 0, condition(frame) { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        } while Date() < end
        XCTFail("\(what). The selection is at \(frame)", file: file, line: line)
    }

    private func openCrop() {
        tap("Crop")
        XCTAssertTrue(app.buttons["Reset"].waitForExistence(timeout: 5), "the crop view opens")
    }

    /// Where the crop view shows the picture, worked out as `CropEditor` does.
    private func cropPlace(of selection: CGRect) -> CGRect {
        let window = app.windows.firstMatch.frame
        let top = app.buttons["Reset"].firstMatch.frame.midY - 26 + 76
        let area = CGRect(x: 32, y: top, width: window.width - 64, height: window.height - 48 - top)
        let height = selection.height - Self.turnRoom
        guard selection.width > 0, height > 0 else { return area }
        let scale = min(area.width / selection.width, area.height / height)
        let size = CGSize(width: selection.width * scale, height: height * scale)
        return CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// Takes the top left corner to the middle, which leaves a quarter.
    private func dragCropCorner(of selection: CGRect) {
        let place = cropPlace(of: selection)
        drag(from: place.origin, by: CGVector(dx: place.width / 2, dy: place.height / 2))
    }

    // MARK: Menus and alerts

    private func insertSticker(_ number: Int, from group: String) {
        tap(group)
        tap("Sticker \(number)")
        XCTAssertTrue(app.buttons["Collection options"].waitForNonExistence(timeout: 4), "the stickers close")
    }

    private func closePopover() {
        at(CGPoint(x: 30, y: app.frame.maxY - 60)).tap()
        XCTAssertTrue(app.buttons["Collection options"].waitForNonExistence(timeout: 4), "the stickers close")
    }

    /// The one next to the selection. The bar at the top has a button of the same name.
    private func openSelectionMore(file: StaticString = #filePath, line: UInt = #line) {
        let neighbour = shown("Duplicate")
        guard neighbour.exists else {
            return XCTFail("the selection has no menu", file: file, line: line)
        }
        let row = neighbour.frame.midY
        guard let more = app.buttons.matching(identifier: "More for selection").allElementsBoundByIndex
            .first(where: { abs($0.frame.midY - row) < 10 }) else {
            return XCTFail("the selection menu has no \u{201C}More\u{201D}", file: file, line: line)
        }
        more.hit()
    }

    /// An entry of an open system menu, when something behind it has the same name.
    private func tapInMenu(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let entry = app.collectionViews.buttons[label].firstMatch
        guard entry.waitForExistence(timeout: 5) else {
            printScreen()
            return XCTFail("the menu has no \u{201C}\(label)\u{201D}", file: file, line: line)
        }
        entry.tap()
    }

    private func typeInAlert(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let field = app.alerts.textFields.firstMatch
        guard field.waitForExistence(timeout: 5) else {
            return XCTFail("the question has no text field", file: file, line: line)
        }
        field.typeText(text)
    }

    private func tapAlert(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.alerts.buttons[label].firstMatch
        guard button.waitForExistence(timeout: 5) else {
            return XCTFail("the question has no \u{201C}\(label)\u{201D}", file: file, line: line)
        }
        button.tap()
        XCTAssertTrue(button.waitForNonExistence(timeout: 5), "the question closes", file: file, line: line)
    }
}
