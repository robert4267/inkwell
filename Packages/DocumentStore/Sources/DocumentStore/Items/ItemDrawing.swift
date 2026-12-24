import CoreContracts
import CoreGraphics

struct ItemDrawing {
    let context: CGContext
    let scale: CGFloat
    let isDark: Bool

    private static let noteRadius: CGFloat = 3

    /// Built from translucent layers. Core Graphics shadows ignore the page transform, become
    /// bitmaps in PDFs and can differ between tiles.
    private struct Shadow {
        let blur: CGFloat
        /// Straight down the page, however the item is turned.
        let drop: CGFloat
        let strength: CGFloat

        static let note = Shadow(blur: 7, drop: 3, strength: 0.26)
        static let box = Shadow(blur: 5, drop: 2, strength: 0.24)
    }

    static func markerFrame(in frame: CGRect) -> CGRect {
        CGRect(x: frame.minX, y: frame.minY, width: 26, height: 26)
    }

    // MARK: Extent

    static func extent(of item: PageItem) -> CGRect {
        let turn = item.rotationTransform
        var box: CGRect
        switch item.content {
        case .image:
            box = item.bounds
        case .text(let text):
            box = item.bounds
            if text.style.hasShadow, text.style.background != nil {
                box = grow(item.frame, turn, by: .box)
            }
        case .stickyNote(let note):
            box = grow(note.isCollapsed ? markerFrame(in: item.frame) : item.frame, turn, by: .note)
        case .shape(let shape):
            let geometry = ShapeGeometry(shape, in: item.frame)
            var local = geometry.outline.boundingBoxOfPath
            if let head = geometry.head { local = local.union(head.boundingBoxOfPath) }
            let half = max(0, shape.width) / 2
            box = local.insetBy(dx: -half, dy: -half).applying(turn)
        }
        // Antialiasing reaches into the next pixel.
        return box.insetBy(dx: -1, dy: -1)
    }

    private static func grow(_ frame: CGRect, _ turn: CGAffineTransform, by shadow: Shadow) -> CGRect {
        frame.applying(turn).union(frame.insetBy(dx: -shadow.blur, dy: -shadow.blur).applying(turn)
            .offsetBy(dx: 0, dy: shadow.drop))
    }

    // MARK: Drawing

    func draw(_ item: PageItem, in rect: CGRect) {
        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(item.rotationTransform)
        let visible = rect.applying(item.rotationTransform.inverted())
        switch item.content {
        case .text(let box): draw(box, item, visible)
        case .image(let image): draw(image, item.frame)
        case .shape(let shape): draw(shape, item, visible)
        case .stickyNote(let note): draw(note, item, visible)
        }
    }

    private func draw(_ box: TextBox, _ item: PageItem, _ visible: CGRect) {
        let style = box.style
        if let background = style.background {
            if style.hasShadow { draw(.box, under: item.frame, radius: style.cornerRadius, turn: item.rotation) }
            fill(roundedPath(item.frame, radius: style.cornerRadius), background)
        }
        if let placement = TextLayout.placement(for: item, onDarkPaper: isDark) {
            if style.hasShadow, style.background == nil {
                TextLayout.draw(placement, color: InkColor(red: 0, green: 0, blue: 0, alpha: 0.3),
                                offset: CGVector(dx: 0.8, dy: 1.2), visible: visible, in: context)
            }
            TextLayout.draw(placement, color: placement.color, visible: visible, in: context)
        }
        // The border lies inside the frame.
        let width = min(style.borderWidth, item.frame.width / 2, item.frame.height / 2)
        if let border = style.borderColor, width > 0 {
            context.setStrokeColor(border.adapted(toDarkPaper: isDark).cgColor)
            context.setLineWidth(width)
            context.addPath(roundedPath(item.frame.insetBy(dx: width / 2, dy: width / 2),
                                        radius: style.cornerRadius - width / 2))
            context.strokePath()
        }
    }

    private func draw(_ image: ImageItem, _ frame: CGRect) {
        if image.crop.count >= 3 {
            let path = CGMutablePath()
            path.addLines(between: image.crop.map {
                CGPoint(x: frame.minX + $0.x * frame.width, y: frame.minY + $0.y * frame.height)
            })
            path.closeSubpath()
            context.addPath(path)
            context.clip()
            context.clip(to: frame)
        }
        if !AssetDrawing.draw(image.asset, in: frame, scale: scale, context: context) {
            fill(roundedPath(frame, radius: 0), InkColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 0.25))
        }
    }

    private func draw(_ shape: ShapeItem, _ item: PageItem, _ visible: CGRect) {
        let geometry = ShapeGeometry(shape, in: item.frame)
        if let color = shape.fill, !shape.isConnector { fill(geometry.outline, color) }
        if shape.width > 0 {
            let color = shape.color.adapted(toDarkPaper: isDark).cgColor
            // One layer, so a translucent arrow is not darker where head and shaft meet.
            let needsLayer = geometry.head != nil && shape.color.alpha < 1
            if needsLayer {
                context.setAlpha(CGFloat(shape.color.alpha))
                context.beginTransparencyLayer(in: Self.extent(of: item.with(rotation: 0)), auxiliaryInfo: nil)
            }
            let solid = needsLayer ? color.copy(alpha: 1) ?? color : color
            context.setStrokeColor(solid)
            context.setFillColor(solid)
            context.setLineWidth(shape.width)
            context.setLineJoin(.round)
            context.setLineCap(.round)
            // The same rhythm as dashed and dotted ink.
            switch shape.pattern {
            case .solid: break
            case .dashed: context.setLineDash(phase: 0, lengths: [shape.width * 2, shape.width * 2])
            case .dotted: context.setLineDash(phase: 0, lengths: [0, shape.width * 2])
            }
            context.addPath(geometry.shaft)
            context.strokePath()
            if let head = geometry.head {
                context.setLineDash(phase: 0, lengths: [])
                context.addPath(head)
                context.drawPath(using: .fillStroke)
            }
            if needsLayer {
                context.endTransparencyLayer()
                context.setAlpha(1)
            }
        }
        if let placement = TextLayout.placement(for: item, onDarkPaper: isDark) {
            TextLayout.draw(placement, color: placement.color, visible: visible, in: context)
        }
    }

    private func draw(_ note: StickyNote, _ item: PageItem, _ visible: CGRect) {
        guard note.isCollapsed else {
            draw(.note, under: item.frame, radius: Self.noteRadius, turn: item.rotation)
            fill(roundedPath(item.frame, radius: Self.noteRadius), note.color)
            if let placement = TextLayout.placement(for: item, onDarkPaper: isDark) {
                TextLayout.draw(placement, color: placement.color, visible: visible, in: context)
            }
            return
        }
        // A small note with its bottom right corner folded up.
        let marker = Self.markerFrame(in: item.frame), fold = marker.width * 0.36
        draw(.note, under: marker, radius: Self.noteRadius, turn: item.rotation)
        let sheet = CGMutablePath()
        sheet.addLines(between: [
            marker.origin, CGPoint(x: marker.maxX, y: marker.minY), CGPoint(x: marker.maxX, y: marker.maxY - fold),
            CGPoint(x: marker.maxX - fold, y: marker.maxY), CGPoint(x: marker.minX, y: marker.maxY),
        ])
        sheet.closeSubpath()
        fill(sheet, note.color)
        let flap = CGMutablePath()
        flap.addLines(between: [
            CGPoint(x: marker.maxX, y: marker.maxY - fold), CGPoint(x: marker.maxX - fold, y: marker.maxY - fold),
            CGPoint(x: marker.maxX - fold, y: marker.maxY),
        ])
        flap.closeSubpath()
        fill(flap, InkColor(red: note.color.red * 0.78, green: note.color.green * 0.78,
                            blue: note.color.blue * 0.78, alpha: note.color.alpha))
    }

    private func fill(_ path: CGPath, _ color: InkColor) {
        context.setFillColor(color.cgColor)
        context.addPath(path)
        context.fillPath()
    }

    private func draw(_ shadow: Shadow, under frame: CGRect, radius: CGFloat, turn: CGFloat) {
        let layers = 16
        let drop = CGPoint(x: 0, y: shadow.drop).applying(CGAffineTransform(rotationAngle: -turn))
        let place = frame.offsetBy(dx: drop.x, dy: drop.y)
        for i in 0..<layers {
            let t = (CGFloat(i) + 0.5) / CGFloat(layers)
            let spread = shadow.blur * (1 - 2 * t)
            let layer = place.insetBy(dx: -spread, dy: -spread)
            guard !layer.isEmpty else { return }
            // Bell-shaped weights that add up to 1 fade out smoothly.
            let weight = 6 * t * (1 - t) / CGFloat(layers)
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: shadow.strength * weight))
            context.addPath(roundedPath(layer, radius: radius + spread))
            context.fillPath()
        }
    }
}
