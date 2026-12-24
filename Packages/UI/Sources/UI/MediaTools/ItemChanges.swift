import CoreContracts
import CoreGraphics
import DocumentStore
import Foundation

/// Changed copies of page items.
extension PageItem {
    var isConnector: Bool {
        if case .shape(let shape) = content { return shape.isConnector }
        return false
    }

    var isCollapsedNote: Bool {
        if case .stickyNote(let note) = content { return note.isCollapsed }
        return false
    }

    var holdsText: Bool {
        switch content {
        case .text: true
        case .image: false
        case .shape(let shape): !shape.isConnector
        case .stickyNote(let note): !note.isCollapsed
        }
    }

    /// Nil when there is none yet, or when the item cannot hold text.
    var textBox: TextBox? {
        switch content {
        case .text(let box): box
        case .image: nil
        case .shape(let shape): shape.isConnector ? nil : shape.text
        case .stickyNote(let note): note.text
        }
    }

    /// Nil removes the text of a shape and empties other items. Items without text stay the same.
    func withTextBox(_ box: TextBox?) -> PageItem {
        switch content {
        case .text(let old):
            return with(content: .text(box ?? TextBox(text: "", style: old.style)))
        case .image:
            return self
        case .shape(let shape):
            return shape.isConnector ? self : with(content: .shape(shape.withText(box)))
        case .stickyNote(let note):
            return with(content: .stickyNote(StickyNote(
                color: note.color, text: box ?? TextBox(text: "", style: note.text.style),
                isCollapsed: note.isCollapsed, ink: note.ink)))
        }
    }

    /// Same place on the page for the top edge, whatever the rotation.
    func withHeight(_ height: CGFloat) -> PageItem {
        let growth = (height - frame.height) / 2
        let shift = CGPoint(x: 0, y: growth).applying(CGAffineTransform(rotationAngle: rotation))
        return with(frame: CGRect(x: frame.minX + shift.x, y: frame.midY + shift.y - height / 2,
                                  width: frame.width, height: height))
    }

    /// Exactly high enough for the text, but never below `minimumHeight`.
    func fittingText(minimumHeight: CGFloat) -> PageItem {
        guard frame.height > 0, let place = TextLayout.placement(for: self, onDarkPaper: false),
              place.frame.height > 0 else { return self }
        // Round shapes offer only part of their height to the text.
        let share = place.frame.height / frame.height
        let needed = TextLayout.height(of: place.text, style: place.style, spans: place.spans, width: place.frame.width) / share
        let height = max(minimumHeight, needed)
        return abs(height - frame.height) < 0.01 ? self : withHeight(height)
    }

    /// Height the user gave the item. 0 for a text box that just fits its text, so that it
    /// shrinks again when text is deleted.
    var chosenHeight: CGFloat {
        guard case .text(let box) = content else { return frame.height }
        return frame.height > TextLayout.height(for: box, width: frame.width) + 0.5 ? frame.height : 0
    }
}

extension TextBox {
    /// Spans keep their places and end with the text.
    func with(text: String) -> TextBox {
        TextBox(text: text, style: style, link: link,
                spans: TextLayout.tidy(spans, style: style, length: text.utf16.count))
    }

    func with(link: ItemLink?) -> TextBox { TextBox(text: text, style: style, link: link, spans: spans) }

    /// What the new style changes, it changes everywhere. Other differences inside the text stay.
    func with(style new: TextStyle) -> TextBox {
        var changes: [TextLook] = []
        if new.isBold != style.isBold { changes.append(.bold(new.isBold)) }
        if new.isItalic != style.isItalic { changes.append(.italic(new.isItalic)) }
        if new.isUnderlined != style.isUnderlined { changes.append(.underlined(new.isUnderlined)) }
        if new.color != style.color { changes.append(.color(new.color)) }
        return with(style: new, changes)
    }

    /// Gives all of the text one look, also where a span said otherwise.
    func with(_ look: TextLook) -> TextBox {
        var style = self.style
        look.apply(to: &style)
        return with(style: style, [look])
    }

    private func with(style new: TextStyle, _ changes: [TextLook]) -> TextBox {
        let spans = self.spans.map { span in
            var run = TextRun(span)
            for change in changes { change.apply(to: &run) }
            return TextSpan(start: span.start, length: span.length, isBold: run.isBold, isItalic: run.isItalic,
                            isUnderlined: run.isUnderlined, color: run.color)
        }
        return TextBox(text: text, style: new, link: link,
                       spans: TextLayout.tidy(spans, style: new, length: text.utf16.count))
    }

    /// Edits refer to the text before all of them, first to last. Spans move along.
    func applying(_ edits: [TextEdit]) -> TextBox {
        let string = NSMutableAttributedString(
            attributedString: TextLayout.attributedString(text, style: style, color: style.color, spans: spans))
        for edit in edits.reversed() { string.replaceCharacters(in: edit.range, with: edit.text) }
        return TextBox(text: string.string, style: style, link: link, spans: TextLayout.spans(in: string, style: style))
    }
}

/// One thing that can differ inside a text.
enum TextLook: Equatable {
    case bold(Bool)
    case italic(Bool)
    case underlined(Bool)
    case color(InkColor)

    func apply(to run: inout TextRun) {
        switch self {
        case .bold(let isOn): run.isBold = isOn
        case .italic(let isOn): run.isItalic = isOn
        case .underlined(let isOn): run.isUnderlined = isOn
        case .color(let color): run.color = color
        }
    }

    func apply(to style: inout TextStyle) {
        switch self {
        case .bold(let isOn): style.isBold = isOn
        case .italic(let isOn): style.isItalic = isOn
        case .underlined(let isOn): style.isUnderlined = isOn
        case .color(let color): style.color = color
        }
    }
}

extension ShapeItem {
    func withText(_ box: TextBox?) -> ShapeItem {
        ShapeItem(kind: kind, color: color, width: width, pattern: pattern, fill: fill, text: box,
                  start: start, end: end, startItem: startItem, endItem: endItem)
    }

    func withKind(_ kind: Kind) -> ShapeItem {
        ShapeItem(kind: kind, color: color, width: width, pattern: pattern, fill: fill, text: text,
                  start: start, end: end, startItem: startItem, endItem: endItem)
    }

    /// Takes over everything but the kind.
    func withLook(of settings: ShapeSettings) -> ShapeItem {
        ShapeItem(kind: kind, color: settings.color, width: settings.width, pattern: settings.pattern,
                  fill: isConnector ? fill : settings.fill, text: text, start: start, end: end,
                  startItem: startItem, endItem: endItem)
    }
}
