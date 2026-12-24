import CoreContracts
import CoreGraphics
import CoreText
import UIKit

/// Where an item's text goes and how it looks.
public struct TextPlacement: Sendable {
    public let text: String
    /// Unrotated page space, padding included. Text never leaves it.
    public let frame: CGRect
    public let style: TextStyle
    /// `style.color` after adapting to what lies behind it.
    public let color: InkColor
    public let isCenteredVertically: Bool

    /// Where a text view of the right height goes. Taller than `frame` when the text does not fit.
    public var textFrame: CGRect {
        let height = TextLayout.height(of: text, style: style, width: frame.width)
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
/// - `attributedText` = `attributedString(_:style:color:)`, `typingAttributes` = `attributes(for:color:)`.
/// - `adjustsFontForContentSizeCategory` = false.
public enum TextLayout {
    static let coreTextColor = NSAttributedString.Key(kCTForegroundColorAttributeName as String)

    /// Nil for items that show no text: images, lines, arrows, collapsed notes, shapes without text.
    public static func placement(for item: PageItem, onDarkPaper dark: Bool) -> TextPlacement? {
        switch item.content {
        case .text(let box):
            return TextPlacement(text: box.text, frame: item.frame, style: box.style,
                                 color: color(box.style.color, on: box.style.background, darkPaper: dark),
                                 isCenteredVertically: false)
        case .shape(let shape):
            guard let box = shape.text, let area = ShapeGeometry.textArea(shape.kind, in: item.frame)
            else { return nil }
            var style = box.style
            style.alignment = .center
            return TextPlacement(text: box.text, frame: area, style: style,
                                 color: color(style.color, on: shape.fill, darkPaper: dark),
                                 isCenteredVertically: true)
        case .stickyNote(let note):
            guard !note.isCollapsed else { return nil }
            var style = note.text.style
            style.padding = max(style.padding, 12)
            return TextPlacement(text: note.text.text, frame: item.frame, style: style,
                                 color: color(style.color, on: note.color, darkPaper: dark),
                                 isCenteredVertically: false)
        case .image:
            return nil
        }
    }

    /// Text keeps its colour on a light fill, and follows the paper when there is no fill.
    private static func color(_ color: InkColor, on fill: InkColor?, darkPaper: Bool) -> InkColor {
        guard let fill, fill.alpha >= 0.5 else { return color.adapted(toDarkPaper: darkPaper) }
        return fill.luminance < 0.4 ? color.adapted(toDarkPaper: true) : color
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

    public static func attributes(for style: TextStyle, color: InkColor) -> [NSAttributedString.Key: Any] {
        let font = Self.font(for: style)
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
            .font: font, .paragraphStyle: paragraph,
            .foregroundColor: UIColor(cgColor: color.cgColor), coreTextColor: color.cgColor,
        ]
        if style.isUnderlined { result[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        return result
    }

    public static func attributedString(_ text: String, style: TextStyle, color: InkColor) -> NSAttributedString {
        NSAttributedString(string: text, attributes: attributes(for: style, color: color))
    }

    // MARK: Lines

    /// Height a text needs in a box `width` points wide. Padding is part of both.
    public static func height(of text: String, style: TextStyle, width: CGFloat) -> CGFloat {
        let count = lines(of: attributedString(text, style: style, color: .black),
                          width: width - style.padding * 2).count
        return CGFloat(count) * lineHeight(for: style) + style.padding * 2
    }

    public static func height(for box: TextBox, width: CGFloat) -> CGFloat {
        height(of: box.text, style: box.style, width: width)
    }

    /// One range per drawn line, line breaks not included. Empty text has one empty line.
    static func lines(of string: NSAttributedString, width: CGFloat) -> [NSRange] {
        let text = string.string as NSString
        let width = Double(max(1, width))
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
                var start = 0
                while start < paragraph.length {
                    let length = min(max(1, CTTypesetterSuggestLineBreak(typesetter, start, width)),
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

    /// Draws into a context with y pointing down. `visible` is in the same space as the frame.
    static func draw(_ placement: TextPlacement, color: InkColor, offset: CGVector = .zero,
                     visible: CGRect, in context: CGContext) {
        guard !placement.text.isEmpty else { return }
        let style = placement.style, frame = placement.frame
        let string = attributedString(placement.text, style: style, color: color)
        let font = Self.font(for: style)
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
            // Text views put spare height above the letters.
            drawUpright(line, at: CGPoint(x: frame.minX + style.padding + (width - used) * flush + offset.dx,
                                          y: bottom + font.descender + offset.dy), in: context)
        }
        context.restoreGState()
    }
}
