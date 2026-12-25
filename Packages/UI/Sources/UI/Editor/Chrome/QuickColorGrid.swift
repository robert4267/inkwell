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

/// The quick colours of the pen in hand: tap to use one, drag to reorder, red badge to remove.
struct QuickColorGrid: View {
    private struct Drag: Equatable {
        let from: Int
        var travel: CGSize
        var target: Int
    }

    let model: EditorModel
    /// The quick colour that a new colour replaces. Nil adds one.
    @Binding var slot: Int?
    @State private var drag: Drag?
    /// Also ends when the system takes the touch away, and then `onEnded` is not called.
    @GestureState private var isDragging = false

    init(model: EditorModel, slot: Binding<Int?>) {
        self.model = model
        _slot = slot
    }

    var body: some View {
        let colors = model.tools.preset.colors
        // The row never holds a colour twice, so a colour can stand for its swatch while the order changes.
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(SwatchGrid.cell.width), spacing: 0),
                                 count: SwatchGrid.columns), alignment: .leading, spacing: 0) {
            ForEach(Array(colors.enumerated()), id: \.element) { index, color in
                cell(color, at: index, count: colors.count)
            }
        }
        .buttonStyle(ChromeButtonStyle())
        .motion(Motion.standard, value: colors.count)
        .onChange(of: isDragging) { _, isDragging in
            if !isDragging, drag != nil { Motion.perform(Motion.quick) { drag = nil } }
        }
    }

    private func cell(_ color: InkColor, at index: Int, count: Int) -> some View {
        let isHeld = drag?.from == index
        return swatch(color, at: index, canRemove: count > 1)
            .scaleEffect(isHeld ? 1.15 : 1)
            .motion(Motion.quick, value: isHeld)
            // The others make room while one is dragged. That one follows the finger.
            .offset(makingRoom(at: index))
            .motion(Motion.quick, value: drag?.target)
            .offset(isHeld ? drag?.travel ?? .zero : .zero)
            .zIndex(isHeld ? 1 : 0)
            .highPriorityGesture(reorder(index, count: count))
            .accessibilityActions {
                if index > 0 { Button("Move left") { move(from: index, to: index - 1) } }
                if index < count - 1 { Button("Move right") { move(from: index, to: index + 1) } }
            }
    }

    private func makingRoom(at index: Int) -> CGSize {
        guard let drag, drag.from != index else { return .zero }
        let now = SwatchGrid.position(of: index)
        let next = SwatchGrid.position(of: SwatchGrid.index(of: index, moving: drag.from, to: drag.target))
        return CGSize(width: next.x - now.x, height: next.y - now.y)
    }

    private func reorder(_ index: Int, count: Int) -> some Gesture {
        // Global, because the swatch moves along with the finger.
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($isDragging) { _, isDragging, _ in isDragging = true }
            .onChanged { value in
                let target = SwatchGrid.target(from: index, travel: value.translation, count: count)
                drag = Drag(from: index, travel: value.translation, target: target)
            }
            .onEnded { value in
                move(from: index, to: SwatchGrid.target(from: index, travel: value.translation, count: count))
            }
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

    private func swatch(_ color: InkColor, at index: Int, canRemove: Bool) -> some View {
        let isOn = model.tools.penStyle.color == color
        // Not a button: in the tests, taps on one did nothing next to the drag.
        return ColorSwatch(color: model.shownPenColor(color), isOn: isOn)
            .onTapGesture { choose(color, at: index) }
            .accessibilityElement()
            .accessibilityLabel(color.chromeName)
            .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { choose(color, at: index) }
            .overlay(alignment: .topTrailing) {
                if canRemove {
                    // Small on purpose: the rest of the swatch selects. The context menu is the large target.
                    Button { remove(color, at: index) } label: {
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
                    Button(role: .destructive) { remove(color, at: index) } label: {
                        Label("Remove colour", chrome: .trash)
                    }
                }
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
