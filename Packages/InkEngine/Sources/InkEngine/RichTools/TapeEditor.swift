import CoreContracts
import CoreGraphics

/// Study tape: a tap makes a strip see-through, another tap covers the answer again.
/// The state lives in the stroke's own alpha, so it is saved and undone like any other edit.
public enum TapeEditor {
    public static let hiddenAlpha: Float = 1
    /// Faint enough to read what is underneath, strong enough to find the tape again.
    public static let revealedAlpha: Float = 0.15
    private static let threshold: Float = 0.5

    public static func isRevealed(_ stroke: Stroke) -> Bool {
        stroke.style.tool == .tape && stroke.style.color.alpha < threshold
    }

    /// Empty when the stroke is not a tape on this page.
    public static func toggle(_ id: StrokeID, in page: PageDocument) -> PageEdit {
        change(in: page) { $0.id == id ? !isRevealed($0) : nil }
    }

    public static func revealAll(in page: PageDocument) -> PageEdit { change(in: page) { _ in true } }

    public static func hideAll(in page: PageDocument) -> PageEdit { change(in: page) { _ in false } }

    public static func removeAll(in page: PageDocument) -> PageEdit {
        var rewrite = PageRewrite(page)
        for (i, stroke) in page.strokes.enumerated() where stroke.style.tool == .tape {
            rewrite.removedStrokes.insert(i)
        }
        return rewrite.edit
    }

    /// `reveals` answers nil for tape to leave alone.
    private static func change(in page: PageDocument, reveals: (Stroke) -> Bool?) -> PageEdit {
        var rewrite = PageRewrite(page)
        for (i, stroke) in page.strokes.enumerated() where stroke.style.tool == .tape {
            guard let reveal = reveals(stroke), reveal != isRevealed(stroke) else { continue }
            let color = stroke.style.color.settingAlpha(reveal ? revealedAlpha : hiddenAlpha)
            rewrite.strokes[i] = Stroke(id: stroke.id, style: stroke.style.changing(color: color),
                                        points: stroke.points)
        }
        return rewrite.edit
    }
}
