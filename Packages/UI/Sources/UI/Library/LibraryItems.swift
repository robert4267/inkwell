import CoreContracts
import SwiftUI
import UIKit

/// The folders and notebooks of the current place, as a grid or a list.
struct LibraryItems: View {
    let window: AppWindow
    let state: LibraryState
    let width: CGFloat

    var body: some View {
        let entries = state.entries
        if entries.isEmpty {
            if state.library.isLoaded { LibraryEmpty(state: state) }
        } else {
            ScrollView {
                Group {
                    if state.isList { list(entries) } else { grid(entries) }
                }
                .padding(.horizontal, LibraryLayout.margin(width))
                .padding(.top, 8)
                // Room for the selection bar and messages.
                .padding(.bottom, 120)
                .motion(Motion.standard, value: entries.map(\.id))
            }
        }
    }

    private func grid(_ entries: [LibraryEntry]) -> some View {
        let isNarrow = width < 500
        let setup = setup
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: isNarrow ? 104 : 148, maximum: 220),
                                            spacing: isNarrow ? 14 : 24, alignment: .bottom)],
                         spacing: isNarrow ? 20 : 26) {
            ForEach(entries) { @Sendable entry in LibraryCell(entry: entry, setup: setup) }
        }
    }

    private func list(_ entries: [LibraryEntry]) -> some View {
        let setup = setup
        return LazyVStack(spacing: 0) {
            ForEach(entries) { @Sendable entry in
                LibraryRow(entry: entry, setup: setup)
                Divider()
            }
        }
    }

    private var setup: LibraryListSetup {
        var openPages: [NotebookID: PageID] = [:]
        for document in window.editor?.workspace.documents ?? [] { openPages[document.id] = document.pages.first?.id }
        return LibraryListSetup(state: state, selection: state.selection, openPages: openPages)
    }
}

/// What every folder and notebook in the grid or the list needs.
private struct LibraryListSetup: Sendable {
    let state: LibraryState
    let selection: LibraryPicks?
    /// First pages of the notebooks open in this window.
    let openPages: [NotebookID: PageID]

    func openPage(of entry: LibraryEntry) -> PageID? {
        guard case .notebook(let info) = entry else { return nil }
        return openPages[info.id]
    }
}

private struct LibraryEmpty: View {
    let state: LibraryState

    private var text: String {
        if state.tab == .favorites { return "Notebooks you mark as favourites show up here." }
        if state.filter != .everything { return "Nothing here belongs to \u{201C}\(state.filter.rawValue)\u{201D}." }
        if state.place != nil { return "This folder is empty." }
        return "Welcome to Inkwell. Your notebooks will live here."
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                (state.tab == .favorites ? LibraryIcon.favorite : .notebook).image
                    .font(.system(size: 44, weight: .light))
                    .accessibilityHidden(true)
                Text(text).multilineTextAlignment(.center)
                if state.filter != .everything {
                    LibraryTextButton(title: "Show everything") { state.filter = .everything }
                } else if state.tab == .documents {
                    Button { state.sheet = .newNotebook } label: {
                        Text("New notebook").fontWeight(.semibold).foregroundStyle(.white).padding(.horizontal, 10).frame(minHeight: 32)
                    }
                    .buttonStyle(.borderedProminent)
                    // White text needs the darker blue in both appearances.
                    .tint(Color(red: 0.122, green: 0.471, blue: 0.784))
                }
            }
            .foregroundStyle(ChromeColor.quiet)
            .padding(.horizontal, 24)
            .padding(.top, 90)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

extension LibraryEntry {
    @MainActor
    func detail(in library: LibraryModel) -> String {
        switch self {
        case .folder(let folder):
            LibraryWords.count(library.folders(in: folder.id).count + library.notebooks(in: folder.id).count,
                               "item", "items")
        case .notebook(let notebook): LibraryWords.date(notebook.edited)
        }
    }

    /// With the folder it lies in, for lists that gather things from everywhere.
    @MainActor
    func detail(in state: LibraryState) -> String {
        let parent: FolderID? = switch self {
        case .folder(let folder): folder.parent
        case .notebook(let notebook): notebook.folder
        }
        let detail = detail(in: state.library)
        guard state.tab == .search || state.tab == .favorites, let parent,
              let place = state.library.folder(parent) else { return detail }
        return "\(place.name) \u{00B7} \(detail)"
    }

    var trashed: Date? {
        switch self {
        case .folder(let folder): folder.trashed
        case .notebook(let notebook): notebook.trashed
        }
    }

    /// What VoiceOver reads.
    @MainActor
    func spoken(in library: LibraryModel) -> String {
        var parts = [name]
        switch self {
        case .folder: parts.append("folder")
        case .notebook(let notebook):
            parts.append("notebook")
            if notebook.isFavorite { parts.append("favourite") }
            if notebook.isLocked { parts.append("locked") }
        }
        return (parts + [detail(in: library)]).joined(separator: ", ")
    }
}

/// Cover, first page or folder.
struct LibraryEntryPicture: View {
    let entry: LibraryEntry
    let library: LibraryModel
    var openPage: PageID?

    var body: some View {
        switch entry {
        case .folder(let folder): FolderPicture(look: folder.look)
        case .notebook(let info): NotebookPicture(info: info, library: library, openPage: openPage)
        }
    }
}

// MARK: - Grid

private struct LibraryCell: View {
    let entry: LibraryEntry
    let setup: LibraryListSetup

    nonisolated init(entry: LibraryEntry, setup: LibraryListSetup) {
        self.entry = entry
        self.setup = setup
    }

    private var state: LibraryState { setup.state }
    private var openPage: PageID? { setup.openPage(of: entry) }
    /// Nil outside of select mode.
    private var tick: Bool? { setup.selection?.contains(entry.id) }

    var body: some View {
        VStack(spacing: 6) {
            Button { state.choose(entry) } label: { picture }
                .buttonStyle(ChromeButtonStyle())
                .modifier(LibraryItemActions(entry: entry, state: state, tick: tick))
            // Names of one and two lines take the same room, so that the pictures of a row stand on one line.
            ZStack(alignment: .top) {
                VStack(spacing: 2) {
                    Text("A\nA").font(.subheadline.weight(.semibold))
                    Text("A").font(.footnote)
                }
                .hidden()
                .accessibilityHidden(true)
                name
            }
        }
    }

    private var picture: some View {
        LibraryEntryPicture(entry: entry, library: state.library, openPage: openPage)
            .frame(maxWidth: .infinity)
            .overlay { NotebookMarks(entry: entry) }
            .overlay(alignment: .topLeading) {
                if let tick { TickMark(isOn: tick).padding(6) }
            }
            .contentShape(.rect)
    }

    @ViewBuilder
    private var name: some View {
        if tick == nil {
            Menu { LibraryItemMenu(entry: entry, state: state) } label: { nameLabel(hasMenu: true) }
                .buttonStyle(.plain)
                .accessibilityLabel("Menu for \(entry.name)")
        } else {
            nameLabel(hasMenu: false)
                .onTapGesture { state.choose(entry) }
                .accessibilityHidden(true)
        }
    }

    private func nameLabel(hasMenu: Bool) -> some View {
        let name = Text(entry.name)
        let chevron: Text = Text(LibraryIcon.chevron.image).font(.caption.weight(.semibold)).foregroundStyle(ChromeColor.accent)
        return VStack(spacing: 2) {
            (hasMenu ? name + Text(verbatim: " ") + chevron : name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ChromeColor.ink)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            Text(entry.detail(in: state)).font(.footnote).foregroundStyle(ChromeColor.quiet).lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .top)
        .contentShape(.rect)
    }
}

/// Star and lock on the picture of a notebook.
private struct NotebookMarks: View {
    let entry: LibraryEntry

    var body: some View {
        if case .notebook(let info) = entry {
            ZStack(alignment: .topTrailing) {
                Color.clear
                if info.isFavorite {
                    LibraryIcon.favorites.image
                        .font(.system(size: 17))
                        .foregroundStyle(Color(red: 0.88, green: 0.22, blue: 0.17))
                        .shadow(color: .white.opacity(0.9), radius: 1)
                        .padding(8)
                }
                if info.isLocked {
                    LibraryIcon.lock.image
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.5), in: .circle)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct TickMark: View {
    let isOn: Bool

    var body: some View {
        (isOn ? LibraryIcon.ticked : .unticked).image
            .font(.system(size: 24))
            .foregroundStyle(.white, Color(red: 0.122, green: 0.471, blue: 0.784))
            .background(.black.opacity(isOn ? 0 : 0.3), in: .circle)
            .motion(Motion.quick, value: isOn)
    }
}

// MARK: - List

private struct LibraryRow: View {
    let entry: LibraryEntry
    let setup: LibraryListSetup

    nonisolated init(entry: LibraryEntry, setup: LibraryListSetup) {
        self.entry = entry
        self.setup = setup
    }

    private var state: LibraryState { setup.state }
    private var openPage: PageID? { setup.openPage(of: entry) }
    /// Nil outside of select mode.
    private var tick: Bool? { setup.selection?.contains(entry.id) }

    private var notebook: NotebookInfo? {
        if case .notebook(let info) = entry { info } else { nil }
    }

    var body: some View {
        HStack(spacing: 6) {
            Button { state.choose(entry) } label: { label }
                .buttonStyle(ChromeButtonStyle())
                .modifier(LibraryItemActions(entry: entry, state: state, tick: tick))
            if tick == nil {
                Menu { LibraryItemMenu(entry: entry, state: state) } label: {
                    LibraryIcon.chevron.image
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(ChromeColor.accent)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Menu for \(entry.name)")
            }
        }
    }

    private var label: some View {
        HStack(spacing: 14) {
            if let tick { TickMark(isOn: tick) }
            LibraryEntryPicture(entry: entry, library: state.library, openPage: openPage)
                .frame(width: 44, height: 58)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).fontWeight(.semibold).foregroundStyle(ChromeColor.ink).lineLimit(2)
                Text(entry.detail(in: state)).font(.footnote).foregroundStyle(ChromeColor.quiet)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if notebook?.isLocked == true { LibraryIcon.lock.image.foregroundStyle(ChromeColor.quiet) }
            if notebook?.isFavorite == true { LibraryIcon.favorites.image.foregroundStyle(.red) }
        }
        .padding(.vertical, 8)
        .contentShape(.rect)
    }
}

// MARK: - Actions

/// Long press, dragging, dropping and VoiceOver, the same in the grid and in the list.
private struct LibraryItemActions: ViewModifier {
    let entry: LibraryEntry
    let state: LibraryState
    let tick: Bool?

    /// In select mode all ticked things move together.
    private var dragged: LibraryPicks {
        if let selection = state.selection, selection.contains(entry.id) { selection } else { entry.picks }
    }

    func body(content: Content) -> some View {
        content
            .contextMenu { if tick == nil { LibraryItemMenu(entry: entry, state: state) } }
            .draggable(dragged)
            .modifier(FolderDrop(entry: entry, state: state))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(entry.spoken(in: state.library))
            .accessibilityAddTraits(tick == true ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { state.choose(entry) }
    }
}

private struct FolderDrop: ViewModifier {
    let entry: LibraryEntry
    let state: LibraryState

    func body(content: Content) -> some View {
        if case .folder(let folder) = entry {
            content.modifier(DropTarget(state: state, target: folder.id))
        } else {
            content
        }
    }
}

/// Everything that can be done with one folder or notebook.
private struct LibraryItemMenu: View {
    let entry: LibraryEntry
    let state: LibraryState

    var body: some View {
        Button { state.askForName(of: entry) } label: { Label("Rename", library: .rename) }
        switch entry {
        case .folder(let folder):
            Button { state.sheet = .look(folder.id) } label: { Label("Colour and icon", library: .look) }
        case .notebook(let notebook): items(for: notebook)
        }
        Button { state.sheet = .move(entry.picks) } label: { Label("Move", library: .move) }
        Divider()
        Button(role: .destructive) { Task { await state.trash(entry.picks) } } label: {
            Label("Move to trash", library: .trash)
        }
    }

    @ViewBuilder
    private func items(for notebook: NotebookInfo) -> some View {
        Button { state.toggleFavorite([notebook.id]) } label: {
            Label(notebook.isFavorite ? "Remove favourite" : "Favourite",
                  library: notebook.isFavorite ? .notFavorite : .favorite)
        }
        Button { Task { await state.duplicate([notebook.id]) } } label: { Label("Duplicate", library: .duplicate) }
        Button { Task { await state.toggleLock(notebook.id) } } label: {
            Label(notebook.isLocked ? "Remove lock" : "Lock", library: notebook.isLocked ? .unlock : .lock)
        }
        Button { state.sheet = .cover(notebook.id) } label: { Label("Cover", library: .look) }
        Button { Task { await state.share(notebook.id) } } label: { Label("Share", library: .share) }
        if UIApplication.shared.supportsMultipleScenes {
            Button { state.openInNewWindow(notebook.id) } label: { Label("Open in new window", library: .newWindow) }
        }
    }
}
