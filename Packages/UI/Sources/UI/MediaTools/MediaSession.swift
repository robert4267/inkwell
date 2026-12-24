import CoreContracts
import DocumentStore
import Foundation
import InkEngine
import Observation

/// What the overlays on the page and the option pill share. One per editor.
@MainActor
@Observable
final class MediaSession {
    /// The item being typed in, as it looks right now.
    var draft: PageItem?
    /// What is selected inside that item's text, or the look of what is typed next.
    var typing: TypingState?
    /// Open while an item's text is typed.
    @ObservationIgnored weak var editor: TextEditingView?
    /// Image being cropped.
    var cropping: ItemID?
    /// A line whose end is being dragged.
    var connector: PageItem?
    /// The user tapped the selection to put its menu away.
    var hidesMenu = false
    /// Shown by the overlays when something could not be read.
    var problem: String?
    static let deadLink = "The page behind this link is not in this notebook any more."
    /// The newest short move on the page. Stays set when it is over.
    var motion: PageMotion?
    /// Pictures chosen together that are still arriving.
    @ObservationIgnored var batch: PlacedBatch?
    private(set) var textPresets: [TextStyle]

    @ObservationIgnored let stickers: StickerLibrary
    @ObservationIgnored private let defaults: UserDefaults
    private static let presetsKey = "textStylePresets"

    init(stickers: StickerLibrary = .shared, defaults: UserDefaults = .standard) {
        self.stickers = stickers
        self.defaults = defaults
        let saved = defaults.data(forKey: Self.presetsKey)
        textPresets = saved.flatMap { try? JSONDecoder().decode([TextStyle].self, from: $0) } ?? []
    }

    func savePreset(_ style: TextStyle) {
        guard !textPresets.contains(style) else { return }
        textPresets.append(style)
        storePresets()
    }

    func removePreset(_ style: TextStyle) {
        textPresets.removeAll { $0 == style }
        storePresets()
    }

    private func storePresets() {
        defaults.set(try? JSONEncoder().encode(textPresets), forKey: Self.presetsKey)
    }
}

struct TypingState: Equatable {
    var look: TextRun
    var list: ListKind?
}

/// Things the option pill and the selection menu do to the page.
extension EditorModel {
    // MARK: What is in hand

    var selectedItems: [PageItem] {
        guard let selection else { return [] }
        return selection.items.compactMap { item($0) }
    }

    /// The selected item when nothing else is selected. Ink lying on a note does not count.
    var singleItem: PageItem? {
        guard let selection, selection.items.count == 1, let item = item(selection.items[0]) else { return nil }
        if case .stickyNote = item.content { return item }
        return selection.strokes.isEmpty ? item : nil
    }

    /// The item whose text the pill changes: the one being typed in, or the selected one.
    var textTarget: PageItem? {
        if let draft = media.draft { return draft }
        guard let item = singleItem, item.holdsText else { return nil }
        return item
    }

    /// Changes one item or several in one undo step.
    func changeSelected(_ change: (PageItem) -> PageItem) {
        let changed = selectedItems.map { change($0) }
        guard !changed.isEmpty else { return }
        group { for item in changed { replace(item) } }
    }

    // MARK: Text

    var currentTextStyle: TextStyle { textTarget?.textBox?.style ?? tools.text }

    /// Applies to the text in hand and to boxes made later.
    func changeTextStyle(_ change: (inout TextStyle) -> Void) {
        // New boxes get only what was changed, not everything special about this one.
        var general = tools.text
        change(&general)
        if let draft = media.draft {
            var style = currentTextStyle
            change(&style)
            if case .text = draft.content { send(.setText(general)) }
            media.draft = draft.withTextBox((draft.textBox ?? TextBox(text: "")).with(style: style))
            return
        }
        send(.setText(general))
        guard selectedItems.contains(where: { $0.textBox != nil }) else { return }
        changeSelectedText { box in
            var style = box.style
            change(&style)
            return box.with(style: style)
        }
    }

    private func changeSelectedText(_ change: (TextBox) -> TextBox) {
        changeSelected { item in
            guard let box = item.textBox else { return item }
            let new = item.withTextBox(change(box))
            if case .text = item.content { return new.fittingText(minimumHeight: item.chosenHeight) }
            return new
        }
    }

    /// Bold, italic, underline and colour as the option pill shows them. The colour is never nil.
    var currentLook: TextRun {
        var look = media.typing?.look ?? TextRun(currentTextStyle)
        look.color = look.color ?? currentTextStyle.color
        return look
    }

    /// Changes what is selected inside the text, or what is typed next. Without typing, whole boxes.
    func changeLook(_ look: TextLook) {
        if media.editor?.change(look) == true { return }
        if media.draft != nil {
            changeTextStyle { look.apply(to: &$0) }
            return
        }
        var general = tools.text
        look.apply(to: &general)
        send(.setText(general))
        guard selectedItems.contains(where: { $0.textBox != nil }) else { return }
        changeSelectedText { $0.with(look) }
    }

    /// The list all paragraphs in hand belong to.
    var currentList: ListKind? {
        if media.draft != nil { return media.typing?.list }
        return textTarget?.textBox.flatMap { TextLists.kind(in: $0.text) }
    }

    /// Turns the paragraphs in hand into a list, or back when they are one already.
    func toggleList(_ kind: ListKind) {
        if let editor = media.editor { return editor.toggleList(kind) }
        guard let item = singleItem, let box = item.textBox else { return }
        let new = item.withTextBox(box.applying(TextLists.toggle(kind, in: box.text)))
        if case .text = item.content {
            replace(new.fittingText(minimumHeight: item.chosenHeight))
        } else {
            replace(new)
        }
    }

    func setLink(_ link: ItemLink?) {
        if let draft = media.draft {
            media.draft = draft.withTextBox((draft.textBox ?? TextBox(text: "", style: tools.text)).with(link: link))
            return
        }
        guard let item = singleItem, item.holdsText else { return }
        replace(item.withTextBox((item.textBox ?? TextBox(text: "", style: tools.text)).with(link: link)))
    }

    /// Switches to the tool that shows the matching options, then starts typing.
    func editText(of item: PageItem) {
        guard item.holdsText else { return }
        switch item.content {
        case .text: send(.select(.text))
        case .shape: send(.select(.shapes))
        case .stickyNote: send(.select(.stickyNote))
        case .image: return
        }
        beginEditing(item.id)
    }

    /// Types across the whole page. A page has at most one such box.
    func typeOnPage() {
        finishEditing()
        let new = PageTyping.box(for: page, style: tools.text, grid: backdrop.lineGrid(for: page))
        let old = page.items.last { item in
            guard case .text = item.content else { return false }
            return item.rotation == 0 && abs(item.frame.minX - new.frame.minX) < 0.5
                && abs(item.frame.width - new.frame.width) < 0.5
        }
        if let old { beginEditing(old.id) } else { insert(new, editsText: true) }
    }

    // MARK: Shapes, notes and images

    func changeShapes(_ change: (inout ShapeSettings) -> Void) {
        var settings = tools.shape
        change(&settings)
        send(.setShape(settings))
        let look = settings
        if let draft = media.draft, case .shape(let shape) = draft.content {
            media.draft = draft.with(content: .shape(shape.withLook(of: look)))
            return
        }
        changeSelected { item in
            guard case .shape(let shape) = item.content else { return item }
            var own = ShapeSettings(kind: shape.kind, color: shape.color, width: shape.width,
                                    pattern: shape.pattern, fill: shape.fill)
            change(&own)
            return item.with(content: .shape(shape.withLook(of: own)))
        }
    }

    func setNoteColor(_ color: InkColor) {
        send(.setNoteColor(color))
        func recolored(_ item: PageItem) -> PageItem {
            guard case .stickyNote(let note) = item.content else { return item }
            return item.with(content: .stickyNote(StickyNote(color: color, text: note.text, isCollapsed: note.isCollapsed, ink: note.ink)))
        }
        if let draft = media.draft { media.draft = recolored(draft) } else { changeSelected(recolored) }
    }

    func toggleCollapsed(_ item: PageItem) {
        guard case .stickyNote(let note) = item.content else { return }
        let old = page
        replace(item.with(content: .stickyNote(StickyNote(color: note.color, text: note.text,
                                                          isCollapsed: !note.isCollapsed))))
        media.motion = PageMotion.note(item.id, from: old, to: page)
        // Folding and opening change which ink belongs to it.
        if selection?.items == [item.id] { select(items: [item.id]) }
    }

    /// Shows what is under a piece of tape, or covers it again.
    func toggleTape(_ id: StrokeID) {
        let old = page
        perform(TapeEditor.toggle(id, in: old))
        media.motion = PageMotion.tape(id, from: old, to: page)
    }

    func setConnectorKind(_ kind: ShapeItem.Kind, of item: PageItem) {
        guard case .shape(let shape) = item.content, shape.isConnector else { return }
        replace(item.with(content: .shape(shape.withKind(kind))))
    }

    /// Puts an image in the middle of the view, or around `point` in page space.
    @discardableResult
    func insert(_ asset: PageAsset, at point: CGPoint? = nil) -> ItemID? {
        guard let natural = BackdropRenderer.naturalSize(of: asset) else {
            media.problem = "This picture could not be read."
            return nil
        }
        finishEditing()
        let points = asset.kind == .image ? CGSize(width: natural.width / 2, height: natural.height / 2) : natural
        let item = PageItem(frame: ImageImport.frame(for: points, around: point ?? visibleCenter, on: page.size),
                            content: .image(ImageItem(asset: asset)))
        insert(item)
        return item.id
    }

    /// Text dropped or pasted from another app becomes a text box.
    @discardableResult
    func insert(text: String, at point: CGPoint? = nil) -> ItemID? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        finishEditing()
        let center = point ?? visibleCenter, width = min(280, page.size.width * 0.8)
        let height = TextLayout.height(of: text, style: tools.text, width: width)
        let left = min(max(center.x - width / 2, 0), page.size.width - width)
        let top = min(max(center.y - height / 2, 0), max(0, page.size.height - height))
        let item = PageItem(frame: CGRect(x: left, y: top, width: width, height: height),
                            content: .text(TextBox(text: text, style: tools.text)))
        insert(item)
        return item.id
    }

    /// Selects everything on the page.
    func selectAll() {
        guard !page.items.isEmpty || !page.strokes.isEmpty else { return }
        finishEditing()
        send(.select(.lasso))
        select(items: page.items.map(\.id), strokes: page.strokes.map(\.id))
    }

    // MARK: Stickers

    func insert(_ sticker: Sticker) {
        finishEditing()
        clearSelection()
        let source = sticker.page
        let all = PageSelection(strokes: source.strokes.map(\.id), items: source.items.map(\.id), bounds: .zero)
        let center = visibleCenter
        let copy = LassoTool().duplicate(all, offset: CGVector(dx: center.x - source.size.width / 2,
                                                               dy: center.y - source.size.height / 2), in: source)
        let strokes = copy.edit.insertions.sorted { $0.index < $1.index }.map(\.stroke)
        let items = copy.edit.itemInsertions.sorted { $0.index < $1.index }.map(\.item)
        let old = page
        perform(PageEdit(
            insertions: strokes.enumerated().map { .init(index: page.strokes.count + $0, stroke: $1) },
            itemInsertions: items.enumerated().map { .init(index: page.items.count + $0, item: $1) }))
        media.motion = PageMotion.placed(items: items, strokes: strokes, from: old, to: page)
        select(items: items.map(\.id), strokes: strokes.map(\.id))
    }

    /// The selection as a sticker, or nil when nothing is selected.
    var selectionAsSticker: Sticker? {
        guard let selection else { return nil }
        let items = Set(selection.items), strokes = inkOf(selection)
        return Sticker(items: page.items.filter { items.contains($0.id) },
                       strokes: page.strokes.filter { strokes.contains($0.id) })
    }
}

/// Several things added at once. Each lands a little further down and to the right, and at the
/// end all of them are selected.
@MainActor
struct PlacedBatch {
    private static let step: CGFloat = 16

    private(set) var place: CGPoint
    private var placed: [ItemID] = []

    /// `start` is in page space.
    init(at start: CGPoint) { place = start }

    /// `id` is what was put at `place`. Nil when that failed.
    mutating func add(_ id: ItemID?) {
        guard let id else { return }
        placed.append(id)
        place = CGPoint(x: place.x + Self.step, y: place.y + Self.step)
    }

    /// Leaves the selection alone when the user has already moved on.
    func finish(in model: EditorModel) {
        guard placed.count > 1, let last = placed.last, model.selection?.items == [last] else { return }
        model.select(items: placed.filter { model.item($0) != nil })
    }
}

/// A text box that spans the writing lines of the paper.
enum PageTyping {
    static func box(for page: PageDocument, style: TextStyle, grid: LineGrid?) -> PageItem {
        var style = style
        style.padding = 0
        style.background = nil
        style.borderColor = nil
        style.hasShadow = false
        guard let grid else {
            let margin = min(40, page.size.width * 0.1)
            let width = page.size.width - margin * 2
            return PageItem(frame: CGRect(x: margin, y: margin, width: width,
                                          height: TextLayout.height(of: "", style: style, width: width)),
                            content: .text(TextBox(text: "", style: style)))
        }
        style.size = size(for: grid.spacing, style: style)
        style.lineHeight = grid.spacing
        let width = max(40, page.size.width - grid.leftMargin - grid.rightMargin)
        let lineHeight = TextLayout.lineHeight(for: style)
        // Letters stand just above the first writing line. `descender` is negative.
        let baseline = grid.firstLine - 1.5
        let top = baseline - TextLayout.font(for: style).descender - lineHeight
        return PageItem(frame: CGRect(x: grid.leftMargin, y: top, width: width, height: lineHeight),
                        content: .text(TextBox(text: "", style: style)))
    }

    /// The largest size, in half points, whose lines fit the paper's.
    static func size(for spacing: CGFloat, style: TextStyle) -> CGFloat {
        var style = style
        style.lineHeight = nil
        var best: CGFloat = 6
        for step in 12...120 {
            style.size = CGFloat(step) / 2
            if TextLayout.lineHeight(for: style) <= spacing { best = style.size }
        }
        return best
    }
}
