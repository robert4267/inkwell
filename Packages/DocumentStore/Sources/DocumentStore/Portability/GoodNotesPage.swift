import CoreContracts
import CoreGraphics
import Foundation
import UIKit

/// Counts what stays behind, for the notes shown after an import.
struct GoodNotesLosses {
    var ink = 0
    var images = 0
    var shapes = 0
    var fills = 0
    var stickyNotes = 0
    var texts = 0
    var others = 0
    var papers = 0
    var damagedPages = 0
    var turnedPages = 0
    var hasTexts = false
    var hasLists = false

    /// Full sentences for the user.
    var notes: [String] {
        func count(_ number: Int, _ one: String, _ many: String) -> String? {
            number == 0 ? nil : number == 1 ? "1 \(one)" : "\(number) \(many)"
        }
        let all: [String?] = [
            count(damagedPages, "page is damaged, so part of it may be missing.", "pages are damaged, so parts of them may be missing."),
            count(ink, "pen stroke could not be read.", "pen strokes could not be read."),
            count(images, "picture could not be read.", "pictures could not be read."),
            count(papers, "page came over without its background.", "pages came over without their background."),
            count(texts, "text box could not be read.", "text boxes could not be read."),
            count(shapes, "shape or line was left out.", "shapes and lines were left out."),
            count(fills, "shape lost the colour inside it.", "shapes lost the colour inside them."),
            count(stickyNotes, "sticky note was left out.", "sticky notes were left out."),
            count(others, "other thing was left out, such as a formula.", "other things were left out, such as formulas."),
            count(turnedPages, "page was turned in GoodNotes and is shown unturned.",
                  "pages were turned in GoodNotes and are shown unturned."),
            hasTexts ? "Typed text is shown in the standard font." : nil,
            hasLists ? "Lists in typed text came over without their dots and numbers." : nil,
        ]
        return all.compactMap { $0 }
    }
}

/// Reads what lies on one page of a GoodNotes file. The things on it are pairs of messages:
/// one about the thing, such as its ID and whether it was deleted, and one with the thing itself.
struct GoodNotesPage {
    /// What one thing in the file becomes. Items lie below all ink in Inkwell.
    private struct Element {
        var items: [PageItem] = []
        var strokes: [Stroke] = []
        /// The sticky note it lies on, or a group. Its place is measured from the corner of the note.
        var parent: String?
        var isNote = false
        /// Where it lies in the pile, when the file says so.
        var place: Place?

        func moved(by offset: CGPoint) -> Element {
            var copy = self
            copy.items = items.map { $0.with(frame: $0.frame.offsetBy(dx: offset.x, dy: offset.y)) }
            copy.strokes = strokes.map { stroke in
                Stroke(id: stroke.id, style: stroke.style, points: stroke.points.map {
                    StrokePoint(x: $0.x + Float(offset.x), y: $0.y + Float(offset.y), force: $0.force, altitude: $0.altitude,
                                azimuth: $0.azimuth, rollAngle: $0.rollAngle, timestamp: $0.timestamp)
                })
            }
            return copy
        }
    }

    private struct Place: Comparable {
        var counter: UInt64 = 0
        var replica: UInt64 = 0

        static func < (a: Place, b: Place) -> Bool { (a.counter, a.replica) < (b.counter, b.replica) }
    }

    private static let scale = CGFloat(GoodNotesInk.scale)

    private(set) var items: [PageItem] = []
    private(set) var strokes: [Stroke] = []

    init(_ data: Data, assets: GoodNotesAssets, losses: inout GoodNotesLosses) throws {
        let (messages, isComplete) = ProtoMessage.stream(data)
        if !isComplete { losses.damagedPages += 1 }

        var order: [String] = []
        var elements: [String: Element] = [:]
        var i = 0
        while i < messages.count {
            try Task.checkCancellation()
            let about = messages[i]
            i += 1
            guard let id = Self.id(of: about) else { continue }
            var content: ProtoMessage?
            if i < messages.count, Self.id(of: messages[i]) == nil {
                content = messages[i]
                i += 1
            }
            if elements[id] == nil { order.append(id) }
            // Deleted things stay in the file with a mark.
            if about.number(3) == 1 {
                elements[id] = Element()
            } else if let content {
                var element = try Self.element(content, about: about, assets: assets, losses: &losses)
                element.parent = (about.string(20) ?? about.string(21))?.uppercased()
                element.place = Self.place(of: content)
                elements[id] = element
            }
        }
        for element in Self.piled(order.compactMap { elements[$0] }) {
            var element = element
            if let parent = element.parent, let note = elements[parent], note.isNote, let corner = note.items.first?.frame.origin {
                element = element.moved(by: corner)
            }
            items += element.items
            strokes += element.strokes
        }
    }

    /// From bottom to top. What does not say where it lies stays above what comes before it in the file.
    private static func piled(_ elements: [Element]) -> [Element] {
        var last = Place()
        let places = elements.map { element in
            last = element.place ?? last
            return last
        }
        return elements.indices.sorted { (places[$0], $0) < (places[$1], $1) }.map { elements[$0] }
    }

    /// The number of the field differs from kind to kind.
    private static func place(of content: ProtoMessage) -> Place? {
        for (kind, field) in [(7, 7), (1, 5), (21, 7), (22, 7), (20, 7), (8, 5), (9, 3)] {
            guard let body = content.message(kind) else { continue }
            guard let place = body.message(field)?.message(1) else { return nil }
            return Place(counter: place.number(1) ?? 0, replica: place.number(2) ?? 0)
        }
        return nil
    }

    private static func id(of message: ProtoMessage) -> String? {
        guard let id = message.string(1), UUID(uuidString: id) != nil else { return nil }
        return id.uppercased()
    }

    private static func element(_ content: ProtoMessage, about: ProtoMessage, assets: GoodNotesAssets,
                                losses: inout GoodNotesLosses) throws -> Element {
        // Erased, but without the usual mark.
        for kind in [1, 7, 8, 9] where content.message(kind)?.number(14) == 1 { return Element() }

        if let ink = content.message(7) {
            // Made neat by GoodNotes: the outline is described instead of drawn.
            let isShape = ink.bytes(9)?.isEmpty == false
            do {
                return Element(strokes: try isShape ? [GoodNotesShapes.stroke(ink)] : GoodNotesInk.strokes(ink))
            } catch {
                if isShape { losses.shapes += 1 } else { losses.ink += 1 }
            }
        } else if let image = content.message(1) {
            if let item = try picture(image, about: about, assets: assets) { return Element(items: [item]) }
            losses.images += 1
        } else if let fill = content.message(9) {
            if let item = GoodNotesShapes.filling(fill) { return Element(items: [item]) }
            losses.fills += 1
        } else if let box = content.message(21) {
            return Self.box(box, losses: &losses)
        } else if let line = content.message(22) {
            if let (items, strokes) = GoodNotesShapes.line(line) { return Element(items: items, strokes: strokes) }
            losses.shapes += 1
        } else if let note = content.message(20) {
            if let item = stickyNote(note, losses: &losses) { return Element(items: [item], isNote: true) }
            losses.stickyNotes += 1
        } else if let old = content.message(8) {
            switch oldText(old) {
            case .item(let item)?:
                losses.hasTexts = true
                return Element(items: [item])
            case .empty?: break
            case nil: losses.texts += 1
            }
        } else {
            losses.others += 1
        }
        return Element()
    }

    // MARK: Pictures

    private static func picture(_ image: ProtoMessage, about: ProtoMessage, assets: GoodNotesAssets) throws -> PageItem? {
        guard let id = image.string(4) ?? about.string(4), let place = image.message(3), let center = place.message(1),
              let size = place.message(2).flatMap(GoodNotesIndex.size),
              let asset = try assets.asset(id.uppercased()) else { return nil }
        let width = size.width * scale, height = size.height * scale
        let x: CGFloat = CGFloat(center.float(1) ?? 0) * scale, y: CGFloat = CGFloat(center.float(2) ?? 0) * scale
        return PageItem(frame: CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height),
                        rotation: CGFloat(place.float(3) ?? 0), content: .image(ImageItem(asset: asset)))
    }

    // MARK: Text

    private struct Run {
        let text: String
        let look: Look
        /// In GoodNotes units.
        var fontSize: CGFloat?
    }

    private struct Words {
        var runs: [Run] = []
        var hasLists = false

        /// Nil when it cannot be read.
        init?(packed: Data) {
            guard let data = try? GoodNotesInk.unpack(packed), let message = try? ProtoMessage(data) else { return nil }
            for run in message.messages(1) {
                guard let text = run.string(1) else { continue }
                let look = run.message(2)
                runs.append(Run(text: text, look: GoodNotesPage.look(look),
                                fontSize: look?.float(40).flatMap { $0 > 0 ? CGFloat($0) : nil }))
                if run.message(3)?.bytes(3) != nil { hasLists = true }
            }
        }

        init(runs: [Run]) { self.runs = runs }

        var text: String { runs.map(\.text).joined() }
        /// In GoodNotes units.
        var fontSize: CGFloat { runs.lazy.compactMap(\.fontSize).first ?? 24 }

        /// The first run gives the look of the whole box. `factor` turns GoodNotes units into page points.
        func box(factor: CGFloat, padding: CGFloat, background: InkColor? = nil, edge: GoodNotesShapes.Edge? = nil,
                 cornerRadius: CGFloat = 0, alignment: TextStyle.Alignment = .leading) -> TextBox {
            let base = runs.first?.look ?? Look()
            var spans: [TextSpan] = []
            var start = 0
            for run in runs {
                let length = run.text.utf16.count
                if run.look != base, length > 0 {
                    spans.append(TextSpan(start: start, length: length, isBold: run.look.isBold, isItalic: run.look.isItalic,
                                          isUnderlined: run.look.isUnderlined, color: run.look.color))
                }
                start += length
            }
            let style = TextStyle(size: max(fontSize * factor, 1), isBold: base.isBold, isItalic: base.isItalic,
                                  isUnderlined: base.isUnderlined, color: base.color, alignment: alignment,
                                  background: background, borderColor: edge?.color, borderWidth: edge?.width ?? 1,
                                  cornerRadius: cornerRadius, padding: max(padding * factor, 0))
            return TextBox(text: text, style: style, spans: spans)
        }
    }

    /// Typed text, or a shape with or without text in it.
    private static func box(_ box: ProtoMessage, losses: inout GoodNotesLosses) -> Element {
        let details = box.message(32)
        var words: Words?
        var isText = false
        if let packed = details?.message(1)?.bytes(2), !packed.isEmpty {
            guard let read = Words(packed: packed) else {
                losses.texts += 1
                return Element()
            }
            isText = true
            words = read.text.isEmpty ? nil : read
        }
        let padding = CGFloat(details?.message(10)?.float(1) ?? 10)
        guard let placement = GoodNotesShapes.Placement(box, size: words.map { size(of: $0, details: details, padding: padding) })
        else {
            // Nothing is lost with a text box that was never typed in.
            if words != nil { losses.texts += 1 } else if !isText { losses.shapes += 1 }
            return Element()
        }
        let factor = scale * placement.factor
        func item(_ content: PageItem.Content) -> Element {
            Element(items: [PageItem(frame: placement.frame, rotation: placement.rotation, content: content)])
        }
        if let words {
            losses.hasTexts = true
            losses.hasLists = losses.hasLists || words.hasLists
        }

        switch GoodNotesShapes.box(box, hasText: words != nil, factor: placement.factor) {
        case .text(let background, let edge, let radius):
            // Without words it is a shape, see `box`.
            guard let words else { return Element() }
            return item(.text(words.box(factor: factor, padding: padding, background: background, edge: edge,
                                        cornerRadius: radius)))
        case .shape(let kind, let fill, let edge):
            // Nothing to see.
            guard fill != nil || edge != nil || words != nil else { return Element() }
            return item(.shape(ShapeItem(kind: kind, color: edge?.color ?? .black, width: edge?.width ?? 0,
                                         pattern: edge?.pattern ?? .solid, fill: fill,
                                         text: words?.box(factor: factor, padding: padding, alignment: .center))))
        case .polygon(let corners, let fill, let edge):
            var element = Element()
            if let words { element = item(.text(words.box(factor: factor, padding: padding, alignment: .center))) }
            if let edge, let outline = GoodNotesShapes.stroke(around: corners, in: placement, edge: edge) {
                element.strokes = [outline]
                if fill != nil { losses.fills += 1 }
            } else if fill != nil || edge != nil {
                losses.shapes += 1
            }
            return element
        }
    }

    /// Of a box that grows with its text, in GoodNotes units.
    private static func size(of words: Words, details: ProtoMessage?, padding: CGFloat) -> CGSize {
        if let measured = details?.message(2).flatMap(GoodNotesIndex.size) {
            return CGSize(width: measured.width + 2 * padding, height: measured.height + 2 * padding)
        }
        // The file does not say. Roomy enough for the longest line.
        let lines = words.text.split(separator: "\n", omittingEmptySubsequences: false)
        let longest = lines.map(\.count).max() ?? 1
        let width: CGFloat = min(CGFloat(longest) * words.fontSize * 0.7, 730)
        let height: CGFloat = CGFloat(lines.count) * words.fontSize * 1.4
        return CGSize(width: width + 2 * padding, height: height + 2 * padding)
    }

    /// Always open, so that everything on it can be seen.
    private static func stickyNote(_ note: ProtoMessage, losses: inout GoodNotesLosses) -> PageItem? {
        guard let placement = GoodNotesShapes.Placement(note, size: CGSize(width: 256, height: 256)) else { return nil }
        let color = GoodNotesShapes.fill(note.message(30)) ?? InkColor(red: 1, green: 0.93, blue: 0.6)
        var text = TextBox(text: "")
        if let packed = note.message(31)?.message(1)?.bytes(2), !packed.isEmpty {
            if let words = Words(packed: packed) {
                if !words.text.isEmpty {
                    text = words.box(factor: scale * placement.factor,
                                     padding: CGFloat(note.message(31)?.message(10)?.float(1) ?? 10))
                    losses.hasTexts = true
                    losses.hasLists = losses.hasLists || words.hasLists
                }
            } else {
                losses.texts += 1
            }
        }
        return PageItem(frame: placement.frame, rotation: placement.rotation,
                        content: .stickyNote(StickyNote(color: color, text: text)))
    }

    private enum OldText {
        case empty
        case item(PageItem)
    }

    /// Text boxes of older versions hold rich text as word processors do. Nil when it cannot be read.
    private static func oldText(_ box: ProtoMessage) -> OldText? {
        // The area of the text lies inside that of the box.
        guard let area = box.message(3) ?? box.message(2), let origin = GoodNotesShapes.point(area.message(1)),
              let size = area.message(2).flatMap(GoodNotesIndex.size), let data = box.bytes(6),
              let rich = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                 documentAttributes: nil) else { return nil }
        guard !rich.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .empty }
        var runs: [Run] = []
        rich.enumerateAttributes(in: NSRange(location: 0, length: rich.length)) { attributes, range, _ in
            let font = attributes[.font] as? UIFont, traits = font?.fontDescriptor.symbolicTraits ?? []
            var look = Look(isBold: traits.contains(.traitBold), isItalic: traits.contains(.traitItalic),
                            isUnderlined: (attributes[.underlineStyle] as? Int ?? 0) != 0)
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 1
            if let color = attributes[.foregroundColor] as? UIColor, color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
                look.color = InkColor(red: Float(min(max(red, 0), 1)), green: Float(min(max(green, 0), 1)),
                                      blue: Float(min(max(blue, 0), 1)), alpha: Float(alpha))
            }
            runs.append(Run(text: rich.attributedSubstring(from: range).string, look: look, fontSize: font?.pointSize))
        }
        let frame = CGRect(origin: origin, size: CGSize(width: size.width * scale, height: size.height * scale))
        return .item(PageItem(frame: frame, content: .text(Words(runs: runs).box(factor: scale, padding: 0))))
    }

    private struct Look: Equatable {
        var isBold = false
        var isItalic = false
        var isUnderlined = false
        var color = InkColor.black
    }

    private static func look(_ message: ProtoMessage?) -> Look {
        guard let message else { return Look() }
        // The weight is -30 for bold and -404 for "as the box says".
        return Look(isBold: message.number(60) == UInt64(bitPattern: -30), isItalic: message.number(50) == 1,
                    isUnderlined: message.number(2) == 1, color: GoodNotesInk.color(message.message(3)))
    }
}
