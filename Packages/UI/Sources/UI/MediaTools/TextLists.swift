import CoreContracts
import DocumentStore
import Foundation

enum ListKind: CaseIterable, Hashable {
    case bullets, numbers, checkboxes

    init(_ marker: ListMarker) {
        switch marker {
        case .bullet: self = .bullets
        case .number: self = .numbers
        case .box: self = .checkboxes
        }
    }

    var name: String {
        switch self {
        case .bullets: "Bullets"
        case .numbers: "Numbers"
        case .checkboxes: "Checkboxes"
        }
    }

    var symbol: String {
        switch self {
        case .bullets: "list.bullet"
        case .numbers: "list.number"
        case .checkboxes: "checklist"
        }
    }
}

/// Ranges are in UTF-16 units, like everything here.
struct TextEdit: Equatable {
    let range: NSRange
    let text: String
}

/// Lists are plain text with markers. This works out how the text has to change.
enum TextLists {
    /// All paragraphs without their line breaks. A text that ends with a break has an empty one at its end.
    private static func paragraphs(of text: String) -> [(range: NSRange, marker: ListMarker?)] {
        let text = text as NSString
        var result: [(range: NSRange, marker: ListMarker?)] = []
        var position = 0, endsWithBreak = true
        while position < text.length {
            var end = 0, contentsEnd = 0
            text.getParagraphStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: position, length: 0))
            let range = NSRange(location: position, length: contentsEnd - position)
            let start = text.substring(with: NSRange(location: position, length: min(range.length, 6)))
            result.append((range, ListMarker(startOf: start)))
            endsWithBreak = contentsEnd < end
            position = end
        }
        if endsWithBreak { result.append((NSRange(location: text.length, length: 0), nil)) }
        return result
    }

    static func items(in text: String) -> [(paragraph: NSRange, marker: ListMarker)] {
        paragraphs(of: text).compactMap { range, marker in marker.map { (paragraph: range, marker: $0) } }
    }

    /// Indices of the paragraphs to work on. Empty ones between others are left alone.
    private static func chosen(_ all: [(range: NSRange, marker: ListMarker?)], at selection: NSRange?) -> [Int] {
        guard let selection else {
            let filled = all.indices.filter { all[$0].range.length > 0 }
            return filled.isEmpty ? Array(all.indices.prefix(1)) : filled
        }
        let end = NSMaxRange(selection)
        let touched = all.indices.filter { i in
            let range = all[i].range
            // A selection that ends where a paragraph starts does not include it.
            let starts = range.location < end || range.location == selection.location
            return starts && NSMaxRange(range) >= selection.location
        }
        let filled = touched.filter { all[$0].range.length > 0 }
        return filled.isEmpty ? Array(touched.prefix(1)) : filled
    }

    /// The list that all chosen paragraphs belong to. Without a selection, all paragraphs count.
    static func kind(in text: String, at selection: NSRange? = nil) -> ListKind? {
        let all = paragraphs(of: text)
        let kinds = Set(chosen(all, at: selection).map { all[$0].marker.map { ListKind($0) } })
        return kinds.count == 1 ? kinds.first ?? nil : nil
    }

    static func toggle(_ kind: ListKind, in text: String, at selection: NSRange? = nil) -> [TextEdit] {
        let all = paragraphs(of: text), indices = chosen(all, at: selection)
        let isOn = !indices.isEmpty && indices.allSatisfy { all[$0].marker.map { ListKind($0) } == kind }
        var number = 1
        if let first = indices.first, first > 0, case .number(let before)? = all[first - 1].marker { number = before + 1 }
        return indices.compactMap { i in
            let (range, old) = all[i]
            var new = ""
            if !isOn {
                switch kind {
                case .bullets: new = ListMarker.bullet.text
                case .numbers:
                    new = ListMarker.number(number).text
                    number += 1
                case .checkboxes:
                    if case .box? = old { return nil }
                    new = ListMarker.box(isDone: false).text
                }
            }
            return TextEdit(range: NSRange(location: range.location, length: old?.length ?? 0), text: new)
        }
    }

    /// What Return does inside a list item: the next item, or the end of the list when this one is empty.
    /// Nil when Return is just a line break.
    static func newLine(in text: String, at range: NSRange) -> TextEdit? {
        guard let item = items(in: text).last(where: { $0.paragraph.location <= range.location }),
              NSMaxRange(item.paragraph) >= range.location,
              range.location >= item.paragraph.location + item.marker.length else { return nil }
        let rest = (text as NSString).substring(with: item.paragraph).dropFirst(item.marker.text.count)
        if range.length == 0, rest.allSatisfy(\.isWhitespace) { return TextEdit(range: item.paragraph, text: "") }
        let next: ListMarker = switch item.marker {
        case .bullet: .bullet
        case .number(let number): .number(number + 1)
        case .box: .box(isDone: false)
        }
        return TextEdit(range: range, text: "\n" + next.text)
    }

    /// Makes numbered items that follow each other count up from the first one. When items above were
    /// deleted, the first one takes over the number that `old` had there.
    static func renumber(_ text: String, after old: String) -> [TextEdit] {
        let all = paragraphs(of: text)
        guard all.contains(where: { if case .number? = $0.marker { true } else { false } }) else { return [] }
        let before = paragraphs(of: old)
        var edits: [TextEdit] = []
        var next: Int?
        for (i, paragraph) in all.enumerated() {
            guard case .number(let number)? = paragraph.marker else {
                next = nil
                continue
            }
            var wanted = next ?? number
            if next == nil, before.count > all.count, case .number(let first)? = before[i].marker, first < number {
                wanted = first
            }
            // Four digits are no marker any more.
            wanted = min(wanted, 999)
            if wanted != number {
                edits.append(TextEdit(range: NSRange(location: paragraph.range.location, length: ListMarker.number(number).length),
                                      text: ListMarker.number(wanted).text))
            }
            next = wanted + 1
        }
        return edits
    }

    /// Ticks the checkbox of the paragraph that starts at `location`, or clears it.
    static func tick(in text: String, at location: Int) -> TextEdit? {
        guard let item = items(in: text).first(where: { $0.paragraph.location == location }),
              case .box(let isDone) = item.marker else { return nil }
        return TextEdit(range: NSRange(location: location, length: item.marker.length),
                        text: ListMarker.box(isDone: !isDone).text)
    }

    /// Where a selection is after `edits`, which are in order and refer to the text before them.
    static func moved(_ selection: NSRange, by edits: [TextEdit]) -> NSRange {
        func moved(_ place: Int) -> Int {
            var shift = 0
            for edit in edits {
                let length = edit.text.utf16.count
                if NSMaxRange(edit.range) <= place {
                    shift += length - edit.range.length
                } else if edit.range.location < place {
                    return edit.range.location + shift + length
                }
            }
            return place + shift
        }
        let start = moved(selection.location)
        return NSRange(location: start, length: max(0, moved(NSMaxRange(selection)) - start))
    }
}
