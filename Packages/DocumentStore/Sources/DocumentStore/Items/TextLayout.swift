import CoreContracts
import CoreGraphics
import CoreText
import UIKit

/// What a `TextSpan` says about its letters. Kept in attributed strings under `.textRun`, where
/// letters without one look like their box.
public struct TextRun: Hashable, Sendable {
    public var isBold: Bool
    public var isItalic: Bool
    public var isUnderlined: Bool
    /// Before adapting to what lies behind the text. Nil is the colour of the box.
    public var color: InkColor?

    /// The look of the box itself.
    public init(_ style: TextStyle) {
        isBold = style.isBold
        isItalic = style.isItalic
        isUnderlined = style.isUnderlined
    }

    public init(_ span: TextSpan) {
        isBold = span.isBold
        isItalic = span.isItalic
        isUnderlined = span.isUnderlined
        color = span.color
    }
}

extension NSAttributedString.Key {
    public static let textRun = NSAttributedString.Key("inkwell.textRun")
}

/// The start of a list item, kept in the text.
public enum ListMarker: Equatable, Sendable {
    case bullet
    case number(Int)
    case box(isDone: Bool)

    /// Reads the first characters of a paragraph. Nil when it is no list item.
    public init?(startOf paragraph: String) {
        if paragraph.hasPrefix("\u{2022} ") {
            self = .bullet
        } else if paragraph.hasPrefix("\u{25CB} ") {
            self = .box(isDone: false)
        } else if paragraph.hasPrefix("\u{2713} ") {
            self = .box(isDone: true)
        } else {
            let digits = paragraph.prefix { $0.isASCII && $0.isNumber }
            guard (1...3).contains(digits.count), digits.first != "0", let number = Int(digits),
                  paragraph.dropFirst(digits.count).hasPrefix(". ") else { return nil }
            self = .number(number)
        }
    }

    public var text: String {
        switch self {
        case .bullet: "\u{2022} "
        case .number(let number): "\(number). "
        case .box(let isDone): isDone ? "\u{2713} " : "\u{25CB} "
        }
    }

    /// In UTF-16 units.
    public var length: Int { text.utf16.count }
}

/// Where an item's text goes and how it looks.
public struct TextPlacement: Equatable, Sendable {
    public let text: String
    /// Unrotated page space, padding included. Text never leaves it.
    public let frame: CGRect
    public let style: TextStyle
    /// `style.color` after adapting to what lies behind it.
    public let color: InkColor
    public let isCenteredVertically: Bool
    public let spans: [TextSpan]
    /// Whether colours are adapted to something dark behind the text.
    public let isOnDark: Bool
    public let isLink: Bool

    fileprivate init(_ box: TextBox, frame: CGRect, style: TextStyle, isOnDark: Bool, isCenteredVertically: Bool = false) {
        text = box.text
        spans = box.spans
        isLink = box.link != nil
        self.frame = frame
        self.style = style
        self.isOnDark = isOnDark
        self.isCenteredVertically = isCenteredVertically
        color = isOnDark ? style.color.adapted(toDarkPaper: true) : style.color
    }

    /// The text as it is drawn.
    public var attributedText: NSAttributedString {
        let string = TextLayout.attributedString(text, style: style, color: color, spans: spans, isOnDark: isOnDark)
        guard isLink, string.length > 0 else { return string }
        // Shows where to tap.
        let marked = NSMutableAttributedString(attributedString: string)
        marked.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue,
                            range: NSRange(location: 0, length: marked.length))
        return marked
    }

    /// For letters that look like `run`, or like the box when nil.
    public func attributes(for run: TextRun?) -> [NSAttributedString.Key: Any] {
        TextLayout.attributes(for: style, color: color, run: run, isOnDark: isOnDark)
    }

    /// Where a text view of the right height goes. Taller than `frame` when the text does not fit.
    public var textFrame: CGRect {
        let height = TextLayout.height(of: text, style: style, spans: spans, width: frame.width)
        let top = isCenteredVertically ? max(0, (frame.height - height) / 2) : 0
        return CGRect(x: frame.minX, y: frame.minY + top, width: frame.width, height: height)
    }
}

/// The one place that decides how text wraps, for the page and for the on-screen editor.
///
/// A text view matches the drawn lines when it is set up like this:
/// - `UITextView(usingTextLayoutManager: false)`, laid out in page points and zoomed with a
///   transform plus a higher `contentScaleFactor`, never with a larger font.
/// - `frame` = `TextPlacement.textFrame`, `isScrollEnabled` = false.
/// - `textContainerInset` = `style.padding` on all four sides, `textContainer.lineFragmentPadding` = 0.
/// - `layoutManager.usesFontLeading` = false, because the line height already includes it.
/// - `attributedText` = `TextPlacement.attributedText`, `typingAttributes` = `TextPlacement.attributes(for:)`.
/// - `alignListItems(in:)` after every change of the text.
/// - `adjustsFontForContentSizeCategory` = false.
public enum TextLayout {
    static let coreTextColor = NSAttributedString.Key(kCTForegroundColorAttributeName as String)

    /// Nil for items that show no text: images, lines, arrows, collapsed notes, shapes without text.
    public static func placement(for item: PageItem, onDarkPaper dark: Bool) -> TextPlacement? {
        switch item.content {
        case .text(let box):
            return TextPlacement(box, frame: item.frame, style: box.style,
                                 isOnDark: isDark(box.style.background, darkPaper: dark))
        case .shape(let shape):
            guard let box = shape.text, let area = ShapeGeometry.textArea(shape.kind, in: item.frame)
            else { return nil }
            var style = box.style
            style.alignment = .center
            return TextPlacement(box, frame: area, style: style, isOnDark: isDark(shape.fill, darkPaper: dark),
                                 isCenteredVertically: true)
        case .stickyNote(let note):
            guard !note.isCollapsed else { return nil }
            var style = note.text.style
            style.padding = max(style.padding, 12)
            return TextPlacement(note.text, frame: item.frame, style: style,
                                 isOnDark: isDark(note.color, darkPaper: dark))
        case .image:
            return nil
        }
    }

    /// Text keeps its colour on a light fill, and follows the paper when there is no fill.
    private static func isDark(_ fill: InkColor?, darkPaper: Bool) -> Bool {
        guard let fill, fill.alpha >= 0.5 else { return darkPaper }
        return fill.luminance < 0.4
    }

    // MARK: Attributes

    public static func font(for style: TextStyle) -> UIFont {
        let size = max(1, style.size)
        let system = UIFont.systemFont(ofSize: size, weight: style.isBold ? .bold : .regular)
        var font = system
        if let family = style.fontFamily {
            let named = UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: family]), size: size)
            // An unknown family gives some other font.
            if named.familyName == family {
                font = named
                if style.isBold, let bold = named.fontDescriptor.withSymbolicTraits(.traitBold) {
                    font = UIFont(descriptor: bold, size: size)
                }
            }
        }
        guard style.isItalic else { return font }
        let traits = font.fontDescriptor.symbolicTraits.union(.traitItalic)
        if let descriptor = font.fontDescriptor.withSymbolicTraits(traits) {
            let italic = UIFont(descriptor: descriptor, size: size)
            if italic.fontDescriptor.symbolicTraits.contains(.traitItalic) { return italic }
        }
        // The family has no italic, so slant it.
        let slant = CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)
        return UIFont(descriptor: font.fontDescriptor.withMatrix(slant), size: size)
    }

    /// The same for every line, also with emoji or other fallback fonts. Whole points unless the style sets it.
    public static func lineHeight(for style: TextStyle) -> CGFloat {
        max(style.lineHeight ?? 0, lineHeight(of: font(for: style)))
    }

    private static func lineHeight(of font: UIFont) -> CGFloat {
        (font.ascender - font.descender + max(0, font.leading)).rounded(.up)
    }

    /// `color` is already adapted, the one in `run` is not.
    static func attributes(for style: TextStyle, color: InkColor, run: TextRun? = nil,
                           isOnDark: Bool = false) -> [NSAttributedString.Key: Any] {
        var look = style, color = color
        if let run {
            look.isBold = run.isBold
            look.isItalic = run.isItalic
            look.isUnderlined = run.isUnderlined
            if let own = run.color { color = isOnDark ? own.adapted(toDarkPaper: true) : own }
        }
        // Bold letters keep the line height of the box.
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = lineHeight(for: style)
        paragraph.maximumLineHeight = paragraph.minimumLineHeight
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.alignment = switch style.alignment {
        case .leading: .left
        case .center: .center
        case .trailing: .right
        }
        var result: [NSAttributedString.Key: Any] = [
            .font: font(for: look), .paragraphStyle: paragraph,
            .foregroundColor: UIColor(cgColor: color.cgColor), coreTextColor: color.cgColor,
        ]
        if look.isUnderlined { result[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if let run { result[.textRun] = run }
        return result
    }

    public static func attributedString(_ text: String, style: TextStyle, color: InkColor, spans: [TextSpan] = [],
                                        isOnDark: Bool = false) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: attributes(for: style, color: color))
        for span in tidy(spans, style: style, length: result.length) {
            result.setAttributes(attributes(for: style, color: color, run: TextRun(span), isOnDark: isOnDark),
                                 range: NSRange(location: span.start, length: span.length))
        }
        alignListItems(in: result)
        return result
    }

    // MARK: Spans

    /// Reads the spans back from a string made here and changed since.
    public static func spans(in string: NSAttributedString, style: TextStyle) -> [TextSpan] {
        var found: [TextSpan] = []
        string.enumerateAttribute(.textRun, in: NSRange(location: 0, length: string.length)) { value, range, _ in
            guard let run = value as? TextRun else { return }
            found.append(TextSpan(start: range.location, length: range.length, isBold: run.isBold, isItalic: run.isItalic,
                                  isUnderlined: run.isUnderlined, color: run.color))
        }
        return tidy(found, style: style, length: string.length)
    }

    /// Valid spans for a text `length` units long: in order, inside the text, equal neighbours joined
    /// and none that looks like the box.
    public static func tidy(_ spans: [TextSpan], style: TextStyle, length: Int) -> [TextSpan] {
        var result: [TextSpan] = []
        var free = 0
        for span in spans.sorted(by: { $0.start < $1.start }) where span.start >= 0 && span.start < length {
            let start = max(span.start, free)
            let end = span.start + min(span.length, length - span.start)
            var run = TextRun(span)
            if run.color == style.color { run.color = nil }
            guard start < end, run != TextRun(style) else { continue }
            free = end
            if let last = result.last, last.start + last.length == start, TextRun(last) == run {
                result.removeLast()
                result.append(TextSpan(start: last.start, length: end - last.start, isBold: run.isBold,
                                       isItalic: run.isItalic, isUnderlined: run.isUnderlined, color: run.color))
            } else {
                result.append(TextSpan(start: start, length: end - start, isBold: run.isBold, isItalic: run.isItalic,
                                       isUnderlined: run.isUnderlined, color: run.color))
            }
        }
        return result
    }

    // MARK: Lists

    /// Lets the wrapped lines of list items start under their text. Changes nothing that is right already.
    public static func alignListItems(in string: NSMutableAttributedString) {
        let text = string.string as NSString
        var position = 0
        while position < text.length {
            let paragraph = text.paragraphRange(for: NSRange(location: position, length: 0))
            position = NSMaxRange(paragraph)
            let start = text.substring(with: NSRange(location: paragraph.location, length: min(paragraph.length, 6)))
            var indent: CGFloat = 0
            if let marker = ListMarker(startOf: start) {
                let line = CTLineCreateWithAttributedString(string.attributedSubstring(
                    from: NSRange(location: paragraph.location, length: marker.length)) as CFAttributedString)
                indent = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            }
            var isRight = true
            string.enumerateAttribute(.paragraphStyle, in: paragraph) { value, _, stop in
                guard abs(((value as? NSParagraphStyle)?.headIndent ?? 0) - indent) > 0.001 else { return }
                isRight = false
                stop.pointee = true
            }
            guard !isRight, let old = string.attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil)
                as? NSParagraphStyle, let new = old.mutableCopy() as? NSMutableParagraphStyle else { continue }
            new.headIndent = indent
            string.addAttribute(.paragraphStyle, value: new, range: paragraph)
        }
    }

    /// How far a line of `string` that starts at `location` is moved in.
    private static func indent(ofLineAt location: Int, in string: NSAttributedString) -> CGFloat {
        guard location < string.length, (string.string as NSString)
            .paragraphRange(for: NSRange(location: location, length: 0)).location != location else { return 0 }
        return (string.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle)?.headIndent ?? 0
    }

    // MARK: Lines

    /// Height a text needs in a box `width` points wide. Padding is part of both.
    public static func height(of text: String, style: TextStyle, spans: [TextSpan] = [], width: CGFloat) -> CGFloat {
        let count = lines(of: attributedString(text, style: style, color: .black, spans: spans),
                          width: width - style.padding * 2).count
        return CGFloat(count) * lineHeight(for: style) + style.padding * 2
    }

    public static func height(for box: TextBox, width: CGFloat) -> CGFloat {
        height(of: box.text, style: box.style, spans: box.spans, width: width)
    }

    /// One range per drawn line, line breaks not included. Empty text has one empty line.
    static func lines(of string: NSAttributedString, width: CGFloat) -> [NSRange] {
        let text = string.string as NSString
        var result: [NSRange] = []
        var position = 0, endsWithBreak = true
        while position < text.length {
            var end = 0, contentsEnd = 0
            text.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: position, length: 0))
            endsWithBreak = contentsEnd < end
            let paragraph = NSRange(location: position, length: contentsEnd - position)
            if paragraph.length == 0 {
                result.append(paragraph)
            } else {
                let typesetter = CTTypesetterCreateWithAttributedString(
                    string.attributedSubstring(from: paragraph) as CFAttributedString)
                // The first line may differ from the others, which are all the same.
                let first = indent(ofLineAt: position, in: string)
                let hanging = paragraph.length > 1 ? indent(ofLineAt: position + 1, in: string) : 0
                var start = 0
                while start < paragraph.length {
                    let room = Double(max(1, width - (start == 0 ? first : hanging)))
                    let length = min(max(1, CTTypesetterSuggestLineBreak(typesetter, start, room)),
                                     paragraph.length - start)
                    result.append(NSRange(location: position + start, length: length))
                    start += length
                }
            }
            position = end
        }
        if endsWithBreak { result.append(NSRange(location: text.length, length: 0)) }
        return result
    }

    /// Start of the paragraph whose checkbox is at `point`, in page space. `reach` makes it easier
    /// to hit on its free side.
    public static func checkbox(at point: CGPoint, of item: PageItem, reach: CGFloat) -> Int? {
        guard let placement = Self.placement(for: item, onDarkPaper: false) else { return nil }
        let place = point.applying(item.rotationTransform.inverted())
        guard placement.frame.insetBy(dx: -reach, dy: 0).contains(place) else { return nil }
        let style = placement.style, string = placement.attributedText, text = string.string as NSString
        let width = max(1, placement.frame.width - style.padding * 2), lineHeight = Self.lineHeight(for: style)
        let lines = Self.lines(of: string, width: width)
        let row = Int(((place.y - placement.textFrame.minY - style.padding) / lineHeight).rounded(.down))
        guard lines.indices.contains(row), lines[row].length > 0 else { return nil }
        let range = lines[row]
        guard text.paragraphRange(for: NSRange(location: range.location, length: 0)).location == range.location,
              let marker = ListMarker(startOf: text.substring(with: NSRange(location: range.location, length: min(range.length, 6)))),
              case .box = marker else { return nil }
        func length(_ part: NSRange) -> CGFloat {
            let line = CTLineCreateWithAttributedString(string.attributedSubstring(from: part) as CFAttributedString)
            return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
        }
        let flush: CGFloat = switch style.alignment {
        case .leading: 0
        case .center: 0.5
        case .trailing: 1
        }
        let left = placement.frame.minX + style.padding + (width - length(range)) * flush
        let box = length(NSRange(location: range.location, length: min(marker.length, range.length)))
        return place.x >= left - reach && place.x <= left + box + 2 ? range.location : nil
    }

    /// Draws into a context with y pointing down. `visible` is in the same space as the frame.
    /// `color` replaces all colours of the text.
    static func draw(_ placement: TextPlacement, color: InkColor? = nil, offset: CGVector = .zero,
                     visible: CGRect, in context: CGContext) {
        guard !placement.text.isEmpty else { return }
        let style = placement.style, frame = placement.frame
        let string: NSAttributedString
        if let color {
            let spans = placement.spans.map {
                TextSpan(start: $0.start, length: $0.length, isBold: $0.isBold, isItalic: $0.isItalic,
                         isUnderlined: $0.isUnderlined)
            }
            string = attributedString(placement.text, style: style, color: color, spans: spans)
        } else {
            string = placement.attributedText
        }
        let lineHeight = Self.lineHeight(for: style)
        let width = max(1, frame.width - style.padding * 2)
        let lines = Self.lines(of: string, width: width)
        let height = CGFloat(lines.count) * lineHeight + style.padding * 2
        let top = placement.isCenteredVertically ? max(0, (frame.height - height) / 2) : 0
        let flush: CGFloat = switch style.alignment {
        case .leading: 0
        case .center: 0.5
        case .trailing: 1
        }

        context.saveGState()
        context.clip(to: frame)
        for (i, range) in lines.enumerated() where range.length > 0 {
            let bottom = frame.minY + top + style.padding + CGFloat(i + 1) * lineHeight
            guard bottom + lineHeight > visible.minY, bottom - lineHeight * 2 < visible.maxY else { continue }
            let line = CTLineCreateWithAttributedString(
                string.attributedSubstring(from: range) as CFAttributedString)
            let used = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)
                - CTLineGetTrailingWhitespaceWidth(line))
            var descender: CGFloat = 0
            string.enumerateAttribute(.font, in: range) { value, _, _ in
                if let font = value as? UIFont { descender = min(descender, font.descender) }
            }
            let indent = Self.indent(ofLineAt: range.location, in: string)
            // Text views put spare height above the letters.
            drawUpright(line, at: CGPoint(x: frame.minX + style.padding + indent + (width - indent - used) * flush + offset.dx,
                                          y: bottom + descender + offset.dy), in: context)
        }
        context.restoreGState()
    }
}
