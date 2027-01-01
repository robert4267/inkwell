import CoreContracts
import SwiftUI

/// Finds notebooks and folders by name.
struct LibrarySearch: View {
    let window: AppWindow
    @Bindable var state: LibraryState
    let width: CGFloat
    @FocusState private var isTyping: Bool

    private var hasQuery: Bool { state.query.contains { !$0.isWhitespace } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                field
                Text("Searches the names of notebooks and folders. Searching inside your handwriting comes later.")
                    .font(.footnote)
                    .foregroundStyle(ChromeColor.quiet)
            }
            .padding(.horizontal, LibraryLayout.margin(width))
            if hasQuery {
                if state.entries.isEmpty {
                    LibraryNote(text: "Nothing has this name.")
                } else {
                    LibraryItems(window: window, state: state, width: width)
                }
            } else {
                Spacer(minLength: 0)
            }
        }
        // Coming back to results, the keyboard would only cover them.
        .onAppear { isTyping = !hasQuery }
    }

    private var field: some View {
        HStack(spacing: 8) {
            LibraryIcon.search.image.foregroundStyle(ChromeColor.quiet).accessibilityHidden(true)
            TextField("Find a notebook or folder", text: $state.query)
                .focused($isTyping)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !state.query.isEmpty {
                Button { state.query = "" } label: {
                    LibraryIcon.clear.image
                        .foregroundStyle(ChromeColor.quiet)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(ChromeButtonStyle())
                .accessibilityLabel("Clear")
            }
        }
        .padding(.leading, 12)
        .frame(minHeight: 44)
        .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 10))
    }
}

/// One quiet line in an empty place.
struct LibraryNote: View {
    let text: String

    var body: some View {
        Text(text)
            .foregroundStyle(ChromeColor.quiet)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .padding(.top, 70)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// Things wait here until they are restored or deleted for good.
struct LibraryTrash: View {
    let state: LibraryState
    let width: CGFloat

    var body: some View {
        let entries = state.entries
        if entries.isEmpty {
            LibraryNote(text: "The trash is empty.")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Text("Things stay here until you empty the trash.")
                        .foregroundStyle(ChromeColor.quiet)
                        .padding(.bottom, 8)
                    let owner = state
                    ForEach(entries) { @Sendable entry in
                        TrashRow(entry: entry, state: owner)
                        Divider()
                    }
                }
                .padding(.horizontal, LibraryLayout.margin(width))
                .padding(.bottom, 120)
                .motion(Motion.standard, value: entries.map(\.id))
            }
        }
    }
}

private struct TrashRow: View {
    let entry: LibraryEntry
    let state: LibraryState

    nonisolated init(entry: LibraryEntry, state: LibraryState) {
        self.entry = entry
        self.state = state
    }

    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 14) {
                LibraryEntryPicture(entry: entry, library: state.library).frame(width: 44, height: 58)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name).fontWeight(.semibold).lineLimit(2)
                    Text(entry.detail(in: state.library)).font(.footnote).foregroundStyle(ChromeColor.quiet)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(entry.spoken(in: state.library))
            LibraryTextButton(title: "Restore") { state.restore(entry.picks) }
                .accessibilityLabel("Restore \(entry.name)")
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
            LibraryTextButton(title: "Delete", color: .red) {
                state.question = .delete(entry.picks, name: entry.name)
            }
            .accessibilityLabel("Delete \(entry.name) for good")
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
        .padding(.vertical, 8)
    }
}
