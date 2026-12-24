import CoreGraphics

/// A paper format, in points at 72 per inch.
public struct PageSize: Hashable, Sendable, Identifiable {
    public let name: String
    public let portrait: CGSize

    public var id: String { name }

    private init(_ name: String, _ width: CGFloat, _ height: CGFloat) {
        self.name = name
        portrait = CGSize(width: min(width, height), height: max(width, height))
    }

    public func size(landscape: Bool = false) -> CGSize {
        landscape ? CGSize(width: portrait.height, height: portrait.width) : portrait
    }

    /// GoodNotes does not publish its size. This is the 6.32 x 8.17 inch figure users report.
    public static let standard = PageSize("Standard", 455.04, 588.45)
    public static let a3 = PageSize("A3", 841.89, 1190.55)
    public static let a4 = PageSize("A4", 595.28, 841.89)
    public static let a5 = PageSize("A5", 419.53, 595.28)
    public static let a6 = PageSize("A6", 297.64, 419.53)
    public static let a7 = PageSize("A7", 209.76, 297.64)
    public static let letter = PageSize("Letter", 612, 792)
    public static let tabloid = PageSize("Tabloid", 792, 1224)

    public static let presets = [standard, a3, a4, a5, a6, a7, letter, tabloid]

    /// Sides are limited to 100...3000 points. The longer one becomes the portrait height.
    public static func custom(width: CGFloat, height: CGFloat) -> PageSize {
        PageSize("Custom", min(max(width, 100), 3000), min(max(height, 100), 3000))
    }
}
