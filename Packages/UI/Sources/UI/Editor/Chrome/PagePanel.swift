import CoreContracts
import SwiftUI

/// Pages and outline of the open notebook, at the left edge.
struct PagePanel: View {
    private enum Tab: String, CaseIterable, Identifiable {
        case pages = "Pages", outline = "Outline"
        var id: String { rawValue }
    }

    let model: EditorModel
    let isDocked: Bool
    @State private var tab = Tab.pages
    @State private var onlyBookmarks = false
    @State private var showsOverview = false
    @State private var showsDeleted = false
    @State private var manager = PageManager()

    init(model: EditorModel, isDocked: Bool) {
        self.model = model
        self.isDocked = isDocked
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Panel", selection: $tab) {
                ForEach(Tab.allCases) { @Sendable tab in Text(tab.rawValue).tag(tab) }
            }
            .pickerStyle(.segmented)
            .padding([.horizontal, .top], 12)
            switch tab {
            case .pages: pages
            case .outline: OutlineList(model: model, didGo: didGo)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        // The shadow belongs to the background alone, so scrolling the pages does not redraw it.
        .background {
            Rectangle().fill(.regularMaterial).shadow(color: .black.opacity(0.18), radius: 7)
        }
        .contentShape(.rect)
        // Keeps the pencil from writing on the page behind the panel.
        .onTapGesture {}
        .fullScreenCover(isPresented: $showsOverview) { PageOverview(model: model, manager: manager) }
        .sheet(isPresented: $showsDeleted) { DeletedPagesSheet(model: model) }
    }

    @ViewBuilder
    private var pages: some View {
        let deleted = model.document.deleted.count
        HStack(spacing: 0) {
            Button { onlyBookmarks.toggle() } label: {
                PillIcon(icon: onlyBookmarks ? .bookmarked : .bookmark, isOn: onlyBookmarks)
            }
            .accessibilityLabel("Only bookmarked pages")
            .accessibilityAddTraits(onlyBookmarks ? .isSelected : [])
            if deleted > 0 {
                Button { showsDeleted = true } label: {
                    PillIcon(icon: .trash).overlay(alignment: .topTrailing) { DeletedCount(count: deleted) }
                }
                .accessibilityLabel("Deleted pages, \(deleted)")
            }
            Spacer()
            Button {
                manager.stopSelecting()
                showsOverview = true
            } label: { PillIcon(icon: .overview) }
                .accessibilityLabel("Page overview")
        }
        .buttonStyle(ChromeButtonStyle())
        .padding(.horizontal, 8)
        PageGrid(model: model, manager: manager, columns: 2, onlyBookmarks: onlyBookmarks, selects: false,
                 startSelecting: { id in
                     manager.startSelecting(with: id)
                     showsOverview = true
                 }, didGo: didGo)
    }

    /// In a narrow window the panel covers the page, so it makes way.
    private func didGo() { if !isDocked { model.showsPagePanel = false } }
}

private struct DeletedCount: View {
    let count: Int

    var body: some View {
        Text("\(count)")
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .frame(minWidth: 16, minHeight: 16)
            .background(Color(red: 0.122, green: 0.471, blue: 0.784), in: .capsule)
            .padding(3)
    }
}

/// All pages at once on the full screen. Several can be selected here.
struct PageOverview: View {
    let model: EditorModel
    @State private var manager: PageManager
    @State private var onlyBookmarks = false
    @State private var transfer: PageTransfer?
    @State private var showsDeleted = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var widthClass

    init(model: EditorModel, manager: PageManager = PageManager()) {
        self.model = model
        _manager = State(initialValue: manager)
    }

    var body: some View {
        let setup = OverviewSetup(model: model, manager: manager, onlyBookmarks: onlyBookmarks,
                                  send: { transfer = $0 }, close: { dismiss() })
        NavigationStack {
            GeometryReader { @Sendable geometry in OverviewPages(setup: setup, width: geometry.size.width) }
                .navigationTitle(manager.ticks?.title ?? model.document.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(ChromeColor.bar, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .toolbar { bar }
        }
        // The buttons lie on the blue bar.
        .tint(.white)
        .sheet(item: $transfer) { PagePlacePicker(model: model, manager: manager, transfer: $0) }
        .sheet(isPresented: $showsDeleted) { DeletedPagesSheet(model: model) }
    }

    @ToolbarContentBuilder
    private var bar: some ToolbarContent {
        if let ticks = manager.ticks {
            let shown = model.document.shownPages(onlyBookmarks: onlyBookmarks).map(\.id)
            ToolbarItem(placement: .topBarLeading) {
                Button(ticks.hasAll(of: shown) ? "Select none" : "Select all") { manager.toggleAll(of: shown) }
                    .disabled(shown.isEmpty)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { manager.stopSelecting() }.fontWeight(.semibold)
            }
        } else {
            ToolbarItem(placement: .topBarLeading) {
                Toggle(isOn: $onlyBookmarks) { Label("Only bookmarked pages", chrome: .bookmark) }
            }
            if !model.document.deleted.isEmpty {
                ToolbarItem(placement: .topBarLeading) { deletedPages }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(widthClass == .compact ? "Select" : "Select pages") { manager.startSelecting() }
                    .accessibilityLabel("Select pages")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { dismiss() }.fontWeight(.semibold)
            }
        }
    }

    private var deletedPages: some View {
        let count = model.document.deleted.count
        return Button { showsDeleted = true } label: {
            if widthClass == .compact {
                HStack(spacing: 3) {
                    ChromeIcon.trash.image
                    Text("\(count)")
                }
            } else {
                Text("Deleted pages (\(count))")
            }
        }
        .accessibilityLabel("Deleted pages, \(count)")
    }
}

private struct OverviewSetup: Sendable {
    let model: EditorModel
    let manager: PageManager
    let onlyBookmarks: Bool
    let send: @MainActor (PageTransfer) -> Void
    let close: @MainActor () -> Void
}

private struct OverviewPages: View {
    let setup: OverviewSetup
    let width: CGFloat

    /// SwiftUI may make these views off the main thread. So may it with all others here that have such an `init`.
    nonisolated init(setup: OverviewSetup, width: CGFloat) {
        self.setup = setup
        self.width = width
    }

    var body: some View {
        PageGrid(model: setup.model, manager: setup.manager, columns: PageGridLayout.columns(for: width),
                 onlyBookmarks: setup.onlyBookmarks, selects: true,
                 startSelecting: { setup.manager.startSelecting(with: $0) }, didGo: setup.close)
            .tint(ChromeColor.accent)
            .safeAreaInset(edge: .bottom, spacing: 0) { actions }
    }

    private var actions: some View {
        let manager = setup.manager
        return ZStack {
            if let ids = manager.ticks?.ids {
                PageActionBar(model: setup.model, manager: manager, ids: ids) { isMove in
                    setup.send(PageTransfer(pages: ids, isMove: isMove))
                }
                .slides(from: .bottom)
            }
        }
        .frame(maxWidth: .infinity)
        .allowsHitTesting(manager.ticks != nil)
        .motion(Motion.panel, value: manager.ticks != nil)
    }
}

/// Thumbnails to go to, select, reorder and manage pages.
struct PageGrid: View {
    let model: EditorModel
    let manager: PageManager
    let columns: Int
    let onlyBookmarks: Bool
    /// Whether pages can be ticked here.
    let selects: Bool
    let startSelecting: @MainActor (PageID) -> Void
    let didGo: @MainActor () -> Void
    @State private var sheet: ChromeSheet?
    @State private var transfer: PageTransfer?
    @State private var chosen: PageID?
    @State private var isNaming = false
    @State private var title = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let setup = PageGridSetup(model: model, manager: manager, columns: columns, onlyBookmarks: onlyBookmarks,
                                  selects: selects, startSelecting: startSelecting, didGo: didGo,
                                  show: { sheet = $0 }, send: { transfer = $0 }, name: { name($0) })
        let current = model.document.currentPageID
        let scrolling = reduceMotion ? Motion.reduced : Motion.standard
        ScrollViewReader { @Sendable scroll in
            ScrollView { PageCells(setup: setup) }
                // Keeps up with page turns, scrolling no further than needed.
                .onChange(of: current) { _, id in
                    if let id { withAnimation(scrolling) { scroll.scrollTo(id) } }
                }
                .onAppear { if let current { scroll.scrollTo(current, anchor: .center) } }
        }
        .overlay(alignment: .bottom) { PageNoticeBar(model: model, manager: manager) }
        .sheet(item: $sheet) { ChromeSheetView(model: model, sheet: $0) }
        .sheet(item: $transfer) { PagePlacePicker(model: model, manager: manager, transfer: $0) }
        .alert("Outline title", isPresented: $isNaming, presenting: chosen) { id in
            TextField("Title", text: $title)
            Button("Cancel", role: .cancel) {}
            Button("Save") { model.document.setOutline(title, for: id) }
        }
    }

    private func name(_ id: PageID) {
        chosen = id
        title = model.document.outline[id] ?? ""
        isNaming = true
    }
}

/// What the cells of a `PageGrid` need from it.
private struct PageGridSetup: Sendable {
    let model: EditorModel
    let manager: PageManager
    let columns: Int
    let onlyBookmarks: Bool
    let selects: Bool
    let startSelecting: @MainActor (PageID) -> Void
    let didGo: @MainActor () -> Void
    let show: @MainActor (ChromeSheet) -> Void
    let send: @MainActor (PageTransfer) -> Void
    let name: @MainActor (PageID) -> Void
}

private struct PageCells: View {
    let setup: PageGridSetup

    nonisolated init(setup: PageGridSetup) { self.setup = setup }

    var body: some View {
        let pages = setup.model.document.shownPages(onlyBookmarks: setup.onlyBookmarks)
        let ratio = PageGridLayout.slotRatio(for: pages)
        let shared = setup
        VStack(spacing: 0) {
            if pages.isEmpty {
                Text("No bookmarked pages").foregroundStyle(ChromeColor.quiet).padding(.top, 40)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PageGridLayout.spacing,
                                                         alignment: .top), count: setup.columns),
                      spacing: PageGridLayout.spacing) {
                ForEach(pages) { @Sendable page in PageCell(setup: shared, page: page, slotRatio: ratio) }
            }
            .padding(PageGridLayout.padding)
            .motion(Motion.standard, value: pages.map(\.id))
            .motion(Motion.standard, value: ratio)
        }
        .onChange(of: pages.map(\.id)) { _, shown in if shared.selects { shared.manager.keepTicks(shown) } }
    }
}

private struct PageCell: View {
    let setup: PageGridSetup
    let page: PageInfo
    let slotRatio: CGFloat

    nonisolated init(setup: PageGridSetup, page: PageInfo, slotRatio: CGFloat) {
        self.setup = setup
        self.page = page
        self.slotRatio = slotRatio
    }

    private var model: EditorModel { setup.model }
    private var manager: PageManager { setup.manager }
    private var ticks: PageTicks? { setup.selects ? manager.ticks : nil }

    var body: some View {
        let number = (model.document.index(of: page.id) ?? 0) + 1
        let isCurrent = page.id == model.document.currentPageID
        let isMarked = model.document.bookmarks.contains(page.id)
        let isTicked = ticks?.ids.contains(page.id)
        let dragText = PageDrag.text(for: dragged)
        VStack(spacing: 5) {
            PageTile(model: model, page: page, slotRatio: slotRatio, turns: manager.turns[page.id] ?? 0,
                     isCurrent: isCurrent, isMarked: isMarked, isTicked: isTicked)
            Text("\(number)").font(.footnote).foregroundStyle(isCurrent ? ChromeColor.accent : ChromeColor.quiet)
        }
        .contentShape(.rect)
        .onTapGesture { tap() }
        .contextMenu { menu(number: number, isMarked: isMarked) }
        .draggable(dragText)
        .dropDestination(for: String.self) { texts, _ in drop(texts.first) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(number)\(isMarked ? ", bookmarked" : "")")
        .accessibilityAddTraits(isTicked ?? isCurrent ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { tap() }
    }

    @ViewBuilder
    private func menu(number: Int, isMarked: Bool) -> some View {
        let isOnlyPage = model.document.pages.count < 2
        let title = model.document.outline[page.id]
        Button { setup.show(.newPage(at: number - 1)) } label: { Label("Add page before", chrome: .addPage) }
        Button { setup.show(.newPage(at: number)) } label: { Label("Add page after", chrome: .addPage) }
        Divider()
        Button { manager.turn([page.id], in: model) } label: { Label("Turn right", page: .turn) }
        Button { model.duplicatePage(page.id) } label: { Label("Duplicate", chrome: .duplicate) }
        Button { setup.send(PageTransfer(pages: [page.id], isMove: false)) } label: { Label("Copy to", page: .copy) }
        Button { setup.send(PageTransfer(pages: [page.id], isMove: true)) } label: { Label("Move to", page: .move) }
            .disabled(isOnlyPage)
        if ticks == nil {
            Button { setup.startSelecting(page.id) } label: { Label("Select pages", page: .select) }
        }
        Divider()
        Button { model.document.toggleBookmark(page.id) } label: {
            Label(isMarked ? "Remove bookmark" : "Bookmark", chrome: isMarked ? .bookmarked : .bookmark)
        }
        Button { setup.name(page.id) } label: {
            Label(title == nil ? "Add to outline" : "Rename in outline", chrome: .outline)
        }
        Divider()
        // Asks nothing, because a message offers to undo it and the page can be recovered later.
        Button(role: .destructive) { manager.delete([page.id], in: model) } label: { Label("Delete", chrome: .trash) }
            .disabled(isOnlyPage)
    }

    private func tap() {
        if ticks != nil {
            manager.toggle(page.id)
            return
        }
        guard !manager.justStopped else { return }
        if let index = model.document.index(of: page.id) { model.goToPage(index) }
        setup.didGo()
    }

    /// All ticked pages go along with one of them.
    private var dragged: [PageID] {
        guard let ids = ticks?.ids, ids.contains(page.id) else { return [page.id] }
        return model.document.inOrder(ids)
    }

    /// The dragged pages take the place of this one.
    private func drop(_ text: String?) -> Bool {
        guard let text else { return false }
        return model.movePages(Set(PageDrag.pages(in: text)), onto: page.id)
    }
}

/// Dragged pages as text. The canvas knows the start of it and refuses them.
@MainActor
enum PageDrag {
    static func text(for pages: [PageID]) -> String {
        MediaTransfer.pagePrefix + pages.map(\.rawValue.uuidString).joined(separator: ",")
    }

    /// Empty for any other text.
    static func pages(in text: String) -> [PageID] {
        guard text.hasPrefix(MediaTransfer.pagePrefix) else { return [] }
        return text.dropFirst(MediaTransfer.pagePrefix.count).split(separator: ",")
            .compactMap { UUID(uuidString: String($0)).map { PageID($0) } }
    }
}

private struct OutlineList: View {
    let model: EditorModel
    let didGo: @MainActor () -> Void
    @State private var chosen: PageID?
    @State private var isNaming = false
    @State private var title = ""

    private var entries: [OutlineEntry] {
        model.document.pages.enumerated().compactMap { index, page in
            model.document.outline[page.id].map { OutlineEntry(id: page.id, index: index, title: $0) }
        }
    }

    var body: some View {
        let current = model.document.currentPageID
        let owner = model
        let open: @MainActor (OutlineEntry) -> Void = {
            model.goToPage($0.index)
            didGo()
        }
        let rename: @MainActor (PageID) -> Void = { name($0) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(entries) { @Sendable entry in
                    OutlineRow(model: owner, entry: entry, open: open, rename: rename)
                }
                if entries.isEmpty {
                    Text("Give pages a title to find them here.")
                        .font(.subheadline)
                        .foregroundStyle(ChromeColor.quiet)
                        .padding(.vertical, 16)
                }
                Button { if let current { name(current) } } label: {
                    Label(current.flatMap { model.document.outline[$0] } == nil ? "Add this page" : "Rename this page",
                          chrome: .plus)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                }
                .foregroundStyle(ChromeColor.accent)
            }
            .buttonStyle(ChromeButtonStyle())
            .padding(12)
        }
        .alert("Outline title", isPresented: $isNaming, presenting: chosen) { id in
            TextField("Title", text: $title)
            Button("Cancel", role: .cancel) {}
            Button("Save") { model.document.setOutline(title, for: id) }
        }
    }

    private func name(_ id: PageID) {
        chosen = id
        title = model.document.outline[id] ?? ""
        isNaming = true
    }
}

private struct OutlineEntry: Identifiable, Sendable {
    let id: PageID
    let index: Int
    let title: String
}

private struct OutlineRow: View {
    let model: EditorModel
    let entry: OutlineEntry
    let open: @MainActor (OutlineEntry) -> Void
    let rename: @MainActor (PageID) -> Void

    nonisolated init(model: EditorModel, entry: OutlineEntry, open: @escaping @MainActor (OutlineEntry) -> Void,
                     rename: @escaping @MainActor (PageID) -> Void) {
        self.model = model
        self.entry = entry
        self.open = open
        self.rename = rename
    }

    var body: some View {
        Button { open(entry) } label: {
            HStack {
                Text(entry.title).lineLimit(2).multilineTextAlignment(.leading)
                Spacer()
                Text("\(entry.index + 1)").foregroundStyle(ChromeColor.quiet)
            }
            .fontWeight(entry.id == model.document.currentPageID ? .semibold : .regular)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .contextMenu {
            Button { rename(entry.id) } label: { Label("Rename", chrome: .rename) }
            Button(role: .destructive) { model.document.setOutline(nil, for: entry.id) } label: {
                Label("Remove from outline", chrome: .trash)
            }
        }
    }
}
