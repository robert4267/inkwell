import SwiftUI
import UIKit

/// Shortcuts for a hardware keyboard. They are absent while someone types, so that text fields
/// keep undo, copy, paste, delete and the rest for themselves.
struct EditorShortcuts: View {
    let model: EditorModel
    @State private var isTyping = false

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
    }

    /// Command with 1 to 9, in the order of the toolbar.
    private var tools: some View {
        ForEach(Array(ChromeSettings.shared.toolbar.visible.prefix(9).enumerated()), id: \.element) { i, kind in
            Button(kind.chromeTitle) { model.send(.select(kind)) }
                .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
        }
    }
}
