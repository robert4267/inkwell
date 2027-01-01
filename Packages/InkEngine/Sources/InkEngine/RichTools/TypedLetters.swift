import CoreContracts
import CoreText
import UIKit

/// Roughly where the letters of a text box are. Good enough to tell what a scribble covers.
enum TypedLetters {
    /// Page points between places along a line.
    private static let spacing: CGFloat = 3

    /// Places spread evenly over the letters, in page space. Empty when nothing is typed.
    static func places(of box: TextBox, in item: PageItem) -> [CGPoint] {
        let style = box.style, frame = item.frame, place = item.rotationTransform
        let font = Self.font(for: style)
        let lineHeight = max(font.lineHeight, style.lineHeight ?? 0)
        let width = max(1, frame.width - style.padding * 2)
        var result: [CGPoint] = []
        for (i, length) in lengths(of: box.text, font: font, width: width).enumerated() where length > 0 {
            let spare = max(0, width - length)
            let left: CGFloat = switch style.alignment {
            case .leading: frame.minX + style.padding
            case .center: frame.minX + style.padding + spare / 2
            case .trailing: frame.minX + style.padding + spare
            }
            // `descender` is negative.
            let baseline = frame.minY + style.padding + CGFloat(i + 1) * lineHeight + font.descender
            let steps = max(1, Int(min(length, width) / spacing))
            for step in 0..<steps {
                let x = left + (CGFloat(step) + 0.5) / CGFloat(steps) * min(length, width)
                for height: CGFloat in [0.15, 0.5, 0.85] {
                    result.append(CGPoint(x: x, y: baseline - font.capHeight * height).applying(place))
                }
            }
        }
        return result
    }

    /// Length of every line. Line breaks fall where they fall on the page, or very near.
    private static func lengths(of text: String, font: UIFont, width: CGFloat) -> [CGFloat] {
        var result: [CGFloat] = []
        for paragraph in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let string = NSAttributedString(string: String(paragraph), attributes: [.font: font])
            guard string.length > 0 else {
                result.append(0)
                continue
            }
            let typesetter = CTTypesetterCreateWithAttributedString(string as CFAttributedString)
            var start = 0
            while start < string.length {
                let count = min(max(1, CTTypesetterSuggestLineBreak(typesetter, start, Double(width))), string.length - start)
                let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
                result.append(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)))
                start += count
            }
        }
        return result
    }

    private static func font(for style: TextStyle) -> UIFont {
        let size = max(style.size, 1)
        guard let family = style.fontFamily else {
            return .systemFont(ofSize: size, weight: style.isBold ? .bold : .regular)
        }
        return UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: family]), size: size)
    }
}
