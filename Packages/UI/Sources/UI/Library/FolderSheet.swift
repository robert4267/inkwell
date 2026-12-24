import CoreContracts
import SwiftUI

/// Name, colour and icon of a new or an existing folder, or a whole set of new ones.
struct FolderSheet: View {
    let state: LibraryState
    /// Nil makes a new one.
    let folder: LibraryFolder?
    @State private var name: String
    @State private var look: FolderLook
    /// A second quick tap must not make everything twice.
    @State private var isDone = false
    @Environment(\.dismiss) private var dismiss

    init(state: LibraryState, folder: LibraryFolder?) {
        self.state = state
        self.folder = folder
        _name = State(initialValue: folder?.name ?? "")
        _look = State(initialValue: folder?.look ?? FolderLook(tint: .blue, icon: .star))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    FolderPicture(look: look).frame(width: 150).frame(maxWidth: .infinity)
                    NameField(name: $name, prompt: folder?.name ?? "New folder", submit: save)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Colour").font(.headline)
                        DotGrid(values: FolderLook.Tint.allCases, chosen: look.tint, color: { $0.hex },
                                name: { $0.name }, choose: { look.tint = $0 })
                    }
                    icons
                    if folder == nil { sets }
                }
                .padding(20)
            }
            .navigationTitle(folder == nil ? "New folder" : "Edit folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(folder == nil ? "Create" : "Save", action: save)
                }
            }
        }
        .tint(ChromeColor.accent)
    }

    private var icons: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Icon").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 48, maximum: 56), spacing: 4)], alignment: .leading,
                      spacing: 4) {
                ForEach(FolderLook.Icon.allCases, id: \.self) { iconButton($0) }
            }
        }
    }

    private func iconButton(_ icon: FolderLook.Icon) -> some View {
        let isOn = look.icon == icon
        return Button { look.icon = icon } label: {
            ZStack {
                if icon == .none {
                    Text("None").font(.footnote).lineLimit(1).minimumScaleFactor(0.7)
                } else {
                    FolderIcon(icon: icon)
                }
            }
            .foregroundStyle(isOn ? ChromeColor.accent : ChromeColor.ink)
            .frame(width: 48, height: 48)
            .background(ChromeColor.selected.opacity(isOn ? 1 : 0), in: .rect(cornerRadius: 10))
            .contentShape(.rect)
            .motion(Motion.quick, value: isOn)
        }
        .buttonStyle(ChromeButtonStyle())
        .accessibilityLabel(icon == .none ? "No icon" : icon.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var sets: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Or add a ready-made set").font(.headline)
            Text("One tap adds six folders. You can rename or delete each of them later.")
                .font(.footnote)
                .foregroundStyle(ChromeColor.quiet)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110, maximum: 170), spacing: 14)], alignment: .leading,
                      spacing: 14) {
                ForEach(FolderSet.all) { set in setButton(set) }
            }
        }
    }

    private func setButton(_ set: FolderSet) -> some View {
        Button {
            guard !isDone else { return }
            isDone = true
            state.add(set)
            dismiss()
        } label: {
            VStack(spacing: 6) {
                if let first = set.folders.first { FolderPicture(look: first.look).frame(width: 84) }
                Text(set.name).font(.subheadline.weight(.semibold)).foregroundStyle(ChromeColor.accent)
                Text(set.folders.map(\.name).joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(ChromeColor.quiet)
                    .lineLimit(3, reservesSpace: true)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(ChromeButtonStyle())
    }

    private func save() {
        guard !isDone else { return }
        isDone = true
        guard let folder else {
            state.createFolder(name: name, look: look)
            dismiss()
            return
        }
        let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
        state.library.change(folder.id) {
            $0.look = look
            if !text.isEmpty { $0.name = text }
        }
        dismiss()
    }
}

/// Folders to move something to.
struct MoveSheet: View {
    struct Place: Identifiable, Equatable {
        /// Nil is the top level.
        let folder: LibraryFolder?
        let depth: Int
        var id: FolderID? { folder?.id }
    }

    let state: LibraryState
    let picks: LibraryPicks
    @Environment(\.dismiss) private var dismiss

    /// Every folder with its depth, without the moved ones and what is in them.
    @MainActor
    static func places(for picks: LibraryPicks, in library: LibraryModel) -> [Place] {
        var places = [Place(folder: nil, depth: 0)]
        func add(below parent: FolderID?, depth: Int) {
            let folders = library.folders(in: parent).filter { !picks.folders.contains($0.id) }
            for folder in folders.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
                places.append(Place(folder: folder, depth: depth))
                add(below: folder.id, depth: depth + 1)
            }
        }
        add(below: nil, depth: 1)
        return places
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 0) {
                    let places = Self.places(for: picks, in: state.library)
                    ForEach(places) { row($0) }
                    if places.allSatisfy(isHere) {
                        Text("There is no other place yet. Make a folder first.")
                            .font(.callout)
                            .foregroundStyle(ChromeColor.quiet)
                            .padding(20)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .navigationTitle("Move to")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .tint(ChromeColor.accent)
    }

    /// Everything chosen lies there already.
    private func isHere(_ place: Place) -> Bool {
        picks.folders.allSatisfy { state.library.folder($0)?.parent == place.id }
            && picks.notebooks.allSatisfy { state.library.notebook($0)?.folder == place.id }
    }

    private func row(_ place: Place) -> some View {
        Button {
            state.move(picks, to: place.id)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                if let folder = place.folder {
                    FolderPicture(look: folder.look).frame(width: 38)
                } else {
                    LibraryIcon.documents.image.frame(width: 38)
                }
                Text(place.folder?.name ?? "Documents").lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(ChromeColor.ink)
            // Deep folders keep room for their names in a narrow window.
            .padding(.leading, CGFloat(min(place.depth, 6)) * 20)
            .padding(.horizontal, 8)
            .frame(minHeight: 50)
            .contentShape(.rect)
        }
        .buttonStyle(ChromeButtonStyle())
        .disabled(isHere(place))
    }
}

/// What an import had to leave out.
struct NotesSheet: View {
    let title: String
    let notes: [String]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(Array(notes.enumerated()), id: \.offset) { Text($0.element) }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
        .tint(ChromeColor.accent)
    }
}
