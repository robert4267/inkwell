import SwiftUI

enum ChromeSheet: Identifiable {
    case newPage(at: Int)
    case changeTemplate
    case customise

    var id: String {
        switch self {
        case .newPage(let index): "new\(index)"
        case .changeTemplate: "change"
        case .customise: "customise"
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
        }
    }
}

/// Blue row with the tools. Narrow windows move what does not fit into menus.
struct ToolRow: View {
    let model: EditorModel
    let version: String
    private let settings = ChromeSettings.shared
    @State private var sheet: ChromeSheet?
    /// Opened once the add-page popover is gone, because two presentations cannot overlap.
    @State private var nextSheet: ChromeSheet?
    @State private var isAddingPage = false
    @State private var isGoingToPage = false
    @State private var isClearing = false
    @State private var isDeleting = false
    @State private var pageNumber = ""
    /// Taken when the question opens. Reading the pages here would redo the whole row after every stroke.
    @State private var pageCount = 1

    var body: some View {
        GeometryReader { geometry in
            row(BarLayout(width: geometry.size.width, arrangement: settings.toolbar, active: model.tools.kind))
        }
        .frame(height: 54)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .background(ChromeColor.bar, ignoresSafeAreaEdges: .horizontal)
        .sheet(item: $sheet) { ChromeSheetView(model: model, sheet: $0) }
        .alert("Go to page", isPresented: $isGoingToPage) {
            TextField("1 to \(pageCount)", text: $pageNumber).keyboardType(.numberPad)
            Button("Cancel", role: .cancel) {}
            // A number beyond the last page goes to the nearest one.
            Button("Go") { if let number = Int(pageNumber) { model.goToPage(min(max(number, 1), pageCount) - 1) } }
        }
        .alert("Clear this page?", isPresented: $isClearing) {
            Button("Cancel", role: .cancel) {}
            Button("Clear page", role: .destructive) { model.clearPage() }
        } message: {
            Text("Removes all ink and everything placed on the page. Undo brings it back.")
        }
        .alert("Delete this page?", isPresented: $isDeleting) {
            Button("Cancel", role: .cancel) {}
            Button("Delete page", role: .destructive) { model.deletePage(model.page.id) }
        } message: {
            Text("You can get it back from the deleted pages.")
        }
    }

    private func row(_ layout: BarLayout) -> some View {
        HStack(spacing: BarLayout.groupGap) {
            leading(layout)
            Spacer(minLength: 0)
            centre(layout)
            Spacer(minLength: 0)
            trailing(layout)
        }
        .padding(.horizontal, BarLayout.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .menuStyle(.button)
        .buttonStyle(ChromeButtonStyle())
        .menuOrder(.fixed)
    }

    // MARK: Left

    private func leading(_ layout: BarLayout) -> some View {
        HStack(spacing: BarLayout.gap) {
            toggle(.panel, "Page panel", isOn: model.showsPagePanel) { model.showsPagePanel.toggle() }
            if layout.showsMinorButtons {
                Button {} label: { BarIcon(icon: .search) }
                    .disabled(true)
                    .accessibilityLabel("Search")
                    .accessibilityHint(Later.search)
            }
            if layout.showsReadOnly {
                toggle(.readOnly, "Read only", isOn: model.tools.isReadOnly) {
                    model.send(.setReadOnly(!model.tools.isReadOnly))
                }
            }
        }
    }

    private func toggle(_ icon: ChromeIcon, _ title: String, isOn: Bool, hasTile: Bool = true,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) { BarIcon(icon: icon, isOn: isOn, hasTile: hasTile) }
            .hoverEffect(.highlight)
            .accessibilityLabel(title)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: Centre

    private func centre(_ layout: BarLayout) -> some View {
        HStack(spacing: BarLayout.gap) {
            HStack(spacing: BarLayout.gap) {
                ForEach(layout.tools, id: \.self) { kind in
                    toggle(kind.chromeIcon, kind.chromeTitle,
                           isOn: model.tools.kind == kind && !model.tools.isReadOnly, hasTile: false) {
                        model.send(.select(kind))
                    }
                }
            }
            .background(alignment: .leading) {
                SelectionTile(slot: model.tools.isReadOnly ? nil : layout.tools.firstIndex(of: model.tools.kind),
                              gap: BarLayout.gap, color: .white)
            }
            Menu {
                if !layout.overflow.isEmpty {
                    Section("Tools") {
                        ForEach(layout.overflow, id: \.self) { kind in
                            Button { model.send(.select(kind)) } label: {
                                Label(kind.chromeTitle, chrome: kind.chromeIcon)
                            }
                        }
                    }
                }
                AccessoryItems(model: model) { sheet = .customise }
            } label: {
                BarIcon(icon: layout.overflow.isEmpty ? .accessories : .overflow)
            }
            .accessibilityLabel(layout.overflow.isEmpty ? "Accessories" : "More tools and accessories")
        }
    }

    // MARK: Right

    private func trailing(_ layout: BarLayout) -> some View {
        HStack(spacing: BarLayout.gap) {
            Button { isAddingPage = true } label: { BarIcon(icon: .addPage) }
                .hoverEffect(.highlight)
                .accessibilityLabel("Add page")
                .popover(isPresented: $isAddingPage) {
                    AddPagePopover(model: model) { nextSheet = .newPage(at: $0) }
                        .onDisappear(perform: openNextSheet)
                }
            if layout.showsMinorButtons {
                Button {} label: { BarIcon(icon: .share) }
                    .disabled(true)
                    .accessibilityLabel("Share")
                    .accessibilityHint(Later.share)
            }
            Menu { moreItems(layout) } label: { BarIcon(icon: .more) }
                .accessibilityLabel("More")
        }
    }

    private func openNextSheet() {
        guard let next = nextSheet else { return }
        nextSheet = nil
        sheet = next
    }

    @ViewBuilder
    private func moreItems(_ layout: BarLayout) -> some View {
        if !layout.showsMinorButtons || !layout.showsReadOnly {
            CollapsedItems(model: model, layout: layout)
        }
        PageItems(model: model) {
            sheet = .changeTemplate
        } goToPage: {
            pageNumber = ""
            pageCount = model.document.pages.count
            isGoingToPage = true
        } clear: {
            isClearing = true
        } delete: {
            isDeleting = true
        }
        ViewItems(model: model, version: version)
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

/// Why some buttons are disabled for now.
private enum Later {
    static let search = "Arrives together with handwriting search"
    static let share = "Arrives together with PDF export"
}

/// Buttons that lost their place in the row.
private struct CollapsedItems: View {
    let model: EditorModel
    let layout: BarLayout

    var body: some View {
        Section {
            if !layout.showsReadOnly {
                Button { model.send(.setReadOnly(!model.tools.isReadOnly)) } label: {
                    Label(model.tools.isReadOnly ? "Stop reading" : "Read only",
                          chrome: model.tools.isReadOnly ? .checkmark : .readOnly)
                }
            }
            if !layout.showsMinorButtons {
                Button {} label: { Label("Search", chrome: .search) }
                    .disabled(true)
                    .accessibilityHint(Later.search)
                Button {} label: { Label("Share", chrome: .share) }
                    .disabled(true)
                    .accessibilityHint(Later.share)
            }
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
                    ForEach(settings.toolbar.order, id: \.self) { kind in row(kind) }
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

    private func row(_ kind: ToolKind) -> some View {
        let isHidden = settings.toolbar.hidden.contains(kind)
        return HStack {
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
