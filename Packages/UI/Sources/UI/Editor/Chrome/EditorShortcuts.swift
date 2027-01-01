import GameController
import SwiftUI
import UIKit

/// Shortcuts for a hardware keyboard. They are absent while someone types, so that text fields
/// keep undo, copy, paste, delete and the rest for themselves.
struct EditorShortcuts: View {
    let model: EditorModel
    @State private var isTyping = false
    @Environment(\.isEnabled) private var isEnabled

    private static let began = [UITextField.textDidBeginEditingNotification,
                                UITextView.textDidBeginEditingNotification]
    private static let ended = [UITextField.textDidEndEditingNotification,
                                UITextView.textDidEndEditingNotification]

    init(model: EditorModel) { self.model = model }

    var body: some View {
        ZStack {
            if !isTyping, model.editingItem == nil {
                editing
                if model.selection != nil { selection }
                pages
                tools
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        // Hiding alone leaves the buttons themselves in the tree.
        .accessibilityElement(children: .ignore)
        .accessibilityHidden(true)
        // Outside of what is see-through, so that it can take the keys.
        .background {
            PageKeys(model: model, isActive: isEnabled && !isTyping && model.editingItem == nil)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .onReceive(center.publisher(for: Self.began[0])) { _ in isTyping = true }
        .onReceive(center.publisher(for: Self.began[1])) { _ in isTyping = true }
        .onReceive(center.publisher(for: Self.ended[0])) { _ in isTyping = false }
        .onReceive(center.publisher(for: Self.ended[1])) { _ in isTyping = false }
    }

    private var center: NotificationCenter { .default }

    @ViewBuilder
    private var editing: some View {
        Button("Undo") { model.undo() }.keyboardShortcut("z", modifiers: .command)
        Button("Redo") { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
        Button("Paste") { model.pasteNewest() }.keyboardShortcut("v", modifiers: .command)
    }

    @ViewBuilder
    private var selection: some View {
        Button("Copy") { model.copySelection() }.keyboardShortcut("c", modifiers: .command)
        Button("Cut") { model.cutSelection() }.keyboardShortcut("x", modifiers: .command)
        Button("Duplicate") { model.duplicateSelection() }.keyboardShortcut("d", modifiers: .command)
        Button("Delete") { model.deleteSelection() }.keyboardShortcut(.delete, modifiers: [])
        Button("Deselect") { model.clearSelection() }.keyboardShortcut(.escape, modifiers: [])
    }

    @ViewBuilder
    private var pages: some View {
        Button("Next page") { model.goToPage(model.document.currentIndex + 1) }
            .keyboardShortcut(.pageDown, modifiers: [])
        Button("Previous page") { model.goToPage(model.document.currentIndex - 1) }
            .keyboardShortcut(.pageUp, modifiers: [])
        Button("Next page") { model.goToPage(model.document.currentIndex + 1) }
            .keyboardShortcut("]", modifiers: .command)
        Button("Previous page") { model.goToPage(model.document.currentIndex - 1) }
            .keyboardShortcut("[", modifiers: .command)
        Button("Add page") { model.addPage() }.keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(model.tools.isReadOnly)
    }

    /// Command with 1 to 9, in the order of the toolbar.
    private var tools: some View {
        let model = model
        return ForEach(Array(ChromeSettings.shared.toolbar.visible.prefix(9).enumerated()), id: \.element) { @Sendable i, kind in
            ToolKey(model: model, number: i + 1, kind: kind)
        }
    }
}

/// A view of its own, because SwiftUI may call the closure of a `ForEach` off the main thread.
private struct ToolKey: View {
    let model: EditorModel
    let number: Int
    let kind: ToolKind

    nonisolated init(model: EditorModel, number: Int, kind: ToolKind) {
        self.model = model
        self.number = number
        self.kind = kind
    }

    var body: some View {
        Button(kind.chromeTitle) { model.send(.select(kind)) }
            .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: .command)
    }
}

/// Keys without Command only reach the view that has the focus, so this one takes it while nobody types.
private struct PageKeys: UIViewRepresentable {
    let model: EditorModel
    let isActive: Bool

    func makeUIView(context: Context) -> PageKeyView { PageKeyView(model: model) }
    func updateUIView(_ view: PageKeyView, context: Context) { view.setActive(isActive) }
}

private final class PageKeyView: UIView {
    private let model: EditorModel
    private var isActive = false
    private var focusing: Task<Void, Never>?

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(keyboardCame), name: .GCKeyboardDidConnect, object: nil)
        center.addObserver(self, selector: #selector(keyboardWent), name: .GCKeyboardDidDisconnect, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    func setActive(_ value: Bool) {
        guard value != isActive else { return }
        isActive = value
        if value { takeFocus() } else { resignFirstResponder() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        takeFocus()
    }

    /// Waits a moment, because one text field may be making way for the next.
    private func takeFocus() {
        focusing?.cancel()
        focusing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, self.isActive, self.window != nil else { return }
            self.becomeFirstResponder()
        }
    }

    /// Only with a real keyboard. On iPadOS 27 the one on screen can open beside a menu for a view with the focus.
    override var canBecomeFirstResponder: Bool { isActive && hasKeyboard }

    private var hasKeyboard: Bool {
        #if DEBUG
        // The simulator always has one. The tests stand for an iPad without.
        if UserDefaults.standard.bool(forKey: "probe") { return false }
        #endif
        return GCKeyboard.coalesced != nil
    }
    /// The canvas has its own gestures for undo and redo.
    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    override var keyCommands: [UIKeyCommand]? {
        // Sheets and menus over the page have their own keys.
        guard isActive, window?.rootViewController?.presentedViewController == nil else { return nil }
        var commands = [
            UIKeyCommand(input: UIKeyCommand.inputPageDown, modifierFlags: [], action: #selector(nextPage)),
            UIKeyCommand(input: UIKeyCommand.inputPageUp, modifierFlags: [], action: #selector(previousPage)),
        ]
        if model.selection != nil {
            commands.append(UIKeyCommand(input: UIKeyCommand.inputDelete, modifierFlags: [], action: #selector(deleteSelection)))
            commands.append(UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(deselect)))
        }
        for command in commands { command.wantsPriorityOverSystemBehavior = true }
        return commands
    }

    @objc private func keyboardCame() { takeFocus() }
    @objc private func keyboardWent() { if !hasKeyboard { resignFirstResponder() } }
    @objc private func nextPage() { model.goToPage(model.document.currentIndex + 1) }
    @objc private func previousPage() { model.goToPage(model.document.currentIndex - 1) }
    @objc private func deleteSelection() { model.deleteSelection() }
    @objc private func deselect() { model.clearSelection() }
}
