import CoreContracts
import InkEngine
import SwiftUI

/// Draws the items the renderer leaves out: one being dragged out, and a selection on the move.
struct PictureLayer: View {
    let model: EditorModel

    var body: some View {
        PictureHost(state: PictureState(
            page: model.page, camera: model.camera.transform, selection: model.selection,
            transform: model.selectionTransform, isTransforming: model.isTransformingSelection,
            connector: model.media.connector, draft: model.trace.draft, editing: model.editingItem))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct PictureState {
    var page: PageDocument
    var camera = PageTransform.identity
    var selection: PageSelection?
    var transform = CGAffineTransform.identity
    var isTransforming = false
    /// Line whose end is being dragged.
    var connector: PageItem?
    var draft: PageItem?
    var editing: ItemID?
}

private struct PictureHost: UIViewRepresentable {
    let state: PictureState

    func makeUIView(context: Context) -> PictureLayerView { PictureLayerView(frame: .zero) }
    func updateUIView(_ view: PictureLayerView, context: Context) { view.update(state) }
}

final class PictureLayerView: UIView {
    /// The renderer needs up to 100 ms to paint an item again.
    private static let hold: Duration = .milliseconds(160)

    private let main = ItemPictureView(frame: .zero)
    private let followers = ItemPictureView(frame: .zero)
    private var state: PictureState?
    private var preview: SelectionPreview?
    /// Everything shown now, by the page it is on.
    private var shown: (page: PageID, items: Set<ItemID>, strokes: Set<StrokeID>)?
    private var editing: ItemID?
    private var held: ItemPicture?
    private var release: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        addSubview(followers)
        addSubview(main)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let state { update(state) }
    }

    func update(_ new: PictureState) {
        state = new
        if let draft = new.draft {
            begin(new, items: [draft.id], strokes: [])
            main.show(ItemPicture(items: [draft], paper: new.page.paper), camera: new.camera, canvas: bounds)
        } else if new.isTransforming, let selection = new.selection, !selection.items.isEmpty {
            showDrag(of: selection, new)
        } else {
            preview = nil
            if new.isTransforming { return clear() }
            if let editing, new.editing != editing {
                begin(new, items: [editing], strokes: Set(ItemEditor.strokes(onNote: editing, in: new.page)))
            }
            settle(new)
        }
        editing = new.editing
    }

    private func begin(_ state: PictureState, items: Set<ItemID>, strokes: Set<StrokeID>) {
        release?.cancel()
        release = nil
        held = nil
        shown = (state.page.id, items, strokes)
    }

    private func showDrag(of selection: PageSelection, _ state: PictureState) {
        let current: SelectionPreview
        if let preview, preview.selection == selection {
            current = preview
        } else {
            current = SelectionPreview(selection, in: state.page)
            preview = current
        }
        begin(state, items: Set(selection.items).union(current.followers), strokes: Set(selection.strokes))
        let paper = state.page.paper
        if let connector = state.connector {
            main.show(ItemPicture(items: [connector], paper: paper), camera: state.camera, canvas: bounds)
            followers.show(nil, camera: state.camera, canvas: bounds)
            return
        }
        let moved = current.moved(by: state.transform)
        let lines = moved.items.filter { current.followers.contains($0.id) }
        followers.show(ItemPicture(items: lines, paper: paper), camera: state.camera, canvas: bounds)
        let isMove = state.transform.isOnlyMove
        let source = isMove ? current.page : moved
        main.show(ItemPicture(items: source.items.filter { !current.followers.contains($0.id) },
                              strokes: source.strokes, paper: paper),
                  camera: state.camera,
                  offset: isMove ? CGVector(dx: state.transform.tx, dy: state.transform.ty) : .zero,
                  canvas: bounds)
    }

    /// Keeps the final picture until the renderer has caught up.
    private func settle(_ state: PictureState) {
        guard let shown else { return }
        let items = state.page.items.filter { shown.items.contains($0.id) && $0.id != state.editing }
        guard shown.page == state.page.id, !items.isEmpty else { return clear() }
        let picture = ItemPicture(items: items, strokes: state.page.strokes.filter { shown.strokes.contains($0.id) },
                                  paper: state.page.paper)
        if let held, held != picture { return clear() }
        held = picture
        followers.show(nil, camera: state.camera, canvas: bounds)
        main.show(picture, camera: state.camera, canvas: bounds)
        guard release == nil else { return }
        release = Task { [weak self] in
            try? await Task.sleep(for: PictureLayerView.hold)
            guard !Task.isCancelled else { return }
            self?.clear()
        }
    }

    private func clear() {
        release?.cancel()
        release = nil
        held = nil
        shown = nil
        main.show(nil, camera: .identity, canvas: bounds)
        followers.show(nil, camera: .identity, canvas: bounds)
    }
}
