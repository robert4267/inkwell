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

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            home
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    HStack(spacing: 2) {
                        ForEach(model.workspace.documents) { document in
                            tab(document).id(document.id)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .onChange(of: model.document.id) { _, id in scroll.scrollTo(id) }
            }
            Button { model.addDocument() } label: { BarIcon(icon: .plus) }
                .buttonStyle(ChromeButtonStyle())
                .accessibilityLabel("New notebook")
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

    /// The library arrives in Slice 5. Until then this lists what is open.
    private var home: some View {
        Menu {
            Section("Open notebooks") {
                ForEach(model.workspace.documents) { document in
                    Button { show(document) } label: {
                        Label(document.title, chrome: document === model.document ? .checkmark : .notebook)
                    }
                }
            }
            Button { model.addDocument() } label: { Label("New notebook", chrome: .plus) }
        } label: {
            BarIcon(icon: .home)
        }
        .menuStyle(.button)
        .buttonStyle(ChromeButtonStyle())
        .accessibilityLabel("Notebooks")
    }

    private func tab(_ document: EditorDocument) -> some View {
        let isActive = document === model.document
        return HStack(spacing: 0) {
            if isActive {
                Menu {
                    Button { rename(document) } label: { Label("Rename", chrome: .rename) }
                    if model.workspace.documents.count > 1 {
                        Button { model.close(document) } label: { Label("Close tab", chrome: .close) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        tabTitle(document)
                        ChromeIcon.chevron.image.font(.system(size: 11, weight: .semibold))
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .menuStyle(.button)
                .accessibilityLabel(document.title)
                .accessibilityHint("Shows rename and close")
                .accessibilityAddTraits(.isSelected)
            } else {
                Button { show(document) } label: {
                    tabTitle(document).frame(minHeight: 44).contentShape(.rect)
                }
            }
            if model.workspace.documents.count > 1 {
                Button { model.close(document) } label: {
                    ChromeIcon.close.image
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Close \(document.title)")
            }
        }
        .buttonStyle(ChromeButtonStyle())
        .foregroundStyle(.white.opacity(isActive ? 1 : 0.8))
        .padding(.leading, 14)
        .padding(.trailing, model.workspace.documents.count > 1 ? 0 : 14)
        .frame(height: 46)
        .background(alignment: .bottom) {
            if isActive {
                UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10)
                    .fill(ChromeColor.bar)
                    .frame(height: 38)
            }
        }
    }

    private func tabTitle(_ document: EditorDocument) -> some View {
        // A tab in a scroll view is never offered a width, so the text cannot shorten itself.
        Text(document.title.count > 26 ? "\(document.title.prefix(25))…" : document.title)
            .font(.system(size: 15, weight: document === model.document ? .semibold : .regular))
            .lineLimit(1)
            .padding(.top, 6)
    }

    private func show(_ document: EditorDocument) {
        if document !== model.document { model.open(document) }
    }

    private func rename(_ document: EditorDocument) {
        renamed = document
        title = document.title
        isRenaming = true
    }
}
