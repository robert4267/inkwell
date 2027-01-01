import SwiftUI

enum ChromeSheet: Identifiable {
    case newPage(at: Int)
    case changeTemplate
    case customise
    case share

    var id: String {
        switch self {
        case .newPage(let index): "new\(index)"
        case .changeTemplate: "change"
        case .customise: "customise"
        case .share: "share"
        }
    }
}

/// Shared by the tool row and the page panel.
struct ChromeSheetView: View {
    let model: EditorModel
    let sheet: ChromeSheet

    var body: some View {
        switch sheet {
        case .newPage(let index): TemplateSheet(model: model, purpose: .newPage(at: index))
        case .changeTemplate: TemplateSheet(model: model, purpose: .change)
        case .customise: ToolbarCustomiser()
        case .share: ShareSheet(document: model.document, page: model.page.id)
        }
    }
}

/// Blue row with the tools. Narrow windows move what does not fit into menus.
struct ToolRow: View {
    let model: EditorModel
    let version: String
    @State private var sheet: ChromeSheet?
    /// Opened once the add-page popover is gone, because two presentations cannot overlap.
    @State private var nextSheet: ChromeSheet?
    @State private var isGoingToPage = false
    @State private var isClearing = false
    @State private var isDeleting = false
    @State private var pageNumber = ""
    /// Taken when the question opens. Reading the pages here would redo the whole row after every stroke.
    @State private var pageCount = 1

    var body: some View {
        let actions = BarActions(model: model, version: version) {
            openShare()
        } showSheet: {
            sheet = $0
        } showNextSheet: {
            nextSheet = $0
        } openNextSheet: {
            openNextSheet()
        } goToPage: {
            pageNumber = ""
            pageCount = model.document.pages.count
            isGoingToPage = true
        } clear: {
            isClearing = true
        } delete: {
            isDeleting = true
        }
        GeometryReader { @Sendable geometry in ToolBar(actions: actions, width: geometry.size.width) }
            .frame(height: 54)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .background(ChromeColor.bar, ignoresSafeAreaEdges: .horizontal)
            .modifier(ClearPageQuestion(model: model, isAsking: $isClearing))
            .modifier(RowQuestions(model: model, isGoingToPage: $isGoingToPage, isDeleting: $isDeleting,
                                   pageNumber: $pageNumber, pageCount: pageCount))
            .sheet(item: $sheet) { ChromeSheetView(model: model, sheet: $0) }
    }

    private func openNextSheet() {
        guard let next = nextSheet else { return }
        nextSheet = nil
        sheet = next
    }

    private func openShare() {
        // Text that is still being typed belongs in the file.
        model.finishEditing()
        sheet = .share
    }
}

private struct RowQuestions: ViewModifier {
    let model: EditorModel
    @Binding var isGoingToPage: Bool
    @Binding var isDeleting: Bool
    @Binding var pageNumber: String
    let pageCount: Int

    func body(content: Content) -> some View {
        content
        .alert("Go to page", isPresented: $isGoingToPage) {
            TextField("1 to \(pageCount)", text: $pageNumber).keyboardType(.numberPad)
            Button("Cancel", role: .cancel) {}
            // A number beyond the last page goes to the nearest one.
            Button("Go") { if let number = Int(pageNumber) { model.goToPage(min(max(number, 1), pageCount) - 1) } }
        }
        .alert("Delete this page?", isPresented: $isDeleting) {
            Button("Cancel", role: .cancel) {}
            Button("Delete page", role: .destructive) { model.deletePage(model.page.id) }
        } message: {
            Text("You can get it back from the deleted pages.")
        }
    }
}

/// What the buttons of the row need from it.
private struct BarActions: Sendable {
    let model: EditorModel
    let version: String
    let share: @MainActor () -> Void
    let showSheet: @MainActor (ChromeSheet) -> Void
    /// For after the add-page popover.
    let showNextSheet: @MainActor (ChromeSheet) -> Void
    let openNextSheet: @MainActor () -> Void
    let goToPage: @MainActor () -> Void
    let clear: @MainActor () -> Void
    let delete: @MainActor () -> Void
}

private struct ToolBar: View {
    let actions: BarActions
    let width: CGFloat

    /// SwiftUI may make this view off the main thread.
    nonisolated init(actions: BarActions, width: CGFloat) {
        self.actions = actions
        self.width = width
    }

    var body: some View {
        ToolBarContent(actions: actions, layout: BarLayout(width: width, arrangement: ChromeSettings.shared.toolbar,
                                                           active: actions.model.tools.kind))
    }
}

private struct ToolBarContent: View {
    let actions: BarActions
    let layout: BarLayout
    @State private var isAddingPage = false

    private var model: EditorModel { actions.model }

    var body: some View {
        HStack(spacing: BarLayout.groupGap) {
            leading
            Spacer(minLength: 0)
            centre
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, BarLayout.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .menuStyle(.button)
        .buttonStyle(ChromeButtonStyle())
        .menuOrder(.fixed)
        // Menus of newer systems may leave the icons out.
        .labelStyle(.titleAndIcon)
    }

    // MARK: Left

    private var leading: some View {
        HStack(spacing: BarLayout.gap) {
            toggle(.panel, "Page panel", isOn: model.showsPagePanel) { model.showsPagePanel.toggle() }
            if layout.showsReadOnly {
                toggle(.readOnly, "Read only", isOn: model.tools.isReadOnly) {
                    model.send(.setReadOnly(!model.tools.isReadOnly))
                }
            }
        }
    }

    private func toggle(_ icon: ChromeIcon, _ title: String, isOn: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) { BarIcon(icon: icon, isOn: isOn) }
            .hoverEffect(.highlight)
            .accessibilityLabel(title)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: Centre

    private var centre: some View {
        let model = actions.model
        return HStack(spacing: BarLayout.gap) {
            HStack(spacing: BarLayout.gap) {
                ForEach(layout.tools, id: \.self) { @Sendable kind in ToolButton(model: model, kind: kind) }
            }
            .background(alignment: .leading) {
                SelectionTile(slot: model.tools.isReadOnly ? nil : layout.tools.firstIndex(of: model.tools.kind),
                              gap: BarLayout.gap, color: .white)
            }
            Menu {
                if !layout.overflow.isEmpty {
                    Section("Tools") {
                        ForEach(layout.overflow, id: \.self) { @Sendable kind in ToolMenuRow(model: model, kind: kind) }
                    }
                }
                AccessoryItems(model: model) { actions.showSheet(.customise) }
            } label: {
                BarIcon(icon: layout.overflow.isEmpty ? .accessories : .overflow)
            }
            .accessibilityLabel(layout.overflow.isEmpty ? "Accessories" : "More tools and accessories")
        }
    }

    // MARK: Right

    private var trailing: some View {
        HStack(spacing: BarLayout.gap) {
            Button { isAddingPage = true } label: { BarIcon(icon: .addPage) }
                .hoverEffect(.highlight)
                .disabled(model.tools.isReadOnly)
                .accessibilityLabel("Add page")
                .popover(isPresented: $isAddingPage) {
                    AddPagePopover(model: model) { actions.showNextSheet(.newPage(at: $0)) }
                        .onDisappear { actions.openNextSheet() }
                }
            if layout.showsShare {
                Button { actions.share() } label: { BarIcon(icon: .share) }
                    .hoverEffect(.highlight)
                    .accessibilityLabel("Share")
            }
            Menu { moreItems } label: { BarIcon(icon: .more) }
                .accessibilityLabel("More")
        }
    }

    @ViewBuilder
    private var moreItems: some View {
        Section {
            Button { actions.share() } label: { Label("Share", chrome: .share) }
            // It lost its place in the row.
            if !layout.showsReadOnly {
                Button { model.send(.setReadOnly(!model.tools.isReadOnly)) } label: {
                    Label(model.tools.isReadOnly ? "Stop reading" : "Read only",
                          chrome: model.tools.isReadOnly ? .checkmark : .readOnly)
                }
            }
        }
        PageItems(model: model) {
            actions.showSheet(.changeTemplate)
        } goToPage: {
            actions.goToPage()
        } clear: {
            actions.clear()
        } delete: {
            actions.delete()
        }
        ViewItems(model: model, version: actions.version)
    }
}

private struct ToolButton: View {
    let model: EditorModel
    let kind: ToolKind

    nonisolated init(model: EditorModel, kind: ToolKind) {
        self.model = model
        self.kind = kind
    }

    var body: some View {
        let isOn = model.tools.kind == kind && !model.tools.isReadOnly
        Button { model.send(.select(kind)) } label: { BarIcon(icon: kind.chromeIcon, isOn: isOn, hasTile: false) }
            .hoverEffect(.highlight)
            .accessibilityLabel(kind.chromeTitle)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct ToolMenuRow: View {
    let model: EditorModel
    let kind: ToolKind

    nonisolated init(model: EditorModel, kind: ToolKind) {
        self.model = model
        self.kind = kind
    }

    var body: some View {
        Button { model.send(.select(kind)) } label: { Label(kind.chromeTitle, chrome: kind.chromeIcon) }
    }
}

/// What can be done with the page on screen. Its own view, because it follows the pages, which change with
/// every stroke.
private struct PageItems: View {
    let model: EditorModel
    let changeTemplate: () -> Void
    let goToPage: () -> Void
    let clear: () -> Void
    let delete: () -> Void

    var body: some View {
        Section("Page \(model.document.currentIndex + 1) of \(model.document.pages.count)") {
            Button { model.document.toggleBookmark(model.page.id) } label: {
                let isMarked = model.document.bookmarks.contains(model.page.id)
                Label(isMarked ? "Remove bookmark" : "Bookmark", chrome: isMarked ? .bookmarked : .bookmark)
            }
            Button { model.pasteNewest() } label: { Label("Paste", chrome: .paste) }
                .disabled(model.tools.isReadOnly)
            Button { model.duplicatePage(model.page.id) } label: { Label("Duplicate page", chrome: .duplicate) }
                .disabled(model.tools.isReadOnly)
            Button(action: changeTemplate) { Label("Change template", chrome: .template) }
                .disabled(model.tools.isReadOnly)
            Button(action: goToPage) { Label("Go to page", chrome: .goToPage) }
            Button(role: .destructive, action: clear) { Label("Clear page", chrome: .eraser) }
                .disabled(model.tools.isReadOnly)
            Button(role: .destructive, action: delete) { Label("Delete page", chrome: .trash) }
                .disabled(model.document.pages.count < 2 || model.tools.isReadOnly)
        }
    }
}

private struct AccessoryItems: View {
    @Bindable var model: EditorModel
    let customise: () -> Void

    init(model: EditorModel, customise: @escaping () -> Void) {
        self.model = model
        self.customise = customise
    }

    var body: some View {
        Section("Accessories") {
            Toggle(isOn: $model.showsZoomWindow) { Label("Zoom window", chrome: .zoomWindow) }
            Toggle(isOn: $model.showsRuler) { Label("Ruler", chrome: .ruler) }
            Toggle(isOn: $model.showsTimer) { Label("Timer", chrome: .timer) }
            Button(action: customise) { Label("Customise toolbar", chrome: .customise) }
        }
    }
}

private struct ViewItems: View {
    @Bindable var model: EditorModel
    @Bindable private var settings = ChromeSettings.shared
    let version: String

    init(model: EditorModel, version: String) {
        self.model = model
        self.version = version
    }

    var body: some View {
        Section {
            Picker(selection: $settings.turnsVertically) {
                Text("Horizontal").tag(false)
                Text("Vertical").tag(true)
            } label: { Label("Page turning", chrome: .turnDirection) }
                .pickerStyle(.menu)
            Toggle(isOn: $model.drawsWithFinger) { Label("Draw with finger", chrome: .finger) }
            Toggle(isOn: undoOnRight) { Label("Undo buttons on the right", chrome: .undo) }
            if settings.pillPlace != nil {
                Button { Motion.perform(Motion.panel) { settings.pillPlace = nil } } label: {
                    Label("Put tool options back", chrome: .centre)
                }
            }
        }
        Section("Inkwell \(version)") {
            Toggle(isOn: $model.showsPerformance) { Label("Performance display", chrome: .performance) }
        }
    }

    private var undoOnRight: Binding<Bool> {
        Binding(get: { ChromeSettings.shared.undoOnRight },
                set: { isRight in Motion.perform(Motion.panel) { ChromeSettings.shared.undoOnRight = isRight } })
    }
}

/// Hides and reorders the tools of the toolbar.
struct ToolbarCustomiser: View {
    private let settings = ChromeSettings.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(settings.toolbar.order, id: \.self) { @Sendable kind in ArrangedTool(kind: kind) }
                        .onMove { settings.toolbar.move(from: $0, to: $1) }
                } footer: {
                    Text("Drag to reorder. Hidden tools leave the toolbar and the squeeze palette.")
                }
                Section { Button("Reset toolbar") { settings.toolbar = ToolbarArrangement() } }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Customise toolbar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

}

private struct ArrangedTool: View {
    let kind: ToolKind

    nonisolated init(kind: ToolKind) { self.kind = kind }

    var body: some View {
        let settings = ChromeSettings.shared
        let isHidden = settings.toolbar.hidden.contains(kind)
        HStack {
            Label(kind.chromeTitle, chrome: kind.chromeIcon).foregroundStyle(isHidden ? ChromeColor.quiet : ChromeColor.ink)
            Spacer()
            Button(isHidden ? "Show" : "Hide") { settings.toolbar.setHidden(!isHidden, kind) }
                .buttonStyle(.borderless)
                .frame(minWidth: 44, minHeight: 44)
                .disabled(settings.toolbar.visible == [kind])
                .accessibilityLabel("\(isHidden ? "Show" : "Hide") \(kind.chromeTitle)")
        }
    }
}
