import SwiftUI

/// Tab row and main toolbar.
struct EditorBars: View {
    let model: EditorModel
    let version: String
    private let settings = ChromeSettings.shared

    var body: some View {
        VStack(spacing: 0) {
            TabRow(model: model)
            ToolRow(model: model, version: version)
        }
        .background { EditorShortcuts(model: model) }
        .onChange(of: settings.turnsVertically, initial: true) { _, vertical in
            model.viewport.turnAxis = vertical ? .vertical : .horizontal
        }
    }
}

/// Dark row with the home button and the open notebooks.
struct TabRow: View {
    let model: EditorModel
    @State private var renamed: EditorDocument?
    @State private var isRenaming = false
    @State private var title = ""
    @State private var width: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Copies, because SwiftUI may call the closure of the reader off the main thread.
        let model = model, current = model.document.id, shownWidth = width
        let scrolling = reduceMotion ? Motion.reduced : Motion.standard
        let rename: @MainActor (EditorDocument) -> Void = { startRenaming($0) }
        HStack(alignment: .bottom, spacing: 0) {
            home
            ScrollViewReader { @Sendable scroll in
                ScrollView(.horizontal) { TabStrip(model: model, rename: rename) }
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    .onChange(of: current) { _, id in withAnimation(scrolling) { scroll.scrollTo(id) } }
                    // Turning the iPad must not leave the open notebook out of sight.
                    .onChange(of: shownWidth) { scroll.scrollTo(current) }
            }
            .onGeometryChange(for: CGFloat.self) { @Sendable in $0.size.width } action: { width = $0 }
            Button { model.goHome?() } label: { BarIcon(icon: .plus) }
                .buttonStyle(ChromeButtonStyle())
                .accessibilityLabel("Open another notebook")
        }
        .padding(.horizontal, 6)
        .frame(height: 46)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .background(ChromeColor.tabs, ignoresSafeAreaEdges: [.top, .horizontal])
        .alert("Rename notebook", isPresented: $isRenaming, presenting: renamed) { document in
            TextField("Name", text: $title)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { document.title = name }
            }
        }
    }

    private var home: some View {
        Button { model.goHome?() } label: { BarIcon(icon: .home) }
            .buttonStyle(ChromeButtonStyle())
            .accessibilityLabel("Library")
    }

    private func startRenaming(_ document: EditorDocument) {
        renamed = document
        title = document.title
        isRenaming = true
    }
}

private struct TabStrip: View {
    let model: EditorModel
    let rename: @MainActor (EditorDocument) -> Void

    nonisolated init(model: EditorModel, rename: @escaping @MainActor (EditorDocument) -> Void) {
        self.model = model
        self.rename = rename
    }

    var body: some View {
        let model = model, rename = rename
        HStack(spacing: 2) {
            ForEach(model.workspace.documents) { @Sendable document in
                TabCell(model: model, document: document, rename: rename)
            }
        }
        .motion(Motion.standard, value: model.workspace.documents.map(\.id))
    }
}

/// One open notebook: its name and the button that closes it.
private struct TabCell: View {
    let model: EditorModel
    let document: EditorDocument
    let rename: @MainActor (EditorDocument) -> Void

    nonisolated init(model: EditorModel, document: EditorDocument,
                     rename: @escaping @MainActor (EditorDocument) -> Void) {
        self.model = model
        self.document = document
        self.rename = rename
    }

    var body: some View { tab.id(document.id).slides(from: .bottom) }

    private var tab: some View {
        let isActive = document === model.document
        return HStack(spacing: 0) {
            if isActive {
                Menu {
                    Button { rename(document) } label: { Label("Rename", chrome: .rename) }
                    Button { model.close(document) } label: { Label("Close tab", chrome: .close) }
                    if model.workspace.documents.count > 1 {
                        Button { model.closeOthers() } label: { Label("Close other tabs", chrome: .closeOthers) }
                    }
                } label: {
                    tabLabel(document, isActive: true)
                }
                .menuStyle(.button)
                .labelStyle(.titleAndIcon)
                .accessibilityLabel(document.title)
                .accessibilityHint("Shows rename and close")
                .accessibilityAddTraits(.isSelected)
                .transition(.identity)
            } else {
                Button { show(document) } label: { tabLabel(document, isActive: false) }
                    .accessibilityLabel(document.title)
                    .transition(.identity)
            }
            Button { model.close(document) } label: {
                ChromeIcon.close.image
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Close \(document.title)")
        }
        .buttonStyle(ChromeButtonStyle())
        .foregroundStyle(.white.opacity(isActive ? 1 : 0.8))
        .padding(.leading, 14)
        .frame(height: 46)
        .background(alignment: .bottom) {
            UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10)
                .fill(ChromeColor.bar)
                .frame(height: 38)
                .opacity(isActive ? 1 : 0)
                .motion(Motion.quick, value: isActive)
        }
    }

    /// Takes the same room whether active or not, so the tabs stay where they are when another one is chosen.
    private func tabLabel(_ document: EditorDocument, isActive: Bool) -> some View {
        HStack(spacing: 6) {
            // A tab in a scroll view is never offered a width, so the text cannot shorten itself.
            SteadyText(document.title.count > 26 ? "\(document.title.prefix(25))…" : document.title,
                       size: 15, isBold: isActive)
                .padding(.top, 6)
            ChromeIcon.chevron.image
                .font(.system(size: 11, weight: .semibold))
                .opacity(isActive ? 1 : 0)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
    }

    private func show(_ document: EditorDocument) {
        // A closed tab can still be tapped while it slides away.
        let isOpen = model.workspace.documents.contains { $0 === document }
        guard isOpen, document !== model.document else { return }
        model.open(document)
    }
}
