import CoreGraphics
import Foundation

/// Raw values are persisted. Never renumber or reuse one.
public enum PaperColor: UInt8, Sendable, Codable, CaseIterable {
    case white = 1
    case cream = 2
    case dark = 3

    public var color: InkColor {
        switch self {
        case .white: InkColor(red: 1, green: 1, blue: 1)
        case .cream: InkColor(red: 0.98, green: 0.96, blue: 0.90)
        case .dark: InkColor(red: 0.11, green: 0.11, blue: 0.12)
        }
    }
}

/// Bytes of an imported image or PDF. The data never changes, so equality compares IDs only.
public struct PageAsset: Identifiable, Hashable, Sendable, Codable {
    public enum Kind: UInt8, Sendable, Codable {
        case image = 1
        case pdf = 2
    }

    public let id: AssetID
    public let kind: Kind
    public let data: Data

    public init(id: AssetID = AssetID(), kind: Kind, data: Data) {
        self.id = id
        self.kind = kind
        self.data = data
    }

    public static func == (a: PageAsset, b: PageAsset) -> Bool { a.id == b.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// What is printed on the paper.
public struct PaperTemplate: Hashable, Sendable, Codable {
    /// Raw values are persisted. Never renumber or reuse one.
    public enum Kind: UInt8, Sendable, Codable, CaseIterable {
        case blank = 1
        case dotted = 2
        case squared = 3
        case ruledNarrow = 4
        case ruledWide = 5
        case cornell = 6
        case music = 7
        case dailyPlanner = 8
        case weeklyPlanner = 9
        case monthlyPlanner = 10
        /// Uses `asset`.
        case imported = 11
    }

    public let kind: Kind
    /// Nil uses the page's `PaperColor`.
    public let background: InkColor?
    /// Nil picks a quiet colour that suits the background.
    public let lineColor: InkColor?
    public let asset: PageAsset?

    public init(kind: Kind, background: InkColor? = nil, lineColor: InkColor? = nil,
                asset: PageAsset? = nil) {
        self.kind = kind
        self.background = background
        self.lineColor = lineColor
        self.asset = asset
    }

    public static let blank = PaperTemplate(kind: .blank)
}

/// Everything about a page's paper that can be changed later and undone.
public struct Paper: Hashable, Sendable, Codable {
    public let color: PaperColor
    public let template: PaperTemplate

    public init(color: PaperColor = .white, template: PaperTemplate = .blank) {
        self.color = color
        self.template = template
    }

    public var background: InkColor { template.background ?? color.color }
    /// Default-coloured ink is drawn light on dark paper.
    public var isDark: Bool { background.luminance < 0.4 }
}

/// Writing lines of a template, for the zoom window and page-wide typing.
public struct LineGrid: Equatable, Sendable {
    /// Page y of the first line.
    public let firstLine: CGFloat
    /// Distance between lines.
    public let spacing: CGFloat
    public let leftMargin: CGFloat
    public let rightMargin: CGFloat

    public init(firstLine: CGFloat, spacing: CGFloat, leftMargin: CGFloat, rightMargin: CGFloat) {
        self.firstLine = firstLine
        self.spacing = spacing
        self.leftMargin = leftMargin
        self.rightMargin = rightMargin
    }
}
