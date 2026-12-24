import CoreContracts
import CoreGraphics
import Foundation

/// Applies one page-space transform to ink and items.
struct ElementTransform {
    let affine: CGAffineTransform
    /// Line widths follow this.
    let scale: CGFloat
    private let isMirrored: Bool
    private let isOnlyMove: Bool

    /// Nil for a transform that would flatten everything.
    init?(_ affine: CGAffineTransform) {
        let area = affine.a * affine.d - affine.b * affine.c
        guard area.isFinite, abs(area) > 1e-9, affine.tx.isFinite, affine.ty.isFinite else { return nil }
        self.affine = affine
        scale = abs(area).squareRoot()
        isMirrored = area < 0
        isOnlyMove = affine.a == 1 && affine.b == 0 && affine.c == 0 && affine.d == 1
    }

    func apply(to stroke: Stroke) -> Stroke {
        // The rotation closest to the transform. Mirroring also reverses the pencil's angles.
        let turn = isMirrored ? atan2(affine.b + affine.c, affine.a - affine.d)
            : atan2(affine.b - affine.c, affine.a + affine.d)
        let offset = Float(turn), direction: Float = isMirrored ? -1 : 1
        let points = stroke.points.map { p in
            let place = p.location.applying(affine)
            return StrokePoint(x: Float(place.x), y: Float(place.y), force: p.force, altitude: p.altitude,
                               azimuth: direction * p.azimuth + offset,
                               rollAngle: direction * p.rollAngle + offset, timestamp: p.timestamp)
        }
        let isSameSize = abs(scale - 1) < 1e-6
        return Stroke(id: stroke.id,
                      style: isSameSize ? stroke.style
                          : stroke.style.changing(width: stroke.style.width * Float(scale)),
                      points: points)
    }

    /// Not for connectors, whose ends move one by one. An item cannot be skewed, so a rotated
    /// one takes the nearest rotation and the scale along its own sides.
    func apply(to item: PageItem) -> PageItem {
        if isOnlyMove { return item.with(frame: item.frame.offsetBy(dx: affine.tx, dy: affine.ty)) }
        let linear = CGAffineTransform(a: affine.a, b: affine.b, c: affine.c, d: affine.d, tx: 0, ty: 0)
        let turned = CGAffineTransform(rotationAngle: item.rotation).concatenating(linear)
        var candidates = [turned]
        if isMirrored {
            // Contents are never mirrored. Take the flip that turns the item least.
            candidates = [CGAffineTransform(scaleX: -1, y: 1).concatenating(turned),
                          CGAffineTransform(scaleX: 1, y: -1).concatenating(turned)]
        }
        func extraTurn(_ m: CGAffineTransform) -> CGFloat {
            (atan2(m.b - m.c, m.a + m.d) - item.rotation).remainder(dividingBy: 2 * CGFloat.pi)
        }
        let best = candidates.min { abs(extraTurn($0)) < abs(extraTurn($1)) } ?? turned
        let rotation = item.rotation + extraTurn(best)
        let stretch = best.concatenating(CGAffineTransform(rotationAngle: -rotation))
        let center = CGPoint(x: item.frame.midX, y: item.frame.midY).applying(affine)
        let width = item.frame.width * stretch.a, height = item.frame.height * stretch.d
        return PageItem(id: item.id,
                        frame: CGRect(x: center.x - width / 2, y: center.y - height / 2,
                                      width: width, height: height),
                        rotation: rotation,
                        content: Self.scaled(item.content, x: stretch.a, y: stretch.d, lines: scale))
    }

    /// Text only grows with an even scale. Stretched sideways it keeps its size and reflows.
    static func scaled(_ content: PageItem.Content, x: CGFloat, y: CGFloat,
                       lines: CGFloat) -> PageItem.Content {
        let isEven = abs(x - y) <= 0.01 * max(x, y)
        let textScale = isEven && abs(x - 1) > 1e-6 ? x : 1
        switch content {
        case .image:
            return content
        case .text(let box):
            return .text(box.scaled(by: textScale))
        case .stickyNote(let note):
            var new = note
            new.text = note.text.scaled(by: textScale)
            if textScale != 1, let grow = ElementTransform(CGAffineTransform(scaleX: textScale, y: textScale)) {
                new.ink = note.ink.map(grow.apply(to:))
            }
            return .stickyNote(new)
        case .shape(let shape):
            let lineScale = abs(lines - 1) > 1e-6 ? lines : 1
            return .shape(shape.changing(width: shape.width * lineScale,
                                     text: shape.text.map { $0.scaled(by: textScale) }))
        }
    }
}

extension InkStyle {
    func changing(color: InkColor? = nil, width: Float? = nil) -> InkStyle {
        InkStyle(tool: tool, color: color ?? self.color, width: width ?? self.width, pattern: pattern,
                 tipSharpness: tipSharpness, pressureSensitivity: pressureSensitivity,
                 tipFlatness: tipFlatness, stabilization: stabilization,
                 reactsToRoll: reactsToRoll, adjustsWidthBySpeed: adjustsWidthBySpeed)
    }
}

extension TextBox {
    func scaled(by scale: CGFloat) -> TextBox {
        guard scale != 1 else { return self }
        var style = self.style
        style.size *= scale
        style.padding *= scale
        style.borderWidth *= scale
        style.cornerRadius *= scale
        return TextBox(text: text, style: style, link: link, spans: spans)
    }

    func recolored(_ color: InkColor) -> TextBox {
        var style = self.style
        style.color = color
        let plain = spans.map {
            TextSpan(start: $0.start, length: $0.length, isBold: $0.isBold, isItalic: $0.isItalic,
                     isUnderlined: $0.isUnderlined)
        }
        return TextBox(text: text, style: style, link: link, spans: plain)
    }
}

extension ShapeItem {
    func changing(color: InkColor? = nil, width: CGFloat? = nil, text: TextBox?) -> ShapeItem {
        ShapeItem(kind: kind, color: color ?? self.color, width: width ?? self.width, pattern: pattern,
                  fill: fill, text: text, start: start, end: end, startItem: startItem, endItem: endItem)
    }
}
