import CoreContracts
import SwiftUI

/// Title, way back up, sorting and the button for new things. Two rows where one is too narrow.
struct LibraryHeader: View {
    let state: LibraryState
    let isWide: Bool
    let width: CGFloat

    private var isDocuments: Bool { state.tab == .documents }
    /// Below this width the options would lie under the window controls of iPadOS, in the middle
    /// of the top edge, which take the touches.
    private var isOneRow: Bool { width >= 900 }
    private var folder: LibraryFolder? { isDocuments ? state.place.flatMap { state.library.folder($0) } : nil }

    var body: some View {
        VStack(spacing: 0) {
            if folder != nil { path }
            HStack(spacing: 6) {
                leading
                Text(title)
                    .font(.largeTitle.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                if isDocuments {
                    if state.selection != nil {
                        selecting
                    } else {
                        if isOneRow { options }
                        NewButton(state: state)
                    }
                } else if state.tab == .trash, !state.entries.isEmpty {
                    LibraryTextButton(title: "Empty trash", color: .red) { state.question = .emptyTrash }
                }
            }
            if isDocuments, !isOneRow, state.selection == nil {
                HStack(spacing: 6) { options }.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.horizontal, LibraryLayout.margin(width) - 8)
        .padding(.vertical, 8)
    }

    private var isFiltered: Bool { state.filter != .everything }

    private var title: String {
        if let selection = state.selection { return selection.isEmpty ? "Select" : "\(selection.count) selected" }
        return folder?.name ?? state.tab.rawValue
    }

    // MARK: Left

    @ViewBuilder
    private var leading: some View {
        Button {
            if isWide { state.hidesSidebar.toggle() } else { state.isSidebarOpen = true }
        } label: { HeaderIcon(icon: .sidebar) }
            .buttonStyle(ChromeButtonStyle())
            .accessibilityLabel("Show or hide the sidebar")
        if let folder {
            Button { Motion.perform(Motion.quick) { state.show(folder.parent) } } label: { HeaderIcon(icon: .back) }
                .buttonStyle(ChromeButtonStyle())
                .accessibilityLabel("Back")
                .modifier(DropTarget(state: state, target: folder.parent))
        }
    }

    /// The folders around this one. Things can be dropped on each of them.
    private var path: some View {
        let state = state
        return ScrollView(.horizontal) {
            HStack(spacing: 0) {
                PathStep(state: state, name: "Documents", target: nil)
                ForEach(state.library.path(to: folder?.parent)) { @Sendable outer in
                    PathStep(state: state, name: outer.name, target: outer.id)
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .defaultScrollAnchor(.trailing, for: .initialOffset)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Right

    @ViewBuilder
    private var options: some View {
        @Bindable var state = state
        Menu {
            Picker("Sort by", selection: $state.sort) {
                ForEach(LibrarySort.allCases) { @Sendable sort in Text(sort.title).tag(sort) }
            }
            Picker("Show", selection: $state.filter) {
                ForEach(LibraryFilter.allCases) { @Sendable filter in Text(filter.rawValue).tag(filter) }
            }
        } label: {
            HStack(spacing: 6) {
                LibraryIcon.sort.image.font(.footnote)
                Text(isFiltered ? "\(state.sort.title) \u{00B7} \(state.filter.rawValue)" : state.sort.title).lineLimit(1)
            }
            .foregroundStyle(ChromeColor.accent)
            .padding(.horizontal, 8)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .accessibilityLabel(isFiltered ? "Sort by \(state.sort.title), showing \(state.filter.rawValue)" : "Sort by \(state.sort.title)")
        HStack(spacing: 0) {
            style("Grid", .grid, isList: false)
            style("List", .list, isList: true)
        }
        .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 10))
        LibraryTextButton(title: "Select") { state.selection = LibraryPicks() }
            .disabled(state.entries.isEmpty)
    }

    private func style(_ name: String, _ icon: LibraryIcon, isList: Bool) -> some View {
        let isOn = state.isList == isList
        return Button { Motion.perform(Motion.quick) { state.isList = isList } } label: {
            HeaderIcon(icon: icon, color: isOn ? ChromeColor.accent : ChromeColor.ink)
                .background(ChromeColor.selected.opacity(isOn ? 1 : 0), in: .rect(cornerRadius: 10))
        }
        .buttonStyle(ChromeButtonStyle())
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    @ViewBuilder
    private var selecting: some View {
        LibraryTextButton(title: "All") {
            let all = state.entries
            let isAll = state.selection?.count == all.count
            state.selection = isAll ? LibraryPicks() : all.reduce(into: LibraryPicks()) { $0.add($1.picks) }
        }
        .accessibilityLabel(state.selection?.count == state.entries.count ? "Select none" : "Select all")
        LibraryTextButton(title: "Done", isBold: true) { state.selection = nil }
    }
}

/// A folder around the open one, with the arrow that leads to it.
private struct PathStep: View {
    let state: LibraryState
    let name: String
    /// Nil is the top level.
    let target: FolderID?

    nonisolated init(state: LibraryState, name: String, target: FolderID?) {
        self.state = state
        self.name = name
        self.target = target
    }

    var body: some View {
        HStack(spacing: 0) {
            if target != nil {
                LibraryIcon.next.image.font(.caption2).foregroundStyle(ChromeColor.quiet).accessibilityHidden(true)
            }
            Button { Motion.perform(Motion.quick) { state.show(target) } } label: {
                Text(name)
                    .font(.subheadline)
                    .foregroundStyle(ChromeColor.accent)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(ChromeButtonStyle())
            .modifier(DropTarget(state: state, target: target))
        }
    }
}

private struct HeaderIcon: View {
    let icon: LibraryIcon
    var color = ChromeColor.ink

    var body: some View {
        icon.image
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(color)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
    }
}

/// Words as a button, at least 44 pt in both directions.
struct LibraryTextButton: View {
    let title: String
    var color = ChromeColor.accent
    var isBold = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .fontWeight(isBold ? .semibold : .regular)
                .foregroundStyle(color)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(ChromeButtonStyle())
    }
}
