import CoreContracts
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// SF Symbols of the library in one place, so a test can check that every name exists.
enum LibraryIcon: String, CaseIterable {
    case documents = "folder"
    case search = "magnifyingglass"
    case favorite = "star"
    case favorites = "star.fill"
    case notFavorite = "star.slash"
    case trash
    case settings = "gearshape"
    case sidebar = "sidebar.left"
    case back = "chevron.left"
    case next = "chevron.right"
    case chevron = "chevron.down"
    case sort = "arrow.up.arrow.down"
    case grid = "square.grid.2x2"
    case list = "list.bullet"
    case plus
    case notebook = "book.closed"
    case quickNote = "bolt"
    case newFolder = "folder.badge.plus"
    case importFile = "square.and.arrow.down"
    case picture = "photo"
    case camera
    case share = "square.and.arrow.up"
    case newWindow = "macwindow.badge.plus"
    case rename = "pencil"
    case duplicate = "doc.on.doc"
    case lock = "lock.fill"
    case unlock = "lock.open"
    case move = "arrowshape.turn.up.right"
    case look = "paintpalette"
    case ticked = "checkmark.circle.fill"
    case unticked = "circle"
    case checkmark
    case clear = "xmark.circle.fill"

    var image: Image { Image(systemName: rawValue) }
}

extension Label where Title == Text, Icon == Image {
    init(_ title: String, library icon: LibraryIcon) { self.init(title, systemImage: icon.rawValue) }
}

extension LibraryState.Tab {
    var icon: LibraryIcon {
        switch self {
        case .documents: .documents
        case .search: .search
        case .favorites: .favorite
        case .trash: .trash
        case .settings: .settings
        }
    }
}

enum LibraryLayout {
    static let sidebar: CGFloat = 232
    /// Below this the sidebar lies over the content.
    static let wide: CGFloat = 700

    static func margin(_ width: CGFloat) -> CGFloat { width < 500 ? 16 : 24 }
}

/// Everything outside of a notebook: folders, search, trash and settings.
struct LibraryScreen: View {
    private let window: AppWindow
    private let version: String
    @State private var state: LibraryState

    init(window: AppWindow, version: String) {
        self.window = window
        self.version = version
        _state = State(initialValue: LibraryState.of(window))
    }

    var body: some View {
        let window = window, state = state, version = version
        GeometryReader { @Sendable geometry in
            LibraryBody(window: window, state: state, version: version, width: geometry.size.width)
        }
        // The status bar text is always light, so what lies behind it stays dark.
        .background(ChromeColor.tabs, ignoresSafeAreaEdges: .all)
        .tint(ChromeColor.accent)
        .modifier(LibrarySheets(state: state))
        .modifier(LibraryQuestions(state: state))
        .modifier(LibraryPickers(state: state))
        // Here, because the user may leave the settings while the backup is made.
        .modifier(BackupSaver(state: state))
        .onDisappear { state.toast = nil }
    }
}

/// The sidebar beside the content, or over it in a narrow window.
private struct LibraryBody: View {
    let window: AppWindow
    let state: LibraryState
    let version: String
    let width: CGFloat

    nonisolated init(window: AppWindow, state: LibraryState, version: String, width: CGFloat) {
        self.window = window
        self.state = state
        self.version = version
        self.width = width
    }

    var body: some View {
        let isWide = width >= LibraryLayout.wide
        let showsSidebar = isWide && !state.hidesSidebar
        HStack(spacing: 0) {
            if showsSidebar { LibrarySidebar(state: state).slides(from: .leading) }
            LibraryContent(window: window, state: state, version: version, isWide: isWide,
                           width: width - (showsSidebar ? LibraryLayout.sidebar : 0))
        }
        .motion(Motion.panel, value: showsSidebar)
        .onChange(of: isWide) { state.isSidebarOpen = false }
        .overlay { LibrarySidebarOverlay(state: state, isShown: !isWide && state.isSidebarOpen) }
    }
}

// MARK: - Sidebar

struct LibrarySidebar: View {
    let state: LibraryState

    var body: some View {
        let state = state
        ScrollView {
            VStack(spacing: 2) {
                ForEach(LibraryState.Tab.allCases) { @Sendable tab in SidebarRow(state: state, tab: tab) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 14)
        }
        .scrollBounceBehavior(.basedOnSize)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .frame(width: LibraryLayout.sidebar)
        .background(ChromeColor.tabs, ignoresSafeAreaEdges: [.leading, .vertical])
    }
}

private struct SidebarRow: View {
    let state: LibraryState
    let tab: LibraryState.Tab

    nonisolated init(state: LibraryState, tab: LibraryState.Tab) {
        self.state = state
        self.tab = tab
    }

    var body: some View {
        let isOn = state.tab == tab
        Button { Motion.perform(Motion.quick) { state.show(tab) } } label: {
            HStack(spacing: 12) {
                tab.icon.image.frame(width: 26)
                Text(tab.rawValue).fontWeight(isOn ? .semibold : .regular)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .frame(minHeight: 46)
            .background(ChromeColor.bar.opacity(isOn ? 1 : 0), in: .rect(cornerRadius: 10))
            .contentShape(.rect)
        }
        .buttonStyle(ChromeButtonStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .modifier(DropTarget(state: state, isOn: tab == .documents, target: nil))
    }
}

/// Stays in place while the sidebar comes and goes, so that what is on its way out takes no more touches.
private struct LibrarySidebarOverlay: View {
    let state: LibraryState
    let isShown: Bool

    var body: some View {
        ZStack(alignment: .leading) {
            if isShown {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture { state.isSidebarOpen = false }
                    .accessibilityLabel("Close the sidebar")
                    .accessibilityAddTraits(.isButton)
                    .transition(.opacity)
                LibrarySidebar(state: state).slides(from: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .allowsHitTesting(isShown)
        .motion(Motion.panel, value: isShown)
    }
}

// MARK: - Content

private struct LibraryContent: View {
    let window: AppWindow
    let state: LibraryState
    let version: String
    let isWide: Bool
    let width: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            if let editor = window.editor { ContinueBar(title: editor.document.title) { window.returnToEditor() } }
            LibraryHeader(state: state, isWide: isWide, width: width)
            ZStack {
                page
                    .id(key)
                    .transition(.crossfade)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            // Files and pictures from other apps. Notebooks and folders that are dragged have their own places.
            .onDrop(of: state.takesFiles ? DroppedFiles.types : [], isTargeted: nil) { state.drop($0) }
        }
        .background(Color(uiColor: .systemBackground), ignoresSafeAreaEdges: [.bottom, .trailing])
        .overlay(alignment: .bottom) { LibraryBottom(state: state) }
    }

    private struct PageKey: Hashable {
        let tab: LibraryState.Tab
        let place: FolderID?
    }

    private var key: PageKey { PageKey(tab: state.tab, place: state.place) }

    @ViewBuilder
    private var page: some View {
        switch state.tab {
        case .documents, .favorites: LibraryItems(window: window, state: state, width: width)
        case .search: LibrarySearch(window: window, state: state, width: width)
        case .trash: LibraryTrash(state: state, width: width)
        case .settings: LibrarySettings(state: state, version: version, width: width)
        }
    }
}

/// The way back to the notebook that is open.
struct ContinueBar: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                LibraryIcon.notebook.image
                Text("Continue with \u{201C}\(title)\u{201D}").fontWeight(.semibold).lineLimit(1)
                Spacer(minLength: 0)
                LibraryIcon.next.image.font(.footnote.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(ChromeColor.bar)
            .contentShape(.rect)
        }
        .buttonStyle(ChromeButtonStyle())
        .accessibilityLabel("Continue with \(title)")
    }
}

// MARK: - Bottom

/// Buttons for the selection, and messages.
struct LibraryBottom: View {
    let state: LibraryState

    var body: some View {
        VStack(spacing: 12) {
            if let busy = state.busy ?? state.opening {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(busy).foregroundStyle(ChromeColor.ink)
                }
                .padding(.horizontal, 18)
                .frame(minHeight: 48)
                .modifier(PillBackground())
                .transition(.crossfade)
            } else if let toast = state.toast {
                ToastView(toast: toast, isCovered: state.sheet != nil) { state.toast = nil }
                    .id(toast.id)
                    .transition(.crossfade)
            }
            if let selection = state.selection {
                SelectionBar(state: state, selection: selection).slides(from: .bottom)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 16)
        .motion(Motion.standard, value: state.toast?.id)
        .motion(Motion.standard, value: state.busy ?? state.opening)
        .motion(Motion.standard, value: state.selection == nil)
    }
}

private struct ToastView: View {
    let toast: LibraryToast
    /// Behind a sheet nobody can read it, so its time does not run.
    let isCovered: Bool
    let close: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(toast.text).foregroundStyle(.white).padding(.vertical, 12)
            if let action = toast.action {
                Button {
                    close()
                    action.run()
                } label: {
                    Text(action.title)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color(red: 0.49, green: 0.75, blue: 1))
                        .padding(.horizontal, 10)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(ChromeButtonStyle())
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, toast.action == nil ? 16 : 6)
        .background(ChromeColor.darkIcon, in: .rect(cornerRadius: 12))
        .task(id: isCovered) {
            guard !isCovered else { return }
            // Finding the button takes longer with VoiceOver.
            try? await Task.sleep(for: .seconds(MessageTime.seconds(5)))
            if !Task.isCancelled { close() }
        }
    }
}

struct SelectionBar: View {
    let state: LibraryState
    let selection: LibraryPicks

    private var allAreFavorites: Bool {
        !selection.notebooks.isEmpty
            && selection.notebooks.allSatisfy { state.library.notebook($0)?.isFavorite ?? true }
    }

    var body: some View {
        HStack(spacing: 0) {
            button(allAreFavorites ? "Unfavourite" : "Favourite", .favorite, isOn: !selection.notebooks.isEmpty) {
                state.toggleFavorite(selection.notebooks)
            }
            button("Move", .documents, isOn: !selection.isEmpty) { state.sheet = .move(selection) }
            button("Duplicate", .duplicate, isOn: !selection.notebooks.isEmpty) {
                Task { await state.duplicate(selection.notebooks) }
            }
            button("Trash", .trash, isOn: !selection.isEmpty, color: .red) {
                Task { await state.trash(selection) }
            }
        }
        .padding(4)
        .frame(maxWidth: 460)
        .modifier(PillBackground())
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func button(_ title: String, _ icon: LibraryIcon, isOn: Bool, color: Color = ChromeColor.ink,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                icon.image.font(.system(size: 19, weight: .medium)).frame(height: 24)
                Text(title).font(.caption).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: 54)
            .contentShape(.rect)
        }
        .buttonStyle(ChromeButtonStyle())
        .disabled(!isOn)
    }
}

// MARK: - Dragging

/// Takes dragged notebooks and folders and moves them to `target`.
struct DropTarget: ViewModifier {
    let state: LibraryState
    var isOn = true
    let target: FolderID?
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(ChromeColor.accent, lineWidth: 3)
                    .opacity(isOn && isTargeted ? 1 : 0)
                    .motion(Motion.quick, value: isTargeted)
                    .allowsHitTesting(false)
            }
            .dropDestination(for: LibraryPicks.self) { dropped, _ in
                guard isOn else { return false }
                var all = LibraryPicks()
                for picks in dropped { all.add(picks) }
                return Motion.perform(Motion.standard) { state.move(all, to: target) }
            } isTargeted: { isTargeted = $0 }
    }
}

// MARK: - Questions, sheets and pickers

private struct LibraryQuestions: ViewModifier {
    @Bindable var state: LibraryState
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content
            .alert(title, isPresented: shown($state.question), presenting: state.question) { question in
                buttons(for: question)
            } message: { question in
                Text(message(for: question))
            }
            .alert("Rename", isPresented: shown($state.renamed), presenting: state.renamed) { entry in
                TextField("Name", text: $state.newName)
                Button("Cancel", role: .cancel) {}
                Button("Save") { state.rename(entry) }
            }
            // Typing replaces the old name.
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
                if state.renamed != nil { (note.object as? UITextField)?.selectAll(nil) }
            }
    }

    private func shown<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    private var title: String {
        switch state.question {
        case .lock(let id): "Lock \u{201C}\(state.library.notebook(id)?.title ?? "")\u{201D}?"
        case .noPasscode: "This iPad has no passcode"
        case .delete(_, let name): "Delete \u{201C}\(name)\u{201D} for good?"
        case .emptyTrash: "Delete everything in the trash?"
        case .cameraRefused: "Inkwell may not use the camera"
        case nil: ""
        }
    }

    private func message(for question: LibraryState.Question) -> String {
        switch question {
        case .lock:
            """
            Inkwell will ask for Touch ID, Face ID or the passcode of this iPad before it opens. The lock hides the \
            notebook inside Inkwell only. Backup files are not locked.
            """
        case .noPasscode:
            "Locked notebooks open with the passcode of the iPad. Set one in the Settings app of the iPad first."
        case .delete, .emptyTrash: "This cannot be undone."
        case .cameraRefused: "You can allow it in the Settings app of the iPad."
        }
    }

    @ViewBuilder
    private func buttons(for question: LibraryState.Question) -> some View {
        switch question {
        case .lock(let id):
            Button("Cancel", role: .cancel) {}
            Button("Lock") { state.lock(id) }
        case .noPasscode: Button("OK", role: .cancel) {}
        case .delete(let picks, _):
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { Task { await state.deleteForever(picks) } }
        case .emptyTrash:
            Button("Cancel", role: .cancel) {}
            Button("Empty trash", role: .destructive) { Task { await state.emptyTrash() } }
        case .cameraRefused:
            Button("Not now", role: .cancel) {}
            Button("Open Settings") {
                if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
            }
        }
    }
}

private struct LibrarySheets: ViewModifier {
    @Bindable var state: LibraryState

    func body(content: Content) -> some View {
        content.sheet(item: $state.sheet, onDismiss: { state.sheetHasClosed() }) { sheet in
            switch sheet {
            case .newNotebook: NotebookSheet(state: state)
            case .newFolder: FolderSheet(state: state, folder: nil)
            case .look(let id): FolderSheet(state: state, folder: state.library.folder(id))
            case .cover(let id): CoverSheet(state: state, id: id)
            case .move(let picks): MoveSheet(state: state, picks: picks)
            case .share: if let document = state.shared { ShareSheet(document: document, page: nil) }
            case .notes(let title, let notes): NotesSheet(title: title, notes: notes)
            }
        }
    }
}

private struct LibraryPickers: ViewModifier {
    @Bindable var state: LibraryState

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $state.isPickingFile,
                          allowedContentTypes: state.filePurpose == .outsideFolder ? [.folder] : [.item],
                          allowsMultipleSelection: state.filePurpose == .anything || state.filePurpose == .goodNotes) { result in
                Task { await state.take(result) }
            }
            .modifier(NewPictures(state: state))
    }
}
