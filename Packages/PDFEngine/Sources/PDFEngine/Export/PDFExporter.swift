import CoreContracts
import CoreGraphics
import Foundation

public enum PDFExportError: LocalizedError, Equatable, Sendable {
    case nothingToRead, cannotWrite

    public var errorDescription: String? {
        switch self {
        case .nothingToRead: "The pages could not be read."
        case .cannotWrite: "The file could not be written. There may be too little free space."
        }
    }
}

/// Writes pages as a PDF that stays sharp at any size: ink as filled outlines, text as text.
/// Only one page is in memory at a time.
public struct PDFExporter: Sendable {
    /// Pixels per page point for the lines of a template, which are placed on whole pixels.
    private static let lineScale: CGFloat = 8
    /// The same for pictures. 288 dpi is enough for print and keeps the file small.
    private static let pictureScale: CGFloat = 4

    private let shaper: any StrokeShaping
    private let backdrop: any BackdropDrawing

    public init(shaper: any StrokeShaping, backdrop: any BackdropDrawing) {
        self.shaper = shaper
        self.backdrop = backdrop
    }

    /// Takes a while, so call it off the main thread. Stops when the task is cancelled.
    /// `read` gets numbers from 0 and `progress` how many pages are done.
    /// Returns the numbers of the pages that could not be read. They are not in the file.
    public func write(count: Int, title: String, to url: URL, reading read: (Int) throws -> PageDocument,
                      progress: (Int) -> Void) throws -> [Int] {
        guard let context = CGContext(url as CFURL, mediaBox: nil, [kCGPDFContextTitle: title] as CFDictionary)
        else { throw PDFExportError.cannotWrite }
        var missing: [Int] = []
        do {
            for i in 0..<count {
                try Task.checkCancellation()
                try autoreleasepool {
                    if let page = try? read(i) { try draw(page, in: context) } else { missing.append(i) }
                }
                progress(i + 1)
            }
        } catch {
            context.closePDF()
            throw error
        }
        context.closePDF()
        guard missing.count < count else { throw PDFExportError.nothingToRead }
        // Core Graphics does not say when the disk is full.
        guard CGPDFDocument(url as CFURL)?.numberOfPages == count - missing.count else { throw PDFExportError.cannotWrite }
        return missing
    }

    private func draw(_ page: PageDocument, in context: CGContext) throws {
        let whole = CGRect(origin: .zero, size: page.size)
        let box = withUnsafeBytes(of: whole) { Data($0) }
        context.beginPDFPage([kCGPDFContextMediaBox: box] as CFDictionary)
        context.saveGState()
        defer {
            context.restoreGState()
            context.endPDFPage()
        }
        // Page space has its origin at the top left.
        context.translateBy(x: 0, y: page.size.height)
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(Self.color(page.paper.background))
        context.fill(whole)

        let template = PageDocument(size: page.size, paper: page.paper)
        if backdrop.hasContent(template, hiding: []) {
            let scale = page.paper.template.asset == nil ? Self.lineScale : Self.pictureScale
            backdrop.draw(template, hiding: [], in: whole, scale: scale, context: context)
        }
        if !page.items.isEmpty {
            let plain = Paper(color: page.paper.color,
                              template: PaperTemplate(kind: .blank, background: page.paper.background))
            backdrop.draw(PageDocument(size: page.size, paper: plain, items: page.items), hiding: [], in: whole,
                          scale: Self.pictureScale, context: context)
        }
        context.clip(to: whole)
        for isUnder in [true, false] {
            for stroke in page.strokes where stroke.style.tool.rendersUnderInk == isUnder {
                try Task.checkCancellation()
                draw(stroke, on: page.paper, in: context)
            }
        }
    }

    /// The colours of the screen, see `InkPalette` in the ink engine.
    private func draw(_ stroke: Stroke, on paper: Paper, in context: CGContext) {
        let nodes = shaper.nodes(for: stroke.points, style: stroke.style)
        guard !nodes.isEmpty else { return }
        let isMarker = stroke.style.tool.rendersUnderInk
        var color = isMarker ? stroke.style.color : stroke.style.color.adapted(toDarkPaper: paper.isDark)
        var alpha = min(max(color.alpha, 0), 1)
        if isMarker, paper.isDark {
            alpha = min(max(alpha * 0.7, 0.3), 0.42)
            color = InkColor(red: color.red * 0.8 + 0.2, green: color.green * 0.8 + 0.2, blue: color.blue * 0.8 + 0.2)
        }
        if stroke.style.tool == .pencil {
            // One even tone. The screen's grain lets about three quarters through.
            let sum: Float = nodes.reduce(0) { $0 + min(max($1.opacity, 0), 1) }
            alpha *= 0.75 * sum / Float(nodes.count)
        }
        context.setBlendMode(isMarker && !paper.isDark ? .multiply : .normal)
        context.setFillColor(Self.color(InkColor(red: color.red, green: color.green, blue: color.blue, alpha: alpha)))
        context.addPath(InkOutline(nodes, style: stroke.style).path)
        context.fillPath(using: .winding)
    }

    private static func color(_ color: InkColor) -> CGColor {
        CGColor(srgbRed: CGFloat(color.red), green: CGFloat(color.green), blue: CGFloat(color.blue),
                alpha: CGFloat(color.alpha))
    }
}
