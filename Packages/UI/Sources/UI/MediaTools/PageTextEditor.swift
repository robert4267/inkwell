import CoreContracts
import DocumentStore
import InkEngine
import SwiftUI

/// The text view on the page while an item's text is being typed.
struct TextEditingLayer: View {
    let model: EditorModel

    var body: some View {
        if let id = model.editingItem, let item = model.item(id) {
            TextEditingHost(model: model, item: item, draft: model.media.draft, camera: model.camera.transform)
                .id(id)
        }
    }
}

private struct TextEditingHost: UIViewRepresentable {
    let model: EditorModel
    let item: PageItem
    let draft: PageItem?
    let camera: PageTransform

    func makeUIView(context: Context) -> TextEditingView { TextEditingView(model: model, item: item) }

    func updateUIView(_ view: TextEditingView, context: Context) { view.update(draft: draft, camera: camera) }
}

/// Shows the item with a text view in exactly the place where its text is drawn.
final class TextEditingView: UIView, UITextViewDelegate {
    /// Pixels in the text view's bitmap, about 96 MB. Only page-sized boxes at high zoom reach it.
    private static let pixelLimit: CGFloat = 24_000_000

    private let model: EditorModel
    private let ink: [Stroke]
    private let paper: Paper
    /// The item as it is now. Newer than the page.
    private var draft: PageItem
    /// The item does not get lower than this while typing.
    private let minimumHeight: CGFloat
    private var camera = PageTransform.identity

    private let backdrop = ItemPictureView(frame: .zero)
    private let outline = CAShapeLayer()
    private let textView = PageTextView(usingTextLayoutManager: false)
    private let keyboardProbe = LayoutProbe(frame: .zero)
    private var appliedStyle: TextStyle?
    private var appliedColor: InkColor?
    private var keyboardHeight: CGFloat = 0
    private var sharpening: Task<Void, Never>?
    private var isFinished = false

    init(model: EditorModel, item: PageItem) {
        self.model = model
        paper = model.page.paper
        draft = Self.prepared(item, style: model.tools.text)
        minimumHeight = draft.chosenHeight
        let area = BackdropRenderer().extent(of: item)
        ink = model.page.strokes.filter { $0.bounds?.intersects(area) == true }
        super.init(frame: .zero)

        backgroundColor = .clear
        outline.fillColor = nil
        outline.lineWidth = 1
        outline.opacity = 0
        addSubview(backdrop)
        layer.addSublayer(outline)
        setUpTextView()
        setUpKeyboardProbe()
        model.commitEditor = { [weak self] in self?.commit() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    /// Ready for typing: a shape gets a text box, a collapsed note opens.
    static func prepared(_ item: PageItem, style: TextStyle) -> PageItem {
        switch item.content {
        case .text, .image:
            return item
        case .shape(let shape):
            guard shape.text == nil else { return item }
            var plain = style
            plain.background = nil
            plain.borderColor = nil
            return item.withTextBox(TextBox(text: "", style: plain))
        case .stickyNote(let note):
            return item.with(content: .stickyNote(StickyNote(color: note.color, text: note.text)))
        }
    }

    private func setUpTextView() {
        textView.delegate = self
        textView.backgroundColor = .clear
        textView.isScrollEnabled = false
        textView.clipsToBounds = false
        textView.contentInsetAdjustmentBehavior = .never
        textView.adjustsFontForContentSizeCategory = false
        textView.allowsEditingTextAttributes = false
        textView.textContainer.lineFragmentPadding = 0
        // Otherwise fonts such as Arial get taller lines than the drawn text.
        textView.layoutManager.usesFontLeading = false
        textView.tintColor = .mediaAccent
        textView.accessibilityLabel = "Text"
        textView.onFinish = { [weak self] in self?.model.finishEditing() }
        addSubview(textView)
        applyStyle()
        textView.textStorage.setAttributedString(NSAttributedString(string: draft.textBox?.text ?? "",
                                                                    attributes: textView.typingAttributes))
        textView.selectedRange = NSRange(location: textView.textStorage.length, length: 0)
    }

    private func setUpKeyboardProbe() {
        keyboardLayoutGuide.usesBottomSafeArea = false
        keyboardProbe.isUserInteractionEnabled = false
        keyboardProbe.translatesAutoresizingMaskIntoConstraints = false
        addSubview(keyboardProbe)
        NSLayoutConstraint.activate([
            keyboardProbe.topAnchor.constraint(equalTo: topAnchor),
            keyboardProbe.leadingAnchor.constraint(equalTo: leadingAnchor),
            keyboardProbe.widthAnchor.constraint(equalToConstant: 1),
            keyboardProbe.bottomAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
        ])
        keyboardProbe.onLayout = { [weak self] in self?.keyboardMoved() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        outline.fade(to: 1, duration: 0.16)
        // SwiftUI is still updating here, so shared state and focus have to wait.
        Task { [weak self] in
            guard let self, !self.isFinished, self.window != nil else { return }
            self.model.media.draft = self.draft
            self.textView.becomeFirstResponder()
        }
    }

    // MARK: Updates

    func update(draft new: PageItem?, camera: PageTransform) {
        guard !isFinished else { return }
        self.camera = camera
        if let new, new.id == draft.id, new != draft { draft = fitted(new) }
        applyStyle()
        place()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The keyboard lays this view out inside its own animation, which must not carry the text along.
        UIView.performWithoutAnimation { place() }
    }

    private func fitted(_ item: PageItem) -> PageItem { item.fittingText(minimumHeight: minimumHeight) }

    private func applyStyle() {
        guard let placement = TextLayout.placement(for: draft, onDarkPaper: paper.isDark),
              placement.style != appliedStyle || placement.color != appliedColor else { return }
        appliedStyle = placement.style
        appliedColor = placement.color
        let attributes = TextLayout.attributes(for: placement.style, color: placement.color)
        let inset = placement.style.padding
        textView.textContainerInset = UIEdgeInsets(top: inset, left: inset, bottom: inset, right: inset)
        let storage = textView.textStorage
        storage.beginEditing()
        storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        storage.endEditing()
        textView.typingAttributes = attributes
    }

    private func place() {
        guard let placement = TextLayout.placement(for: draft, onDarkPaper: paper.isDark) else { return }
        let area = placement.textFrame
        let center = CGPoint(x: area.midX, y: area.midY).applying(draft.rotationTransform)
        let turn = CGAffineTransform(rotationAngle: draft.rotation).scaledBy(x: camera.zoom, y: camera.zoom)
        // Bounds and centre do not depend on the transform, so the text wraps in page points.
        if textView.bounds.size != area.size { textView.bounds = CGRect(origin: .zero, size: area.size) }
        textView.center = camera.toView(center)
        if textView.transform != turn { textView.transform = turn }

        let empty = draft.withTextBox(draft.textBox?.with(text: ""))
        backdrop.show(ItemPicture(items: [empty], strokes: ink, paper: paper), camera: camera, canvas: bounds)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let quad = SelectionFrame(rect: draft.frame, rotation: draft.rotation).quad(moved: .identity, camera: camera)
        let path = CGMutablePath()
        path.addLines(between: quad.corners)
        path.closeSubpath()
        outline.path = path
        outline.strokeColor = UIColor.mediaAccent.resolvedColor(with: traitCollection).withAlphaComponent(0.6).cgColor
        CATransaction.commit()
        sharpen()
    }

    /// Redraws the letters for the current zoom once it has settled.
    private func sharpen() {
        let size = textView.bounds.size
        let most = (Self.pixelLimit / max(size.width * size.height, 1)).squareRoot()
        let display = max(traitCollection.displayScale, 1)
        let scale = min(max(display * camera.zoom, display), max(most, display))
        guard abs(scale - textView.contentScaleFactor) > 0.01 else { return }
        sharpening?.cancel()
        sharpening = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled, let self else { return }
            Self.setScale(scale, of: self.textView)
        }
    }

    private static func setScale(_ scale: CGFloat, of view: UIView) {
        view.contentScaleFactor = scale
        view.setNeedsDisplay()
        for child in view.subviews { setScale(scale, of: child) }
    }

    // MARK: Keyboard

    private func keyboardMoved() {
        let height = max(0, bounds.maxY - keyboardProbe.frame.maxY)
        guard abs(height - keyboardHeight) > 0.5 else { return }
        keyboardHeight = height
        Task { [weak self] in
            guard let self, !self.isFinished else { return }
            self.model.keyboardInset = height
            // The canvas takes over the new inset with the next interface update.
            try? await Task.sleep(for: .milliseconds(50))
            self.revealCaret()
        }
    }

    private func revealCaret() {
        guard !isFinished, textView.isFirstResponder, let range = textView.selectedTextRange,
              let placement = TextLayout.placement(for: draft, onDarkPaper: paper.isDark) else { return }
        let caret = textView.caretRect(for: range.end)
        guard caret.minX.isFinite, caret.minY.isFinite, !caret.isNull else { return }
        let area = placement.textFrame
        model.viewport.reveal(caret.offsetBy(dx: area.minX, dy: area.minY).applying(draft.rotationTransform))
    }

    // MARK: Typing

    func textViewDidChange(_ textView: UITextView) {
        guard !isFinished, let box = draft.textBox else { return }
        draft = fitted(draft.withTextBox(box.with(text: textView.text ?? "")))
        model.media.draft = draft
        if textView.textStorage.length == 0, let appliedStyle, let appliedColor {
            textView.typingAttributes = TextLayout.attributes(for: appliedStyle, color: appliedColor)
        }
        place()
        revealCaret()
    }

    /// Called through `EditorModel.finishEditing()`.
    private func commit() {
        guard !isFinished else { return }
        // Accepts a pending autocorrection, which may change the text once more.
        textView.resignFirstResponder()
        isFinished = true
        sharpening?.cancel()
        model.commitEditor = nil
        if let latest = model.media.draft, latest.id == draft.id { draft = fitted(latest) }
        model.media.draft = nil
        model.keyboardInset = 0
        let box = draft.textBox
        if case .shape = draft.content, box?.text.isEmpty != false, box?.link == nil {
            draft = draft.withTextBox(nil)
        }
        model.finishEditing(with: draft)
    }

    // MARK: Touches

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

/// Keeps undo inside the text and finishes on Escape.
final class PageTextView: UITextView {
    var onFinish: (() -> Void)?

    override var keyCommands: [UIKeyCommand]? {
        let commands = [
            UIKeyCommand(input: "z", modifierFlags: .command, action: #selector(undoTyping)),
            UIKeyCommand(input: "z", modifierFlags: [.command, .shift], action: #selector(redoTyping)),
            UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(finishTyping)),
        ]
        for command in commands { command.wantsPriorityOverSystemBehavior = true }
        return commands
    }

    @objc private func undoTyping() { if undoManager?.canUndo == true { undoManager?.undo() } }
    @objc private func redoTyping() { if undoManager?.canRedo == true { undoManager?.redo() } }
    @objc private func finishTyping() { onFinish?() }
}

/// Tells when layout moved it. Used to follow the keyboard guide.
private final class LayoutProbe: UIView {
    var onLayout: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}
