import CoreContracts
import SwiftUI

/// Symbols that only page management uses.
enum PageIcon: String, CaseIterable {
    case turn = "rotate.right"
    case copy = "arrow.up.doc"
    case move = "folder"
    case select = "checkmark.circle"
    case ticked = "checkmark.circle.fill"
    case unticked = "circle"
    case locked = "lock.fill"

    var image: Image { Image(systemName: rawValue) }
}

extension Label where Title == Text, Icon == Image {
    init(_ title: String, page icon: PageIcon) { self.init(title, systemImage: icon.rawValue) }
}

/// Pages on their way to another place.
struct PageTransfer: Identifiable {
    let id = UUID()
    let pages: Set<PageID>
    let isMove: Bool

    var title: String {
        "\(isMove ? "Move" : "Copy") \(pages.count == 1 ? "page" : PageManager.count(pages.count)) to"
    }
}

// MARK: - Thumbnails

/// A page in the middle of its slot, with its marks. Turning it changes nothing outside the slot.
struct PageTile: View {
    let model: EditorModel
    let page: PageInfo
    let slotRatio: CGFloat
    var turns = 0
    var isCurrent = false
    var isMarked = false
    /// Nil while nothing is being selected.
    var isTicked: Bool?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let look = PageLook(page: page, turns: turns, isCurrent: isCurrent, isMarked: isMarked, isTicked: isTicked,
                            turning: reduceMotion ? nil : Motion.standard)
        let owner = model
        Color.clear
            .aspectRatio(1 / slotRatio, contentMode: .fit)
            .overlay { GeometryReader { @Sendable slot in FittedPage(model: owner, look: look, room: slot.size) } }
    }
}

private struct PageLook: Sendable {
    let page: PageInfo
    let turns: Int
    let isCurrent: Bool
    let isMarked: Bool
    let isTicked: Bool?
    let turning: Animation?
}

private struct FittedPage: View {
    let model: EditorModel
    let look: PageLook
    let room: CGSize

    /// SwiftUI may make this view off the main thread.
    nonisolated init(model: EditorModel, look: PageLook, room: CGSize) {
        self.model = model
        self.look = look
        self.room = room
    }

    var body: some View {
        let size = PageGridLayout.fitted(look.page.size, in: room)
        ZStack {
            PageThumbnail(model: model, page: look.page, pixels: 400, size: size, turns: look.turns,
                          isOutlined: look.isTicked ?? look.isCurrent)
            marks.frame(width: size.width, height: size.height)
        }
        .frame(width: room.width, height: room.height)
        .animation(look.turning, value: look.turns)
    }

    private var marks: some View {
        Color.clear
            .overlay(alignment: .topTrailing) {
                if look.isMarked { ChromeIcon.bookmarked.image.foregroundStyle(.red).padding(.trailing, 6) }
            }
            .overlay(alignment: .topLeading) {
                ZStack {
                    if let isTicked = look.isTicked {
                        (isTicked ? PageIcon.ticked : .unticked).image
                            .font(.system(size: 24))
                            .foregroundStyle(.white, isTicked ? ChromeColor.accent : .white)
                            .background(Color.black.opacity(isTicked ? 0 : 0.3), in: .circle)
                            .padding(6)
                            .transition(.opacity)
                    }
                }
                .motion(Motion.quick, value: look.isTicked)
            }
    }
}

/// Picture of a page, `size` large. Only this small view hears about strokes, on whatever page they are.
struct PageThumbnail: View {
    let model: EditorModel
    let page: PageInfo
    let pixels: Int
    let size: CGSize
    let turns: Int
    let isOutlined: Bool

    var body: some View {
        PagePicture(model: model, page: page, pixels: pixels, size: size, turns: turns, isOutlined: isOutlined,
                    revision: model.document.revisions[page.id] ?? 0)
    }
}

private struct PagePicture: View {
    private struct Version: Equatable {
        let page: PageInfo
        let revision: Int
    }

    let model: EditorModel
    let page: PageInfo
    let pixels: Int
    let size: CGSize
    let turns: Int
    let isOutlined: Bool
    let revision: Int
    @State private var image: UIImage?
    /// The value of `turns` that `image` belongs to.
    @State private var drawnTurns = 0

    /// Quarter turns that the picture does not show yet. The view makes up for them until the new picture comes,
    /// which then takes exactly the same place.
    private var missingTurns: Int { image == nil ? 0 : turns - drawnTurns }

    var body: some View {
        let isSideways = !missingTurns.isMultiple(of: 2)
        Rectangle()
            .fill(page.background.chromeColor)
            .overlay {
                ZStack { if let image { Image(uiImage: image).resizable().transition(.opacity) } }
                    .motion(Motion.quick, value: image == nil)
            }
            .clipShape(.rect(cornerRadius: 4))
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.15), lineWidth: 1) }
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .stroke(ChromeColor.accent, lineWidth: 3)
                    .opacity(isOutlined ? 1 : 0)
                    .motion(Motion.quick, value: isOutlined)
            }
            .frame(width: isSideways ? size.height : size.width, height: isSideways ? size.width : size.height)
            .rotationEffect(.degrees(90 * Double(missingTurns)))
            .task(id: Version(page: page, revision: revision)) { await draw() }
    }

    private func draw() async {
        // While someone writes on the page, wait for a pause instead of redrawing every stroke.
        // This also leaves a turn the time to finish.
        if image != nil { try? await Task.sleep(for: .milliseconds(500)) }
        guard !Task.isCancelled else { return }
        let picture = await model.thumbnail(of: page.id, maxPixels: pixels)
        // The page may have changed before SwiftUI could cancel this. Another task follows then.
        guard !Task.isCancelled, let picture, model.document.revisions[page.id] ?? 0 == revision else { return }
        image = picture
        drawnTurns = turns
    }
}

// MARK: - Bars

/// What can be done with the ticked pages.
struct PageActionBar: View {
    let model: EditorModel
    let manager: PageManager
    let ids: Set<PageID>
    /// True to move, false to copy.
    let choosePlace: (Bool) -> Void

    var body: some View {
        let keepsAPage = model.document.keepsAPage(without: ids)
        VStack(spacing: 0) {
            if !keepsAPage {
                Text("A notebook keeps at least one page.")
                    .font(.caption)
                    .foregroundStyle(ChromeColor.quiet)
                    .padding(.top, 6)
            }
            HStack(spacing: 0) {
                button("Turn", PageIcon.turn.image) { manager.turn(ids, in: model) }
                button("Copy to", PageIcon.copy.image) { choosePlace(false) }
                button("Move to", PageIcon.move.image) { choosePlace(true) }.disabled(!keepsAPage)
                button("Duplicate", ChromeIcon.duplicate.image) { manager.duplicate(ids, in: model) }
                button("Delete", ChromeIcon.trash.image, color: .red) { manager.delete(ids, in: model) }
                    .disabled(!keepsAPage)
            }
            .disabled(ids.isEmpty || manager.progress != nil)
        }
        .buttonStyle(ChromeButtonStyle())
        .padding(4)
        .modifier(PillBackground())
        .padding(8)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func button(_ title: String, _ icon: Image, color: Color = ChromeColor.ink,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                icon.font(.system(size: 19, weight: .medium)).frame(height: 24)
                Text(title).font(.caption).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(color)
            .frame(minWidth: 44, maxWidth: 92, minHeight: 52)
            .contentShape(.rect)
        }
        .accessibilityLabel(title)
    }
}

/// Lies over the bottom of the pages and goes away by itself.
struct PageNoticeBar: View {
    let model: EditorModel
    let manager: PageManager

    var body: some View {
        let notice = manager.notice(in: model.document)
        ZStack {
            if let progress = manager.progress {
                Text(progress.text)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.vertical, 12)
                    .padding(.horizontal, 16)
                    .background(ChromeColor.darkIcon, in: .rect(cornerRadius: 12))
                    .padding(12)
                    .transition(.crossfade)
            } else if let notice {
                content(notice).id(notice.id).transition(.crossfade)
            }
        }
        .motion(Motion.quick, value: notice?.id)
        .motion(Motion.quick, value: manager.progress == nil)
        .task(id: notice?.id) {
            guard let id = notice?.id else { return }
            try? await Task.sleep(for: .seconds(MessageTime.seconds(6)))
            if !Task.isCancelled { manager.hideNotice(id) }
        }
    }

    private func content(_ notice: PageNotice) -> some View {
        HStack(spacing: 4) {
            Text(notice.text)
                .font(.subheadline)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 12)
            if notice.deletion != nil {
                Button { manager.undoDeletion(in: model) } label: {
                    Text("Undo")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color(red: 0.49, green: 0.75, blue: 1))
                        .frame(minWidth: 56, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(ChromeButtonStyle())
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, notice.deletion == nil ? 16 : 4)
        .background(ChromeColor.darkIcon, in: .rect(cornerRadius: 12))
        .padding(12)
    }
}

// MARK: - Sheets

/// Where to copy or move pages: elsewhere in this notebook, or to another one.
struct PagePlacePicker: View {
    let model: EditorModel
    let manager: PageManager
    let transfer: PageTransfer
    @Environment(AppWindow.self) private var window: AppWindow?
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var working: PagePlace?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List {
                if search.isEmpty {
                    Section("This notebook") {
                        row(.afterCurrent, title: "After the current page",
                            detail: "Page \(model.document.currentIndex + 1)")
                            .disabled(isOnlyCurrentPage)
                        row(.end, title: "At the end")
                    }
                }
                if let library = window?.library { others(in: library) }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Find a notebook")
            .disabled(working != nil)
            .navigationTitle(transfer.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(working != nil)
                }
            }
        }
        .interactiveDismissDisabled(working != nil)
        .alert(transfer.isMove ? "The pages were not moved" : "The pages were not copied",
               isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") {}
        } message: {
            Text(failure ?? "")
        }
    }

    /// It cannot move behind itself.
    private var isOnlyCurrentPage: Bool {
        guard transfer.isMove, let current = model.document.currentPageID else { return false }
        return transfer.pages == [current]
    }

    private func others(in library: LibraryModel) -> some View {
        let targets = library.pageTargets(except: model.document.id, matching: search)
        let working = working
        let choose: @MainActor (PagePlace) -> Void = { send(to: $0) }
        return Section("Other notebooks") {
            ForEach(targets) { @Sendable target in
                PlaceRow(place: .notebook(target.id), title: target.title, detail: target.folder,
                         isLocked: target.isLocked, working: working, choose: choose)
            }
            if targets.isEmpty {
                Text(search.isEmpty ? "There are no other notebooks yet." : "No notebook has this name.")
                    .foregroundStyle(ChromeColor.quiet)
            }
        }
    }

    private func row(_ place: PagePlace, title: String, detail: String? = nil) -> some View {
        PlaceRow(place: place, title: title, detail: detail, isLocked: false, working: working) { send(to: $0) }
    }

    private func send(to place: PagePlace) {
        guard working == nil else { return }
        working = place
        Task {
            let outcome = await manager.send(transfer.pages, to: place, moving: transfer.isMove, in: model,
                                             library: window?.library)
            working = nil
            switch outcome {
            case .done: dismiss()
            case .cancelled: break
            case .failed(let reason): failure = reason
            }
        }
    }
}

private struct PlaceRow: View {
    let place: PagePlace
    let title: String
    let detail: String?
    let isLocked: Bool
    /// The place that pages are on their way to.
    let working: PagePlace?
    let choose: @MainActor (PagePlace) -> Void

    /// SwiftUI may make this view off the main thread.
    nonisolated init(place: PagePlace, title: String, detail: String?, isLocked: Bool, working: PagePlace?,
                     choose: @escaping @MainActor (PagePlace) -> Void) {
        self.place = place
        self.title = title
        self.detail = detail
        self.isLocked = isLocked
        self.working = working
        self.choose = choose
    }

    var body: some View {
        Button { choose(place) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(ChromeColor.ink)
                    if let detail { Text(detail).font(.footnote).foregroundStyle(ChromeColor.quiet) }
                }
                Spacer()
                if working == place {
                    ProgressView()
                } else if isLocked {
                    PageIcon.locked.image.foregroundStyle(ChromeColor.quiet).accessibilityLabel("Locked")
                }
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
    }
}

/// Pages stay here until they are recovered or deleted for good.
struct DeletedPagesSheet: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: PageID?
    @State private var isErasing = false

    var body: some View {
        let deleted = Array(model.document.deleted.reversed())
        let ratio = PageGridLayout.slotRatio(for: deleted.map(\.page))
        let owner = model
        let erase: @MainActor (PageID) -> Void = { id in
            chosen = id
            isErasing = true
        }
        NavigationStack {
            ScrollView {
                Text(deleted.isEmpty ? "There are no deleted pages."
                     : "Pages stay here until you recover them or delete them for good.")
                    .font(.subheadline)
                    .foregroundStyle(ChromeColor.quiet)
                    .multilineTextAlignment(.center)
                    .padding([.horizontal, .top], 16)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 16, alignment: .top)], spacing: 20) {
                    ForEach(deleted) { @Sendable page in
                        DeletedPageCell(model: owner, page: page, slotRatio: ratio, erase: erase)
                    }
                }
                .padding(16)
                .motion(Motion.standard, value: deleted.map(\.id))
            }
            .navigationTitle("Deleted pages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .alert("Delete this page for good?", isPresented: $isErasing, presenting: chosen) { id in
            Button("Cancel", role: .cancel) {}
            Button("Delete for good", role: .destructive) { model.document.eraseDeleted([id]) }
        } message: { _ in
            Text("This cannot be undone.")
        }
    }
}

private struct DeletedPageCell: View {
    let model: EditorModel
    let page: NotebookOutline.DeletedPage
    let slotRatio: CGFloat
    let erase: @MainActor (PageID) -> Void

    /// SwiftUI may make this view off the main thread.
    nonisolated init(model: EditorModel, page: NotebookOutline.DeletedPage, slotRatio: CGFloat,
                     erase: @escaping @MainActor (PageID) -> Void) {
        self.model = model
        self.page = page
        self.slotRatio = slotRatio
        self.erase = erase
    }

    var body: some View {
        let date = PageDateWords.deleted(page.date)
        VStack(spacing: 0) {
            PageTile(model: model, page: page.page, slotRatio: slotRatio)
                .accessibilityElement()
                .accessibilityLabel("Page \(page.index + 1). \(date)")
            Text(date)
                .font(.footnote)
                .foregroundStyle(ChromeColor.quiet)
                .multilineTextAlignment(.center)
                .padding(.top, 6)
                .accessibilityHidden(true)
            Button { model.recoverPages([page.id]) } label: { action("Recover", color: ChromeColor.accent) }
            Button { erase(page.id) } label: { action("Delete for good", color: .red) }
        }
        .buttonStyle(ChromeButtonStyle())
    }

    private func action(_ title: String, color: Color) -> some View {
        Text(title)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
    }
}
