import CoreGraphics
import Foundation

/// Something placed on the page that is not ink. Drawn above the paper and below all ink.
public struct PageItem: Identifiable, Equatable, Sendable, Codable {
    public enum Content: Equatable, Sendable, Codable {
        case text(TextBox)
        case image(ImageItem)
        case shape(ShapeItem)
        case stickyNote(StickyNote)
    }

    public let id: ItemID
    /// Page space, before rotation.
    public let frame: CGRect
    /// Radians, clockwise, around the centre of `frame`.
    public let rotation: CGFloat
    public let content: Content

    public init(id: ItemID = ItemID(), frame: CGRect, rotation: CGFloat = 0, content: Content) {
        self.id = id
        self.frame = frame
        self.rotation = rotation
        self.content = content
    }

    /// Maps the unrotated frame to where it is drawn.
    public var rotationTransform: CGAffineTransform {
        CGAffineTransform(translationX: frame.midX, y: frame.midY)
            .rotated(by: rotation)
            .translatedBy(x: -frame.midX, y: -frame.midY)
    }

    /// Bounds after rotation. Shadows and line widths are not included.
    public var bounds: CGRect { frame.applying(rotationTransform) }

    public func with(frame: CGRect? = nil, rotation: CGFloat? = nil, content: Content? = nil) -> PageItem {
        PageItem(id: id, frame: frame ?? self.frame, rotation: rotation ?? self.rotation,
                 content: content ?? self.content)
    }
}

public enum ItemLink: Hashable, Sendable, Codable {
    case page(PageID)
    case url(URL)
}

public struct TextStyle: Hashable, Sendable, Codable {
    public enum Alignment: UInt8, Sendable, Codable, CaseIterable {
        case leading = 1
        case center = 2
        case trailing = 3
    }

    /// Family name. Nil is the system font.
    public var fontFamily: String?
    /// Page points.
    public var size: CGFloat
    public var isBold: Bool
    public var isItalic: Bool
    public var isUnderlined: Bool
    public var color: InkColor
    public var alignment: Alignment
    public var background: InkColor?
    public var borderColor: InkColor?
    public var borderWidth: CGFloat
    public var cornerRadius: CGFloat
    public var padding: CGFloat
    public var hasShadow: Bool
    /// Distance between baselines, for text that follows printed lines. Nil fits the font,
    /// and a font too big for it wins.
    public var lineHeight: CGFloat?

    public init(fontFamily: String? = nil, size: CGFloat = 16, isBold: Bool = false,
                isItalic: Bool = false, isUnderlined: Bool = false, color: InkColor = .black,
                alignment: Alignment = .leading, background: InkColor? = nil,
                borderColor: InkColor? = nil, borderWidth: CGFloat = 1, cornerRadius: CGFloat = 0,
                padding: CGFloat = 6, hasShadow: Bool = false, lineHeight: CGFloat? = nil) {
        self.fontFamily = fontFamily
        self.size = size
        self.isBold = isBold
        self.isItalic = isItalic
        self.isUnderlined = isUnderlined
        self.color = color
        self.alignment = alignment
        self.background = background
        self.borderColor = borderColor
        self.borderWidth = borderWidth
        self.cornerRadius = cornerRadius
        self.padding = padding
        self.hasShadow = hasShadow
        self.lineHeight = lineHeight
    }
}

/// Part of a text that looks different from its box. Font, size and line height stay those of the box.
public struct TextSpan: Hashable, Sendable, Codable {
    /// In UTF-16 units, like `NSRange`.
    public let start: Int
    public let length: Int
    /// These replace the box's own settings, also when false.
    public let isBold: Bool
    public let isItalic: Bool
    public let isUnderlined: Bool
    /// Nil is the colour of the box.
    public let color: InkColor?

    public init(start: Int, length: Int, isBold: Bool, isItalic: Bool, isUnderlined: Bool, color: InkColor? = nil) {
        self.start = start
        self.length = length
        self.isBold = isBold
        self.isItalic = isItalic
        self.isUnderlined = isUnderlined
        self.color = color
    }
}

/// `style` covers the whole box, except where a span says otherwise.
/// List items are paragraphs that start with a marker, such as "\u{2022} ", "1. " or "\u{25CB} ", kept in the text.
public struct TextBox: Hashable, Sendable, Codable {
    public let text: String
    public let style: TextStyle
    public let link: ItemLink?
    /// Sorted, within the text, and never overlapping.
    public let spans: [TextSpan]

    private enum CodingKeys: CodingKey { case text, style, link, spans }

    public init(text: String, style: TextStyle = TextStyle(), link: ItemLink? = nil, spans: [TextSpan] = []) {
        self.text = text
        self.style = style
        self.link = link
        self.spans = spans
    }
}

extension TextBox {
    /// Stickers saved before spans existed have none.
    public init(from decoder: any Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        self.init(text: try saved.decode(String.self, forKey: .text),
                  style: try saved.decode(TextStyle.self, forKey: .style),
                  link: try saved.decodeIfPresent(ItemLink.self, forKey: .link),
                  spans: try saved.decodeIfPresent([TextSpan].self, forKey: .spans) ?? [])
    }
}

public struct ImageItem: Hashable, Sendable, Codable {
    public let asset: PageAsset
    /// Outline to keep, 0...1 in both directions of the uncropped image. Empty keeps everything.
    /// The item's `frame` always covers the uncropped image.
    public let crop: [CGPoint]

    public init(asset: PageAsset, crop: [CGPoint] = []) {
        self.asset = asset
        self.crop = crop
    }
}

public struct ShapeItem: Hashable, Sendable, Codable {
    /// Raw values are persisted. Never renumber or reuse one.
    public enum Kind: UInt8, Sendable, Codable, CaseIterable {
        case rectangle = 1
        case ellipse = 2
        case triangle = 3
        case diamond = 4
        case line = 5
        case arrow = 6
        case curvedArrow = 7
    }

    public let kind: Kind
    public let color: InkColor
    public let width: CGFloat
    public let pattern: StrokePattern
    public let fill: InkColor?
    public let text: TextBox?
    /// Lines only: which end sits where, 0...1 within `frame`.
    public let start: CGPoint
    public let end: CGPoint
    /// Items the ends are attached to. They follow when those items move.
    public let startItem: ItemID?
    public let endItem: ItemID?

    public init(kind: Kind, color: InkColor = .black, width: CGFloat = 1.5,
                pattern: StrokePattern = .solid, fill: InkColor? = nil, text: TextBox? = nil,
                start: CGPoint = .zero, end: CGPoint = CGPoint(x: 1, y: 1),
                startItem: ItemID? = nil, endItem: ItemID? = nil) {
        self.kind = kind
        self.color = color
        self.width = width
        self.pattern = pattern
        self.fill = fill
        self.text = text
        self.start = start
        self.end = end
        self.startItem = startItem
        self.endItem = endItem
    }

    public var isConnector: Bool { kind == .line || kind == .arrow || kind == .curvedArrow }
}

/// Ink written on an open note is ordinary page ink, which the editor moves along with the note.
/// Collapsing the note takes that ink off the page and keeps it here.
public struct StickyNote: Hashable, Sendable, Codable {
    public var color: InkColor
    public var text: TextBox
    public var isCollapsed: Bool
    /// Only for a collapsed note. Measured from the top left corner of the unrotated note.
    public var ink: [Stroke]

    public init(color: InkColor, text: TextBox = TextBox(text: ""), isCollapsed: Bool = false,
                ink: [Stroke] = []) {
        self.ink = ink
        self.color = color
        self.text = text
        self.isCollapsed = isCollapsed
    }
}
