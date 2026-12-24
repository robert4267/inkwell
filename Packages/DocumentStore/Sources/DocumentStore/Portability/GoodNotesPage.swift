import CoreContracts
import CoreGraphics
import Foundation

/// Counts what stays behind, for the notes shown after an import.
struct GoodNotesLosses {
    var ink = 0
    var images = 0
    var shapes = 0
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
    private enum Element {
        case ink([Stroke])
        case item(PageItem)
        case nothing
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
                elements[id] = .nothing
            } else if let content {
                elements[id] = try Self.element(content, about: about, assets: assets, losses: &losses)
            }
        }
        for id in order {
            switch elements[id] {
            case .ink(let lines): strokes += lines
            case .item(let item): items.append(item)
            case .nothing, nil: break
            }
        }
    }

    private static func id(of message: ProtoMessage) -> String? {
        guard let id = message.string(1), UUID(uuidString: id) != nil else { return nil }
        return id.uppercased()
    }

    private static func element(_ content: ProtoMessage, about: ProtoMessage, assets: GoodNotesAssets,
                                losses: inout GoodNotesLosses) throws -> Element {
        if let ink = content.message(7) {
            // Drawn with the shape tool: the outline is described instead of drawn.
            if ink.bytes(9)?.isEmpty == false {
                losses.shapes += 1
                return .nothing
            }
            do {
                return .ink(try GoodNotesInk.strokes(ink))
            } catch {
                losses.ink += 1
                return .nothing
            }
        }
        if let image = content.message(1) {
            if let item = try picture(image, about: about, assets: assets) { return .item(item) }
            losses.images += 1
        } else if let box = content.message(21) {
            guard let text = box.message(32)?.message(1)?.bytes(2), !text.isEmpty else {
                losses.shapes += 1
                return .nothing
            }
            if let (item, hasLists) = textBox(box, packed: text) {
                guard let item else { return .nothing }
                losses.hasTexts = true
                losses.hasLists = losses.hasLists || hasLists
                return .item(item)
            }
            losses.texts += 1
        } else if content.bytes(22) != nil {
            losses.shapes += 1
        } else if content.bytes(20) != nil {
            losses.stickyNotes += 1
        } else if content.bytes(8) != nil {
            losses.texts += 1
        } else {
            losses.others += 1
        }
        return .nothing
    }

    // MARK: Pictures

    private static func picture(_ image: ProtoMessage, about: ProtoMessage, assets: GoodNotesAssets) throws -> PageItem? {
        guard let id = image.string(4) ?? about.string(4), let place = image.message(3), let center = place.message(1),
              let size = place.message(2).flatMap(GoodNotesIndex.size),
              let asset = try assets.asset(id.uppercased()) else { return nil }
        let width = size.width * scale, height = size.height * scale
        return PageItem(frame: CGRect(x: CGFloat(center.float(1) ?? 0) * scale - width / 2,
                                      y: CGFloat(center.float(2) ?? 0) * scale - height / 2, width: width, height: height),
                        rotation: CGFloat(place.float(3) ?? 0), content: .image(ImageItem(asset: asset)))
    }

    // MARK: Text

    /// Nil when it cannot be read. The item is nil when there is no text in it.
    private static func textBox(_ box: ProtoMessage, packed: Data) -> (item: PageItem?, hasLists: Bool)? {
        guard let data = try? GoodNotesInk.unpack(packed), let message = try? ProtoMessage(data),
              let origin = box.message(20)?.message(1) else { return nil }
        let runs = message.messages(1).compactMap { run in run.string(1).map { (text: $0, look: run.message(2), run: run) } }
        let text = runs.map { $0.text }.joined()
        guard !text.isEmpty else { return (nil, false) }

        let sizes = runs.compactMap { $0.look?.float(40) }.filter { $0 > 0 }
        let fontSize = CGFloat(sizes.first ?? 24) * scale
        let base = look(runs.first?.look)
        var spans: [TextSpan] = []
        var start = 0
        for run in runs {
            let length = run.text.utf16.count
            let own = look(run.look)
            if own != base, length > 0 {
                spans.append(TextSpan(start: start, length: length, isBold: own.isBold, isItalic: own.isItalic,
                                      isUnderlined: own.isUnderlined, color: own.color))
            }
            start += length
        }

        let details = box.message(32)
        let inset = details?.message(10)
        let padding = CGFloat(inset?.float(1) ?? 10) * scale
        let size: CGSize
        if let fixed = box.message(21)?.message(2).flatMap(GoodNotesIndex.size) {
            size = CGSize(width: fixed.width * scale, height: fixed.height * scale)
        } else if let measured = details?.message(2).flatMap(GoodNotesIndex.size) {
            size = CGSize(width: measured.width * scale + 2 * padding, height: measured.height * scale + 2 * padding)
        } else {
            // The file does not say. Roomy enough for the longest line.
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            let longest = lines.map(\.count).max() ?? 1
            size = CGSize(width: min(CGFloat(longest) * fontSize * 0.7, 400) + 2 * padding,
                          height: CGFloat(lines.count) * fontSize * 1.4 + 2 * padding)
        }
        let style = TextStyle(size: max(fontSize, 1), isBold: base.isBold, isItalic: base.isItalic,
                              isUnderlined: base.isUnderlined, color: base.color, padding: max(padding, 0))
        let frame = CGRect(origin: CGPoint(x: CGFloat(origin.float(1) ?? 0) * scale, y: CGFloat(origin.float(2) ?? 0) * scale),
                           size: size)
        let hasLists = runs.contains { $0.run.message(3)?.bytes(3) != nil }
        return (PageItem(frame: frame, content: .text(TextBox(text: text, style: style, spans: spans))), hasLists)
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
