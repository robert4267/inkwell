import CoreContracts
import CoreGraphics
import CoreText
import UIKit

/// Draws the few marks templates are made of. Straight lines land on whole pixels, in page
/// coordinates, so every tile agrees on where they are.
struct TemplatePen {
    enum Tone { case line, strong, label, wash, margin }
    enum Anchor { case left, center }

    let context: CGContext
    let rect: CGRect
    let scale: CGFloat
    private let background: InkColor
    private let tint: InkColor
    private let isCustom: Bool

    init(paper: Paper, rect: CGRect, scale: CGFloat, context: CGContext) {
        self.context = context
        self.rect = rect
        self.scale = scale
        background = paper.background
        isCustom = paper.template.lineColor != nil
        tint = paper.template.lineColor
            ?? (paper.isDark ? .white : InkColor(red: 0.16, green: 0.20, blue: 0.30))
    }

    /// Opaque, so crossings are no darker than the lines.
    private func color(_ tone: Tone) -> CGColor {
        let amount: Float = switch tone {
        case .line: isCustom ? 1 : 0.27
        case .strong: isCustom ? 1 : 0.5
        case .label: isCustom ? 1 : 0.68
        case .wash: 0.08
        case .margin: isCustom ? 1 : 0.6
        }
        let tint = tone == .margin && !isCustom ? InkColor(red: 0.87, green: 0.30, blue: 0.30) : self.tint
        let a = amount * tint.alpha
        func mix(_ from: Float, _ to: Float) -> Float { from + (to - from) * a }
        return InkColor(red: mix(background.red, tint.red), green: mix(background.green, tint.green),
                        blue: mix(background.blue, tint.blue)).cgColor
    }

    private func thickness(_ tone: Tone) -> CGFloat {
        max(1, ((tone == .strong ? 1 : 0.6) * scale).rounded()) / scale
    }

    private func snap(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }

    func horizontal(_ y: CGFloat, from x0: CGFloat, to x1: CGFloat, _ tone: Tone = .line) {
        let width = thickness(tone), left = snap(x0)
        fill(CGRect(x: left, y: snap(y - width / 2), width: snap(x1) - left, height: width), tone)
    }

    func vertical(_ x: CGFloat, from y0: CGFloat, to y1: CGFloat, _ tone: Tone = .line) {
        let width = thickness(tone), top = snap(y0)
        fill(CGRect(x: snap(x - width / 2), y: top, width: width, height: snap(y1) - top), tone)
    }

    private func fill(_ mark: CGRect, _ tone: Tone) {
        guard mark.intersects(rect) else { return }
        context.setFillColor(color(tone))
        context.fill(mark)
    }

    func band(_ area: CGRect, radius: CGFloat) {
        guard area.intersects(rect) else { return }
        context.setFillColor(color(.wash))
        context.addPath(roundedPath(area, radius: radius))
        context.fillPath()
    }

    func outline(_ area: CGRect, radius: CGFloat, _ tone: Tone = .strong) {
        guard area.insetBy(dx: -1, dy: -1).intersects(rect) else { return }
        let width = thickness(.line)
        let x = snap(area.minX), y = snap(area.minY)
        let box = CGRect(x: x, y: y, width: snap(area.maxX) - x, height: snap(area.maxY) - y)
        context.setStrokeColor(color(tone))
        context.setLineWidth(width)
        context.addPath(roundedPath(box.insetBy(dx: width / 2, dy: width / 2), radius: radius))
        context.strokePath()
    }

    func oval(_ area: CGRect, _ tone: Tone) {
        guard area.insetBy(dx: -1, dy: -1).intersects(rect) else { return }
        context.setStrokeColor(color(tone))
        context.setLineWidth(thickness(.line))
        context.strokeEllipse(in: area)
    }

    /// Lines at any angle. One path, so crossings are no darker than the lines.
    func segments(_ lines: [(CGPoint, CGPoint)], _ tone: Tone = .line) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineCap(.round)
        for (from, to) in lines {
            let box = CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(to.x - from.x),
                             height: abs(to.y - from.y))
            guard box.insetBy(dx: -1, dy: -1).intersects(rect) else { continue }
            context.move(to: from)
            context.addLine(to: to)
        }
        context.setStrokeColor(color(tone))
        context.setLineWidth(thickness(.line))
        context.strokePath()
    }

    /// Dots at every crossing of the two rows of positions. Rows are `spacing` apart unless given.
    func dots(x: (first: CGFloat, count: Int), y: (first: CGFloat, count: Int), spacing: CGFloat,
              rowSpacing: CGFloat? = nil) {
        let rowSpacing = rowSpacing ?? spacing
        let radius: CGFloat = 0.65
        func visible(_ first: CGFloat, _ count: Int, _ spacing: CGFloat, _ low: CGFloat, _ high: CGFloat) -> Range<Int> {
            let from = max(0, Int(((low - radius - first) / spacing).rounded(.up)))
            let to = min(count - 1, Int(((high + radius - first) / spacing).rounded(.down)))
            return from <= to ? from..<(to + 1) : 0..<0
        }
        let columns = visible(x.first, x.count, spacing, rect.minX, rect.maxX)
        for row in visible(y.first, y.count, rowSpacing, rect.minY, rect.maxY) {
            for column in columns {
                context.addEllipse(in: CGRect(x: x.first + CGFloat(column) * spacing - radius,
                                              y: y.first + CGFloat(row) * rowSpacing - radius,
                                              width: radius * 2, height: radius * 2))
            }
        }
        context.setFillColor(color(.strong))
        context.fillPath()
    }

    private func line(_ text: String, size: CGFloat, bold: Bool) -> CTLine {
        let font = UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: font,
            TextLayout.coreTextColor: color(.label),
        ]) as CFAttributedString)
    }

    func width(of text: String, size: CGFloat, bold: Bool = false) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(line(text, size: size, bold: bold), nil, nil, nil))
    }

    func label(_ text: String, at point: CGPoint, size: CGFloat, bold: Bool = false,
               _ anchor: Anchor = .left) {
        guard point.y + size > rect.minY, point.y - size * 1.5 < rect.maxY else { return }
        let line = self.line(text, size: size, bold: bold)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let x: CGFloat = switch anchor {
        case .left: point.x
        case .center: point.x - width / 2
        }
        drawUpright(line, at: CGPoint(x: x, y: point.y), in: context)
    }
}
