import CoreContracts
import CoreGraphics
import DocumentStore
@testable import UI
import UIKit
import XCTest

/// Lists as plain text, and looks that differ inside a text.
@MainActor
final class TextListTests: XCTestCase {
    private func edited(_ text: String, _ edits: [TextEdit]) -> String {
        TextBox(text: text).applying(edits).text
    }

    private func bold(_ start: Int, _ length: Int) -> TextSpan {
        TextSpan(start: start, length: length, isBold: true, isItalic: false, isUnderlined: false)
    }

    func testMarkers() {
        XCTAssertEqual(ListMarker(startOf: "\u{2022} a"), .bullet)
        XCTAssertEqual(ListMarker(startOf: "12. a"), .number(12))
        XCTAssertEqual(ListMarker(startOf: "\u{2713} a"), .box(isDone: true))
        for text in ["", "a", "1.a", "1999. a", "007. a", ". a", "\u{2022}a"] { XCTAssertNil(ListMarker(startOf: text), text) }
    }

    func testListsTurnOnSwitchAndTurnOff() {
        let text = "one\n\ntwo"
        let bullets = edited(text, TextLists.toggle(.bullets, in: text))
        XCTAssertEqual(bullets, "\u{2022} one\n\n\u{2022} two")
        XCTAssertEqual(TextLists.kind(in: bullets), .bullets)
        let numbers = edited(bullets, TextLists.toggle(.numbers, in: bullets))
        XCTAssertEqual(numbers, "1. one\n\n2. two")
        XCTAssertEqual(edited(numbers, TextLists.toggle(.numbers, in: numbers)), text)
        XCTAssertEqual(edited("", TextLists.toggle(.checkboxes, in: "")), "\u{25CB} ")
    }

    func testOnlySelectedParagraphsChange() {
        let text = "one\ntwo\nthree"
        // The selection ends where the third paragraph starts.
        let edits = TextLists.toggle(.bullets, in: text, at: NSRange(location: 5, length: 3))
        XCTAssertEqual(edited(text, edits), "one\n\u{2022} two\nthree")
        XCTAssertEqual(TextLists.moved(NSRange(location: 5, length: 3), by: edits), NSRange(location: 7, length: 3))
    }

    func testReturnContinuesAndEndsLists() {
        func after(_ text: String, _ location: Int) -> String? {
            TextLists.newLine(in: text, at: NSRange(location: location, length: 0)).map { edited(text, [$0]) }
        }
        XCTAssertEqual(after("1. one", 6), "1. one\n2. ")
        XCTAssertEqual(after("\u{2713} one", 3), "\u{2713} o\n\u{25CB} ne")
        XCTAssertEqual(after("\u{2022} one\n\u{2022} ", 8), "\u{2022} one\n")
        XCTAssertNil(after("one", 3))
        XCTAssertNil(after("\u{2022} one\nplain", 9))
        XCTAssertNil(after("1. one", 0))
    }

    func testNumbersCountUp() {
        func counted(_ text: String, after old: String = "") -> String { edited(text, TextLists.renumber(text, after: old)) }
        XCTAssertEqual(counted("1. a\n2. new\n2. b\n3. c"), "1. a\n2. new\n3. b\n4. c")
        XCTAssertEqual(counted("4. a\n9. b\n\n7. c"), "4. a\n5. b\n\n7. c")
        XCTAssertEqual(counted("2. b\n3. c", after: "1. a\n2. b\n3. c"), "1. b\n2. c")
        XCTAssertTrue(TextLists.renumber("no numbers", after: "").isEmpty)
    }

    func testTickingABox() throws {
        let text = "a\n\u{25CB} b"
        let done = edited(text, [try XCTUnwrap(TextLists.tick(in: text, at: 2))])
        XCTAssertEqual(done, "a\n\u{2713} b")
        XCTAssertEqual(edited(done, [try XCTUnwrap(TextLists.tick(in: done, at: 2))]), text)
        XCTAssertNil(TextLists.tick(in: text, at: 0))
    }

    func testSpansFollowEditsAndStyleChanges() {
        let box = TextBox(text: "one two", spans: [bold(4, 3)])
        XCTAssertEqual(box.applying(TextLists.toggle(.bullets, in: box.text)).spans, [bold(6, 3)])
        XCTAssertEqual(box.with(text: "one t").spans, [bold(4, 1)])
        XCTAssertEqual(box.with(link: nil).spans, box.spans)
        // Everything becomes bold, so nothing differs any more.
        XCTAssertEqual(box.with(.bold(true)).spans, [])
        XCTAssertTrue(box.with(.bold(true)).style.isBold)
        XCTAssertEqual(box.with(.bold(false)).spans, [])
        var larger = box.style
        larger.size = 30
        XCTAssertEqual(box.with(style: larger).spans, box.spans)
    }

    func testLettersTypedAfterChoosingBoldAreBold() throws {
        let model = try EditorModel()
        model.layout(in: CGSize(width: 820, height: 1046))
        let item = PageItem(frame: CGRect(x: 40, y: 40, width: 200, height: 40), content: .text(TextBox(text: "ab")))
        model.insert(item)
        let editor = TextEditingView(model: model, item: item)
        let view = try XCTUnwrap(editor.subviews.compactMap { $0 as? UITextView }.first)
        XCTAssertTrue(editor.change(.bold(true)))
        for letter in ["c", "d"] {
            // What the keyboard does.
            let place = view.selectedRange
            XCTAssertTrue(editor.textView(view, shouldChangeTextIn: place, replacementText: letter))
            view.insertText(letter)
            editor.textViewDidChange(view)
        }
        XCTAssertEqual(model.media.draft?.textBox?.text, "abcd")
        XCTAssertEqual(model.media.draft?.textBox?.spans, [bold(2, 2)])
        let font = view.textStorage.attribute(.font, at: 3, effectiveRange: nil) as? UIFont
        XCTAssertEqual(font?.fontDescriptor.symbolicTraits.contains(.traitBold), true)
    }

    func testSelectAllTakesEverything() throws {
        let model = try EditorModel()
        model.layout(in: CGSize(width: 820, height: 1046))
        model.selectAll()
        XCTAssertNil(model.selection)
        for x in [CGFloat(40), 200] {
            model.insert(PageItem(frame: CGRect(x: x, y: 40, width: 80, height: 60), content: .shape(ShapeItem(kind: .ellipse))))
        }
        model.clearSelection()
        model.selectAll()
        XCTAssertEqual(model.selection?.items, model.page.items.map(\.id))
        XCTAssertEqual(model.tools.kind, .lasso)
    }

    func testASelectedBoxTurnsIntoAListInOneStep() throws {
        let model = try EditorModel()
        model.layout(in: CGSize(width: 820, height: 1046))
        model.insert(PageItem(frame: CGRect(x: 40, y: 40, width: 200, height: 60), content: .text(TextBox(text: "a\nb"))))
        model.toggleList(.numbers)
        XCTAssertEqual(model.singleItem?.textBox?.text, "1. a\n2. b")
        XCTAssertEqual(model.currentList, .numbers)
        model.undo()
        XCTAssertEqual(model.page.items.first?.textBox?.text, "a\nb")
    }
}
