import CoreContracts
import CoreGraphics

/// Crop outlines are stored as 0...1 across the uncropped image.
enum CropMath {
    /// Nil for fewer than three points, which means no crop.
    static func bounds(of crop: [CGPoint]) -> CGRect? {
        guard crop.count >= 3 else { return nil }
        return crop.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    static func place(_ unit: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + unit.x * rect.width, y: rect.minY + unit.y * rect.height)
    }

    static func place(_ unit: CGRect, in rect: CGRect) -> CGRect {
        CGRect(origin: place(unit.origin, in: rect),
               size: CGSize(width: unit.width * rect.width, height: unit.height * rect.height))
    }

    /// Points outside the image land on its edge.
    static func unit(_ point: CGPoint, in rect: CGRect) -> CGPoint {
        guard rect.width > 0, rect.height > 0 else { return .zero }
        return CGPoint(x: min(max((point.x - rect.minX) / rect.width, 0), 1),
                       y: min(max((point.y - rect.minY) / rect.height, 0), 1))
    }

    static func corners(of unit: CGRect) -> [CGPoint] {
        [CGPoint(x: unit.minX, y: unit.minY), CGPoint(x: unit.maxX, y: unit.minY),
         CGPoint(x: unit.maxX, y: unit.maxY), CGPoint(x: unit.minX, y: unit.maxY)]
    }

    /// The crop to store for a rectangle. Empty when it keeps everything.
    static func crop(for unit: CGRect) -> [CGPoint] {
        let isWhole = unit.minX < 0.002 && unit.minY < 0.002 && unit.maxX > 0.998 && unit.maxY > 0.998
        return isWhole ? [] : corners(of: unit)
    }

    /// Moves one corner (clockwise from the top left) or, with nil, the whole rectangle.
    static func moved(_ unit: CGRect, corner: Int?, by delta: CGVector) -> CGRect {
        let least: CGFloat = 0.05
        guard let corner else {
            return CGRect(x: min(max(unit.minX + delta.dx, 0), 1 - unit.width),
                          y: min(max(unit.minY + delta.dy, 0), 1 - unit.height),
                          width: unit.width, height: unit.height)
        }
        var left = unit.minX, right = unit.maxX, top = unit.minY, bottom = unit.maxY
        if corner == 0 || corner == 3 {
            left = min(max(left + delta.dx, 0), right - least)
        } else {
            right = max(min(right + delta.dx, 1), left + least)
        }
        if corner < 2 {
            top = min(max(top + delta.dy, 0), bottom - least)
        } else {
            bottom = max(min(bottom + delta.dy, 1), top + least)
        }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// Largest rectangle with the proportions of `size` in the middle of `area`.
    static func fit(_ size: CGSize, in area: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0, area.width > 0, area.height > 0 else { return area }
        let scale = min(area.width / size.width, area.height / size.height)
        let width = size.width * scale, height = size.height * scale
        return CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
    }
}
