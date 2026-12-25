import CoreContracts
import CoreGraphics
import DocumentStore
@testable import UI
import UIKit
import XCTest

/// What went wrong with typing in build 42.
@MainActor
final class FixTypingTests: XCTestCase {
    private func openModel() throws -> EditorModel {
        let model = try EditorModel()
        model.layout(in: CGSize(width: 820, height: 1046))
        return model
    }

    private func makeItem(_ text: String, y: CGFloat = 40, style: TextStyle = TextStyle()) -> PageItem {
        let height = TextLayout.height(of: text, style: style, width: 200)
        return PageItem(frame: CGRect(x: 40, y: y, width: 200, height: height),
                        content: .text(TextBox(text: text, style: style)))
    }

    private func textView(of editor: TextEditingView) throws -> UITextView {
        try XCTUnwrap(editor.subviews.compactMap { $0 as? UITextView }.first)
    }

    func testUndoTakesBackALook() throws {
        let model = try openModel(), item = makeItem("abc")
        model.insert(item)
        let editor = TextEditingView(model: model, item: item), view = try textView(of: editor)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 820, height: 1046))
        window.addSubview(editor)
        view.selectedRange = NSRange(location: 0, length: 3)
        XCTAssertTrue(editor.change(.bold(true)))
        XCTAssertEqual(model.media.draft?.textBox?.spans.count, 1)
        XCTAssertTrue(editor.undoTyping())
        XCTAssertEqual(model.media.draft?.textBox?.spans, [])
        XCTAssertEqual(model.media.draft?.textBox?.text, "abc")
        XCTAssertTrue(editor.redoTyping())
        XCTAssertEqual(model.media.draft?.textBox?.spans.count, 1)
    }

    func testTypingStopsAtTheEndOfThePage() throws {
        let model = try openModel()
        var style = TextStyle()
        style.lineHeight = 24
        let item = makeItem("a", y: model.page.size.height - 40, style: style)
        model.insert(item)
        let editor = TextEditingView(model: model, item: item), view = try textView(of: editor)
        XCTAssertTrue(editor.textView(view, shouldChangeTextIn: NSRange(location: 1, length: 0), replacementText: "b"))
        XCTAssertFalse(editor.textView(view, shouldChangeTextIn: NSRange(location: 1, length: 0), replacementText: "\n"))
        XCTAssertEqual(model.media.problem, MediaSession.pageFull)
        // Deleting always works.
        XCTAssertTrue(editor.textView(view, shouldChangeTextIn: NSRange(location: 0, length: 1), replacementText: ""))
    }

    func testPastedTextGoesToTheCaret() throws {
        let model = try openModel(), item = makeItem("ad")
        model.insert(item)
        let editor = TextEditingView(model: model, item: item), view = try textView(of: editor)
        view.selectedRange = NSRange(location: 1, length: 0)
        XCTAssertTrue(editor.insert("bc"))
        XCTAssertEqual(view.text, "abcd")
        XCTAssertEqual(model.media.draft?.textBox?.text, "abcd")
        XCTAssertEqual(model.page.items.count, 1)
    }

    func testTextTooLongForAPageIsRefused() throws {
        let model = try openModel()
        XCTAssertNil(model.insert(text: String(repeating: "line\n", count: 200) + "end"))
        XCTAssertEqual(model.media.problem, MediaSession.textTooLong)
        XCTAssertTrue(model.page.items.isEmpty)
    }

    func testCheckboxIsFoundAndTicked() throws {
        let model = try openModel(), item = makeItem("milk\n\u{25CB} eggs")
        model.insert(item)
        model.clearSelection()
        model.send(.select(.text))
        let line = TextLayout.lineHeight(for: TextStyle())
        let box = CGPoint(x: 40 + 6 + 4, y: 40 + 6 + line * 1.5)
        XCTAssertEqual(TextLayout.checkbox(at: box, of: item, reach: 4), 5)
        XCTAssertNil(TextLayout.checkbox(at: CGPoint(x: box.x + 60, y: box.y), of: item, reach: 4))
        XCTAssertNil(TextLayout.checkbox(at: CGPoint(x: box.x, y: box.y - line), of: item, reach: 4))
        model.inkInput(didTapAt: box)
        XCTAssertNil(model.editingItem)
        XCTAssertEqual(model.page.items.first?.textBox?.text, "milk\n\u{2713} eggs")
        model.undo()
        XCTAssertEqual(model.page.items.first?.textBox?.text, "milk\n\u{25CB} eggs")
    }

    func testPresetsLeaveTheLineSpacingAlone() {
        var printed = TextStyle(size: 14, padding: 0, lineHeight: 22)
        XCTAssertNil(printed.asPreset.lineHeight)
        printed.take(TextStyle(size: 20, padding: 12))
        XCTAssertEqual(printed.size, 20)
        XCTAssertEqual(printed.lineHeight, 22)
        XCTAssertEqual(printed.padding, 0)
        var plain = TextStyle()
        plain.take(TextStyle(padding: 12, lineHeight: 22))
        XCTAssertNil(plain.lineHeight)
        XCTAssertEqual(plain.padding, 12)
        var tools = ToolState()
        tools.reduce(.setText(TextStyle(lineHeight: 22)))
        XCTAssertNil(tools.text.lineHeight)
    }

    func testOnlyClearAddressesBecomeLinks() {
        XCTAssertEqual(LinkText.address(in: "www.example.com\n")?.absoluteString, "https://www.example.com")
        XCTAssertEqual(LinkText.address(in: "https://example.com/a")?.absoluteString, "https://example.com/a")
        for text in ["notes.txt", "see www.example.com", "me@example.com", ""] { XCTAssertNil(LinkText.address(in: text)) }
    }
}
