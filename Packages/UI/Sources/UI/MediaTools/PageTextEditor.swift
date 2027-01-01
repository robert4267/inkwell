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
    private var draft: PageItem { didSet { if draft != oldValue { measure() } } }
    /// Where the draft's text goes. Worked out once per change, not in every frame of a pinch.
    private var placement: TextPlacement?
    private var textArea = CGRect.zero
    /// The item does not get lower than this while typing.
    private let minimumHeight: CGFloat
    private var camera = PageTransform.identity

    private let backdrop = ItemPictureView(frame: .zero)
    private let outline = CAShapeLayer()
    private let textView = PageTextView(usingTextLayoutManager: false)
    private let keyboardProbe = LayoutProbe(frame: .zero)
    /// What the text view shows.
    private var applied: TextPlacement?
    /// Chosen for the next letters. Holds until the caret moves.
    private var chosen: (run: TextRun, caret: Int)?
    /// True while this view changes the text itself.
    private var isEditingText = false
    /// Takes taps on checkboxes. Has no place of its own, see `hitTest`.
    private let boxTarget = UIView()
    private var keyboardHeight: CGFloat = 0
    /// The letters about to be typed and their look, when it differs from the box.
    private var typed: (run: TextRun, range: NSRange)?
    private var sharpening: Task<Void, Never>?
    private var isFinished = false
    /// What the text was before typing.
    private let original: String
    /// Where the page was tapped to open the text, in page space.
    private let openedAt: CGPoint?
    private let pan = UIPanGestureRecognizer()
    /// Middle of the fingers of a pinch on the text.
    private var pinchPlace: CGPoint?

    init(model: EditorModel, item: PageItem) {
        self.model = model
        paper = model.page.paper
        draft = Self.prepared(item, style: model.tools.text)
        minimumHeight = draft.chosenHeight
        original = item.textBox?.text ?? ""
        openedAt = model.editingPoint
        let area = BackdropRenderer().extent(of: item)
        ink = model.page.strokes.filter { $0.bounds?.intersects(area) == true }
        super.init(frame: .zero)

        measure()
        backgroundColor = .clear
        outline.fillColor = nil
        outline.lineWidth = 1
        outline.opacity = 0
        addSubview(backdrop)
        layer.addSublayer(outline)
        setUpTextView()
        setUpKeyboardProbe()
        setUpMoving()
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
        textView.onLook = { [weak self] key in self?.toggleLook(key) }
        addSubview(textView)
        addSubview(boxTarget)
        boxTarget.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(boxTapped)))
        textView.text = draft.textBox?.text ?? ""
        applyStyle()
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
            self.model.media.editor = self
            if let place = self.openedAt { self.putCaret(at: place) }
            self.report()
            self.textView.becomeFirstResponder()
        }
    }

    // MARK: Updates

    func update(draft new: PageItem?, camera: PageTransform) {
        guard !isFinished else { return }
        self.camera = camera
        if let new, new.id == draft.id, new != draft {
            keepForUndo()
            draft = fitted(new)
            model.keepDraft(draft)
        }
        applyStyle()
        place()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The keyboard lays this view out inside its own animation, which must not carry the text along.
        UIView.performWithoutAnimation { place() }
    }

    private func fitted(_ item: PageItem) -> PageItem { item.fittingText(minimumHeight: minimumHeight) }

    /// A text box that grows over the lower edge of the page moves up. Text on the lines of the paper stays on them.
    private func onPage(_ item: PageItem) -> PageItem {
        let over = item.frame.maxY - model.page.size.height
        guard case .text(let box) = item.content, box.style.lineHeight == nil, item.rotation == 0,
              over > 0, item.frame.minY > 0 else { return item }
        return item.with(frame: item.frame.offsetBy(dx: 0, dy: -min(item.frame.minY, over)))
    }

    private func measure() {
        placement = TextLayout.placement(for: draft, onDarkPaper: paper.isDark)
        textArea = placement?.textFrame ?? .zero
    }

    /// Dresses the text again when the draft was changed from outside.
    private func applyStyle() {
        guard let placement, applied.map({ $0.style != placement.style || $0.color != placement.color
            || $0.spans != placement.spans || $0.isOnDark != placement.isOnDark }) ?? true else { return }
        applied = placement
        let inset = placement.style.padding
        textView.textContainerInset = UIEdgeInsets(top: inset, left: inset, bottom: inset, right: inset)
        let storage = textView.textStorage, dressed = placement.attributedText
        if dressed.length == storage.length {
            storage.beginEditing()
            dressed.enumerateAttributes(in: NSRange(location: 0, length: dressed.length)) { attributes, range, _ in
                storage.setAttributes(attributes, range: range)
            }
            storage.endEditing()
        }
        dressTyping(as: typingRun)
        guard window != nil else { return }
        // SwiftUI is still updating here.
        Task { [weak self] in self?.report() }
    }

    private func place() {
        guard placement != nil else { return }
        let area = textArea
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

    // MARK: Moving the page

    /// The open text covers the canvas, so fingers on it have to move the page from here.
    private func setUpMoving() {
        pan.addTarget(self, action: #selector(panned))
        pan.maximumNumberOfTouches = 1
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched))
        for recognizer in [pan, pinch] {
            recognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            addGestureRecognizer(recognizer)
        }
    }

    @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
        let way = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        model.viewport.scroll(by: CGVector(dx: way.x, dy: way.y))
    }

    @objc private func pinched(_ recognizer: UIPinchGestureRecognizer) {
        let place = recognizer.location(in: self), scale = recognizer.scale
        recognizer.scale = 1
        // With one finger left the middle jumps.
        guard recognizer.state == .began || recognizer.state == .changed, recognizer.numberOfTouches > 1 else {
            pinchPlace = nil
            return
        }
        if let old = pinchPlace { model.viewport.scroll(by: CGVector(dx: place.x - old.x, dy: place.y - old.y)) }
        pinchPlace = place
        model.viewport.setZoom(model.viewport.zoom * scale, around: place, animated: false)
    }

    /// The caret and the ends of a selection can be dragged themselves.
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard recognizer === pan, textView.isFirstResponder, let range = textView.selectedTextRange else {
            return super.gestureRecognizerShouldBegin(recognizer)
        }
        let place = recognizer.location(in: textView), reach = 24 / max(camera.zoom, 0.01)
        return ![range.start, range.end].contains {
            textView.caretRect(for: $0).insetBy(dx: -reach, dy: -reach).contains(place)
        }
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
        guard !isFinished, textView.isFirstResponder, let range = textView.selectedTextRange else { return }
        let caret = textView.caretRect(for: range.end)
        guard caret.minX.isFinite, caret.minY.isFinite, !caret.isNull else { return }
        model.viewport.reveal(caret.offsetBy(dx: textArea.minX, dy: textArea.minY).applying(draft.rotationTransform))
    }

    /// `point` is in page space.
    private func putCaret(at point: CGPoint) {
        let flat = point.applying(draft.rotationTransform.inverted())
        guard let place = textView.closestPosition(to: CGPoint(x: flat.x - textArea.minX, y: flat.y - textArea.minY))
        else { return }
        textView.selectedRange = NSRange(location: textView.offset(from: textView.beginningOfDocument, to: place), length: 0)
    }

    // MARK: Undo

    /// Takes back the last thing done in this text. False when there is nothing left.
    func undoTyping() -> Bool {
        guard !isFinished, let manager = textView.undoManager, manager.canUndo else { return false }
        manager.undo()
        finishStep()
        return true
    }

    func redoTyping() -> Bool {
        guard !isFinished, let manager = textView.undoManager, manager.canRedo else { return false }
        manager.redo()
        finishStep()
        return true
    }

    private func finishStep() {
        if textView.text != draft.textBox?.text { textChanged() }
        report()
        revealCaret()
    }

    /// Makes the change of look that follows a step of its own. The text view does this only for letters.
    private func keepForUndo() {
        guard let manager = textView.undoManager else { return }
        let old = draft
        manager.beginUndoGrouping()
        manager.registerUndo(withTarget: self) { editor in MainActor.assumeIsolated { editor.restore(old) } }
        manager.endUndoGrouping()
    }

    private func restore(_ old: PageItem) {
        guard !isFinished, let box = old.textBox else { return }
        // Undoing this is redo.
        keepForUndo()
        draft = fitted(old.withTextBox(box.with(text: textView.text ?? "")))
        model.media.draft = draft
        model.keepDraft(draft)
        applyStyle()
        place()
        reportSoon()
    }

    /// While undo is still running, it does not know yet whether there is something to redo.
    private func reportSoon() { Task { [weak self] in self?.report() } }

    // MARK: Typing

    /// Whether the text still ends on the page after `edit`, or gets no lower than it was.
    private func fits(_ edit: TextEdit) -> Bool {
        guard case .text(let box) = draft.content, draft.rotation == 0, !edit.text.isEmpty,
              NSMaxRange(edit.range) <= box.text.utf16.count else { return true }
        let end = model.page.size.height
        // One letter makes at most one more line, so most of them need no measuring.
        if edit.text.utf16.count == 1, draft.frame.maxY + TextLayout.lineHeight(for: box.style) * 2 < end { return true }
        let new = onPage(fitted(draft.withTextBox(box.applying([edit]))))
        return new.frame.maxY <= max(end, draft.frame.maxY) + 0.5
    }

    private func sayPageIsFull() {
        if model.media.problem == nil { model.media.problem = MediaSession.pageFull }
    }

    /// Puts pasted text at the caret or over the selection. False when typing is over.
    func insert(_ text: String) -> Bool {
        guard !isFinished else { return false }
        let edit = TextEdit(range: textView.selectedRange, text: text)
        guard fits(edit) else {
            sayPageIsFull()
            return true
        }
        perform([edit], selecting: NSRange(location: edit.range.location + text.utf16.count, length: 0))
        textChanged()
        return true
    }

    func textViewDidChange(_ textView: UITextView) {
        if !isEditingText { textChanged() }
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard !isEditingText, !isFinished, window != nil else { return }
        if chosen?.caret != textView.selectedRange.location || textView.selectedRange.length > 0 { chosen = nil }
        report()
        // Arrow keys can move it out of sight.
        if textView.selectedRange.length == 0 { revealCaret() }
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        let isPlain = !isEditingText && textView.markedTextRange == nil
        let listEdit = isPlain && text == "\n" ? TextLists.newLine(in: textView.text ?? "", at: range) : nil
        if isPlain, !fits(listEdit ?? TextEdit(range: range, text: text)) {
            sayPageIsFull()
            return false
        }
        typed = isEditingText ? nil : typingRun.map { ($0, NSRange(location: range.location, length: text.utf16.count)) }
        guard let edit = listEdit else { return true }
        perform([edit], selecting: NSRange(location: edit.range.location + edit.text.utf16.count, length: 0))
        textChanged()
        return false
    }

    /// Text views do not always give typed letters our own attribute.
    private func dressTyped() {
        defer { typed = nil }
        let storage = textView.textStorage
        guard let (run, range) = typed, NSMaxRange(range) <= storage.length else { return }
        var plain: [NSRange] = []
        storage.enumerateAttribute(.textRun, in: range) { value, part, _ in if value == nil { plain.append(part) } }
        for part in plain { dress(part, as: run) }
    }

    /// Reads everything back from the text view.
    private func textChanged() {
        guard !isFinished, let box = draft.textBox else { return }
        let storage = textView.textStorage
        // Text that is still being composed, or taken back by undo, must not be touched.
        let isUndoing = textView.undoManager?.isUndoing == true || textView.undoManager?.isRedoing == true
        if textView.markedTextRange == nil, !isUndoing {
            dressTyped()
            let edits = TextLists.renumber(textView.text ?? "", after: box.text)
            if !edits.isEmpty { perform(edits, selecting: TextLists.moved(textView.selectedRange, by: edits)) }
        }
        if textView.markedTextRange == nil { TextLayout.alignListItems(in: storage) }
        draft = onPage(fitted(draft.withTextBox(TextBox(text: textView.text ?? "", style: box.style, link: box.link,
                                                        spans: TextLayout.spans(in: storage, style: box.style)))))
        applied = placement
        if storage.length == 0 { dressTyping(as: nil) }
        model.media.draft = draft
        model.keepDraft(draft)
        report()
        if isUndoing { reportSoon() }
        place()
        revealCaret()
    }

    /// Goes through the text view, not its storage, so that undo stays right.
    private func perform(_ edits: [TextEdit], selecting selection: NSRange) {
        isEditingText = true
        defer { isEditingText = false }
        for edit in edits.reversed() {
            guard let start = textView.position(from: textView.beginningOfDocument, offset: edit.range.location),
                  let end = textView.position(from: start, offset: edit.range.length),
                  let range = textView.textRange(from: start, to: end) else { continue }
            let look = run(near: edit.range.location)
            dressTyping(as: look)
            textView.replace(range, withText: edit.text)
            dress(NSRange(location: edit.range.location, length: edit.text.utf16.count), as: look)
        }
        textView.selectedRange = selection
        dressTyping(as: runAtCaret)
    }

    // MARK: Looks

    private var typingRun: TextRun? { chosen?.run ?? runAtCaret }

    private var runAtCaret: TextRun? { run(near: textView.selectedRange.location) }

    /// The look that text typed at `location` gets: that of the letter before it, or of the one after
    /// it at the start of a paragraph.
    private func run(near location: Int) -> TextRun? {
        let storage = textView.textStorage, text = storage.string as NSString
        guard text.length > 0 else { return nil }
        func isBreak(_ i: Int) -> Bool { text.character(at: i) == 10 }
        var place = min(max(location - 1, 0), text.length - 1)
        if location > 0, location < text.length, isBreak(location - 1), !isBreak(location) { place = location }
        return storage.attribute(.textRun, at: place, effectiveRange: nil) as? TextRun
    }

    private func dressTyping(as run: TextRun?) {
        guard let placement else { return }
        textView.typingAttributes = placement.attributes(for: run)
    }

    private func dress(_ range: NSRange, as run: TextRun?) {
        guard let placement, range.length > 0, NSMaxRange(range) <= textView.textStorage.length else { return }
        // The paragraph keeps its indent until lists are aligned again.
        var attributes = placement.attributes(for: run)
        attributes[.paragraphStyle] = textView.textStorage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil)
            ?? attributes[.paragraphStyle]
        textView.textStorage.setAttributes(attributes, range: range)
    }

    /// Changes the selected letters, or else the ones typed next. False when there is no text yet,
    /// so that the whole box should change.
    func change(_ look: TextLook) -> Bool {
        guard !isFinished, let box = draft.textBox, textView.textStorage.length > 0 else { return false }
        let range = textView.selectedRange
        guard range.length > 0 else {
            var run = typingRun ?? TextRun(box.style)
            look.apply(to: &run)
            chosen = (run, range.location)
            dressTyping(as: run)
            report()
            return true
        }
        keepForUndo()
        var changed: [(range: NSRange, run: TextRun)] = []
        textView.textStorage.enumerateAttribute(.textRun, in: range) { value, part, _ in
            var run = value as? TextRun ?? TextRun(box.style)
            look.apply(to: &run)
            changed.append((part, run))
        }
        textView.textStorage.beginEditing()
        // One paragraph style per piece would spread the first indent over all of them.
        for (part, run) in changed { dressLetters(part, as: run) }
        textView.textStorage.endEditing()
        textChanged()
        return true
    }

    /// Command with B, I or U.
    private func toggleLook(_ key: String) {
        let look = model.currentLook
        switch key {
        case "b": model.changeLook(.bold(!look.isBold))
        case "i": model.changeLook(.italic(!look.isItalic))
        case "u": model.changeLook(.underlined(!look.isUnderlined))
        default: break
        }
    }

    /// Like `dress`, for a range that may cover several paragraphs.
    private func dressLetters(_ range: NSRange, as run: TextRun) {
        guard let placement else { return }
        var attributes = placement.attributes(for: run)
        attributes[.paragraphStyle] = nil
        textView.textStorage.removeAttribute(.underlineStyle, range: range)
        textView.textStorage.addAttributes(attributes, range: range)
    }

    /// Tells the option pill what is in hand.
    private func report() {
        guard !isFinished, let box = draft.textBox else { return }
        let selection = textView.selectedRange, text = textView.text ?? ""
        var look: TextRun?
        if selection.length > 0, NSMaxRange(selection) <= textView.textStorage.length {
            textView.textStorage.enumerateAttribute(.textRun, in: selection) { value, _, _ in
                let run = value as? TextRun ?? TextRun(box.style)
                guard var all = look else {
                    look = run
                    return
                }
                all.isBold = all.isBold && run.isBold
                all.isItalic = all.isItalic && run.isItalic
                all.isUnderlined = all.isUnderlined && run.isUnderlined
                look = all
            }
        }
        let new = TypingState(look: look ?? typingRun ?? TextRun(box.style), list: TextLists.kind(in: text, at: selection),
                              canRedo: textView.undoManager?.canRedo == true)
        if model.media.typing != new { model.media.typing = new }
    }

    // MARK: Lists

    func toggleList(_ kind: ListKind) {
        guard !isFinished else { return }
        let selection = textView.selectedRange
        let edits = TextLists.toggle(kind, in: textView.text ?? "", at: selection)
        perform(edits, selecting: TextLists.moved(selection, by: edits))
        textChanged()
    }

    /// Start of the paragraph whose checkbox is at `point`.
    private func checkbox(at point: CGPoint) -> Int? {
        let text = textView.text ?? "", place = convert(point, to: textView)
        let manager = textView.layoutManager, inset = textView.textContainerInset
        // Easier to hit on its free side.
        let extra = 16 / camera.zoom
        for (paragraph, marker) in TextLists.items(in: text) {
            guard case .box = marker else { continue }
            let glyphs = manager.glyphRange(forCharacterRange: NSRange(location: paragraph.location, length: marker.length),
                                            actualCharacterRange: nil)
            let box = manager.boundingRect(forGlyphRange: glyphs, in: textView.textContainer)
                .offsetBy(dx: inset.left, dy: inset.top)
            if CGRect(x: box.minX - extra, y: box.minY, width: box.width + extra, height: box.height).contains(place) {
                return paragraph.location
            }
        }
        return nil
    }

    @objc private func boxTapped(_ recognizer: UITapGestureRecognizer) {
        guard !isFinished, let start = checkbox(at: recognizer.location(in: self)),
              let edit = TextLists.tick(in: textView.text ?? "", at: start) else { return }
        perform([edit], selecting: textView.selectedRange)
        textChanged()
    }

    /// Called through `EditorModel.finishEditing()`.
    private func commit() {
        guard !isFinished else { return }
        // Accepts a pending autocorrection, which may change the text once more.
        textView.resignFirstResponder()
        isFinished = true
        textView.undoManager?.removeAllActions(withTarget: self)
        sharpening?.cancel()
        model.commitEditor = nil
        model.media.editor = nil
        model.media.typing = nil
        if let latest = model.media.draft, latest.id == draft.id { draft = fitted(latest) }
        model.media.draft = nil
        model.keyboardInset = 0
        let box = draft.textBox
        if case .shape = draft.content, box?.text.isEmpty != false, box?.link == nil {
            draft = draft.withTextBox(nil)
        }
        if case .text(let box) = draft.content, box.link == nil, box.text != original,
           let url = LinkText.address(in: box.text) {
            draft = draft.withTextBox(box.with(link: .url(url)))
        }
        model.finishEditing(with: draft)
    }

    // MARK: Touches

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if self.point(inside: point, with: event), !isFinished, checkbox(at: point) != nil { return boxTarget }
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

/// Keeps undo inside the text and finishes on Escape.
final class PageTextView: UITextView {
    /// The system leaves the zoom out, which makes VoiceOver's frame too large or too small.
    override var accessibilityFrame: CGRect {
        get { UIAccessibility.convertToScreenCoordinates(bounds, in: self) }
        set { super.accessibilityFrame = newValue }
    }

    var onFinish: (() -> Void)?
    /// Gets the letter pressed together with Command.
    var onLook: ((String) -> Void)?

    override var keyCommands: [UIKeyCommand]? {
        let commands = [
            UIKeyCommand(input: "z", modifierFlags: .command, action: #selector(undoTyping)),
            UIKeyCommand(input: "z", modifierFlags: [.command, .shift], action: #selector(redoTyping)),
            UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(finishTyping)),
        ] + ["b", "i", "u"].map { UIKeyCommand(input: $0, modifierFlags: .command, action: #selector(lookPressed)) }
        for command in commands { command.wantsPriorityOverSystemBehavior = true }
        return commands
    }

    @objc private func undoTyping() { if undoManager?.canUndo == true { undoManager?.undo() } }
    @objc private func redoTyping() { if undoManager?.canRedo == true { undoManager?.redo() } }
    @objc private func finishTyping() { onFinish?() }
    @objc private func lookPressed(_ command: UIKeyCommand) { if let key = command.input { onLook?(key) } }
}

/// Tells when layout moved it. Used to follow the keyboard guide.
private final class LayoutProbe: UIView {
    var onLayout: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}
