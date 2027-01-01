import CoreContracts
import SwiftUI

/// Where the swatches of the colour popover sit, and where a dragged one would go.
enum SwatchGrid {
    static let columns = 6
    static let cell = CGSize(width: 280 / CGFloat(columns), height: 44)

    static func position(of index: Int) -> CGPoint {
        CGPoint(x: CGFloat(index % columns) * cell.width, y: CGFloat(index / columns) * cell.height)
    }

    /// The place nearest to a swatch that was dragged by `travel`.
    static func target(from index: Int, travel: CGSize, count: Int) -> Int {
        let start = position(of: index)
        let column = Int(((start.x + travel.width) / cell.width).rounded())
        let row = Int(((start.y + travel.height) / cell.height).rounded())
        let nearest = max(row, 0) * columns + min(max(column, 0), columns - 1)
        return min(nearest, count - 1)
    }

    /// Where `index` ends up when another swatch, or this one, moves.
    static func index(of index: Int, moving from: Int, to target: Int) -> Int {
        if index == from { return target }
        if from < index, index <= target { return index - 1 }
        if target <= index, index < from { return index + 1 }
        return index
    }
}

/// A swatch on its way to another place in the row.
private struct SwatchDrag: Equatable, Sendable {
    let from: Int
    var travel: CGSize
    var target: Int
}

/// The quick colours of the pen in hand: tap to use one, drag to reorder, red badge to remove.
struct QuickColorGrid: View {
    let model: EditorModel
    /// The quick colour that a new colour replaces. Nil adds one.
    @Binding var slot: Int?
    @State private var drag: SwatchDrag?

    init(model: EditorModel, slot: Binding<Int?>) {
        self.model = model
        _slot = slot
    }

    var body: some View {
        let colors = model.tools.preset.colors
        let row = QuickColorRow(model: model, count: colors.count, drag: drag,
                                follow: { drag = $0 }, move: { move(from: $0, to: $1) },
                                choose: { choose($0, at: $1) }, remove: { remove($0, at: $1) })
        // The row never holds a colour twice, so a colour can stand for its swatch while the order changes.
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(SwatchGrid.cell.width), spacing: 0),
                                 count: SwatchGrid.columns), alignment: .leading, spacing: 0) {
            ForEach(Array(colors.enumerated()), id: \.element) { @Sendable index, color in
                QuickColorCell(row: row, color: color, index: index)
            }
        }
        .buttonStyle(ChromeButtonStyle())
        .motion(Motion.standard, value: colors.count)
    }

    /// The new order and the end of the drag animate together, so every swatch goes straight to its place.
    private func move(from: Int, to target: Int) {
        Motion.perform(Motion.quick) {
            drag = nil
            guard from != target else { return }
            model.send(.movePenColor(from: from, to: target))
            if let old = slot { slot = SwatchGrid.index(of: old, moving: from, to: target) }
        }
    }

    /// From then on a new colour replaces this one, because it is the one that is marked.
    private func choose(_ color: InkColor, at index: Int) {
        model.send(.setPenColor(color))
        if slot != nil { slot = index }
    }

    /// The colours after the removed one move up a slot.
    private func remove(_ color: InkColor, at index: Int) {
        model.send(.removePenColor(color))
        guard let old = slot else { return }
        if index < old {
            slot = old - 1
        } else if index == old {
            slot = model.tools.preset.colors.firstIndex(of: model.tools.penStyle.color) ?? 0
        }
    }
}

/// What the swatches need from their row.
private struct QuickColorRow: Sendable {
    let model: EditorModel
    let count: Int
    let drag: SwatchDrag?
    let follow: @MainActor (SwatchDrag?) -> Void
    let move: @MainActor (Int, Int) -> Void
    let choose: @MainActor (InkColor, Int) -> Void
    let remove: @MainActor (InkColor, Int) -> Void
}

private struct QuickColorCell: View {
    let row: QuickColorRow
    let color: InkColor
    let index: Int

    /// SwiftUI may make this view off the main thread.
    nonisolated init(row: QuickColorRow, color: InkColor, index: Int) {
        self.row = row
        self.color = color
        self.index = index
    }

    var body: some View {
        let isHeld = row.drag?.from == index
        QuickSwatch(row: row, color: color, index: index)
            .scaleEffect(isHeld ? 1.15 : 1)
            .motion(Motion.quick, value: isHeld)
            // The others make room while one is dragged. That one follows the finger.
            .offset(makingRoom)
            .motion(Motion.quick, value: row.drag?.target)
            .offset(isHeld ? row.drag?.travel ?? .zero : .zero)
            .zIndex(isHeld ? 1 : 0)
            .modifier(SwatchReordering(row: row, index: index))
            .accessibilityActions {
                if index > 0 { Button("Move left") { row.move(index, index - 1) } }
                if index < row.count - 1 { Button("Move right") { row.move(index, index + 1) } }
            }
    }

    private var makingRoom: CGSize {
        guard let drag = row.drag, drag.from != index else { return .zero }
        let now = SwatchGrid.position(of: index)
        let next = SwatchGrid.position(of: SwatchGrid.index(of: index, moving: drag.from, to: drag.target))
        return CGSize(width: next.x - now.x, height: next.y - now.y)
    }
}

private struct SwatchReordering: ViewModifier {
    let row: QuickColorRow
    let index: Int
    /// Also ends when the system takes the touch away, and then `onEnded` is not called.
    @GestureState private var isDragging = false

    init(row: QuickColorRow, index: Int) {
        self.row = row
        self.index = index
    }

    func body(content: Content) -> some View {
        content
            .highPriorityGesture(reorder)
            .onChange(of: isDragging) { _, isDragging in
                if !isDragging, row.drag?.from == index { Motion.perform(Motion.quick) { row.follow(nil) } }
            }
    }

    private var reorder: some Gesture {
        // Global, because the swatch moves along with the finger.
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($isDragging) { _, isDragging, _ in isDragging = true }
            .onChanged { value in
                let target = SwatchGrid.target(from: index, travel: value.translation, count: row.count)
                row.follow(SwatchDrag(from: index, travel: value.translation, target: target))
            }
            .onEnded { value in
                row.move(index, SwatchGrid.target(from: index, travel: value.translation, count: row.count))
            }
    }
}

private struct QuickSwatch: View {
    let row: QuickColorRow
    let color: InkColor
    let index: Int

    var body: some View {
        let isOn = row.model.tools.penStyle.color == color
        let canRemove = row.count > 1
        // Not a button: in the tests, taps on one did nothing next to the drag.
        ColorSwatch(color: row.model.shownPenColor(color), isOn: isOn)
            .onTapGesture { row.choose(color, index) }
            .accessibilityElement()
            .accessibilityLabel(color.chromeName)
            .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { row.choose(color, index) }
            .overlay(alignment: .topTrailing) {
                if canRemove {
                    // Small on purpose: the rest of the swatch selects. The context menu is the large target.
                    Button { row.remove(color, index) } label: {
                        ChromeIcon.remove.image
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .red)
                            .font(.system(size: 15))
                            .frame(width: 20, height: 20, alignment: .topTrailing)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Remove \(color.chromeName)")
                }
            }
            .contextMenu {
                if canRemove {
                    Button(role: .destructive) { row.remove(color, index) } label: {
                        Label("Remove colour", chrome: .trash)
                    }
                }
            }
    }
}
