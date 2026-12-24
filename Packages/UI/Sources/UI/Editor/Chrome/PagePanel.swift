import CoreContracts
import SwiftUI

/// Pages, outline and audio of the open notebook, at the left edge.
struct PagePanel: View {
    private enum Tab: String, CaseIterable, Identifiable {
        case pages = "Pages", outline = "Outline", audio = "Audio"
        var id: String { rawValue }
    }

    let model: EditorModel
    let isDocked: Bool
    @State private var tab = Tab.pages
    @State private var onlyBookmarks = false
    @State private var showsOverview = false

    init(model: EditorModel, isDocked: Bool) {
        self.model = model
        self.isDocked = isDocked
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Panel", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding([.horizontal, .top], 12)
            switch tab {
            case .pages: pages
            case .outline: OutlineList(model: model, didGo: didGo)
            case .audio:
                ContentUnavailableView("No recordings yet", systemImage: ChromeIcon.audio.rawValue,
                                       description: Text("Audio recording arrives in a later version."))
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
        .fullScreenCover(isPresented: $showsOverview) { PageOverview(model: model) }
    }

    @ViewBuilder
    private var pages: some View {
        HStack(spacing: 0) {
            Button { onlyBookmarks.toggle() } label: {
                PillIcon(icon: onlyBookmarks ? .bookmarked : .bookmark, isOn: onlyBookmarks)
            }
            .accessibilityLabel("Only bookmarked pages")
            .accessibilityAddTraits(onlyBookmarks ? .isSelected : [])
            Spacer()
            Button { showsOverview = true } label: { PillIcon(icon: .overview) }
                .accessibilityLabel("Page overview")
        }
        .buttonStyle(ChromeButtonStyle())
        .padding(.horizontal, 8)
        PageGrid(model: model, columns: 2, onlyBookmarks: onlyBookmarks, didGo: didGo)
    }

    /// In a narrow window the panel covers the page, so it makes way.
    private func didGo() { if !isDocked { model.showsPagePanel = false } }
}

/// All pages at once on the full screen.
struct PageOverview: View {
    let model: EditorModel
    @State private var onlyBookmarks = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                PageGrid(model: model, columns: geometry.size.width < 500 ? 2 : 4,
                         onlyBookmarks: onlyBookmarks, didGo: { dismiss() })
            }
            .navigationTitle(model.document.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(ChromeColor.bar, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Toggle(isOn: $onlyBookmarks) { Label("Only bookmarked pages", chrome: .bookmark) }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

/// Thumbnails to go to, reorder and manage pages.
struct PageGrid: View {
    let model: EditorModel
    let columns: Int
    let onlyBookmarks: Bool
    let didGo: () -> Void
    @State private var sheet: ChromeSheet?
    @State private var chosen: PageID?
    @State private var isDeleting = false
    @State private var isNaming = false
    @State private var title = ""

    private var pages: [PageDocument] {
        let document = model.document
        return onlyBookmarks ? document.pages.filter { document.bookmarks.contains($0.id) } : document.pages
    }

    var body: some View {
        let pages = pages
        ScrollViewReader { scroll in
            ScrollView {
                if pages.isEmpty {
                    Text("No bookmarked pages").foregroundStyle(ChromeColor.quiet).padding(.top, 40)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top),
                                         count: columns), spacing: 14) {
                    ForEach(pages) { cell($0) }
                }
                .padding(12)
                .motion(Motion.standard, value: pages.map(\.id))
            }
            // Keeps up with page turns, scrolling no further than needed.
            .onChange(of: model.page.id) { _, id in
                Motion.perform(Motion.standard) { scroll.scrollTo(id) }
            }
            .onAppear { scroll.scrollTo(model.page.id, anchor: .center) }
        }
        .sheet(item: $sheet) { ChromeSheetView(model: model, sheet: $0) }
        .alert("Delete this page?", isPresented: $isDeleting, presenting: chosen) { id in
            Button("Cancel", role: .cancel) {}
            Button("Delete page", role: .destructive) { model.deletePage(id) }
        } message: { _ in
            Text("This cannot be undone.")
        }
        .alert("Outline title", isPresented: $isNaming, presenting: chosen) { id in
            TextField("Title", text: $title)
            Button("Cancel", role: .cancel) {}
            Button("Save") { model.document.setOutline(title, for: id) }
        }
    }

    private func cell(_ page: PageDocument) -> some View {
        let number = (model.document.index(of: page.id) ?? 0) + 1
        let isCurrent = page.id == model.page.id
        let isMarked = model.document.bookmarks.contains(page.id)
        return VStack(spacing: 5) {
            PageThumbnail(model: model, page: page, pixels: 400)
                .overlay {
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(ChromeColor.accent, lineWidth: 3)
                        .opacity(isCurrent ? 1 : 0)
                        .motion(Motion.quick, value: isCurrent)
                }
                .overlay(alignment: .topTrailing) {
                    if isMarked { ChromeIcon.bookmarked.image.foregroundStyle(.red).padding(.trailing, 6) }
                }
            Text("\(number)").font(.footnote).foregroundStyle(isCurrent ? ChromeColor.accent : ChromeColor.quiet)
        }
        .contentShape(.rect)
        .onTapGesture { go(to: page.id) }
        .contextMenu { menu(for: page, number: number, isMarked: isMarked) }
        .draggable(page.id.rawValue.uuidString)
        .dropDestination(for: String.self) { texts, _ in drop(texts.first, on: page.id) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(number)\(isMarked ? ", bookmarked" : "")")
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { go(to: page.id) }
    }

    @ViewBuilder
    private func menu(for page: PageDocument, number: Int, isMarked: Bool) -> some View {
        Button { sheet = .newPage(at: number - 1) } label: { Label("Add page before", chrome: .addPage) }
        Button { sheet = .newPage(at: number) } label: { Label("Add page after", chrome: .addPage) }
        Button { model.duplicatePage(page.id) } label: { Label("Duplicate", chrome: .duplicate) }
        Divider()
        Button { model.document.toggleBookmark(page.id) } label: {
            Label(isMarked ? "Remove bookmark" : "Bookmark", chrome: isMarked ? .bookmarked : .bookmark)
        }
        Button {
            chosen = page.id
            title = model.document.outline[page.id] ?? ""
            isNaming = true
        } label: {
            Label(model.document.outline[page.id] == nil ? "Add to outline" : "Rename in outline", chrome: .outline)
        }
        Divider()
        Button(role: .destructive) {
            chosen = page.id
            isDeleting = true
        } label: { Label("Delete", chrome: .trash) }
            .disabled(model.document.pages.count < 2)
    }

    private func go(to id: PageID) {
        if let index = model.document.index(of: id) { model.goToPage(index) }
        didGo()
    }

    /// The dragged page takes the place of the one it is dropped on.
    private func drop(_ text: String?, on target: PageID) -> Bool {
        guard let raw = text.flatMap(UUID.init(uuidString:)), raw != target.rawValue,
              model.document.index(of: PageID(raw)) != nil,
              let index = model.document.index(of: target) else { return false }
        model.movePage(PageID(raw), to: index)
        return true
    }
}

struct PageThumbnail: View {
    let model: EditorModel
    let page: PageDocument
    let pixels: Int
    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(page.paper.background.chromeColor)
            .aspectRatio(page.size.width / page.size.height, contentMode: .fit)
            .overlay {
                ZStack { if let image { Image(uiImage: image).resizable().transition(.opacity) } }
                    .motion(Motion.quick, value: image == nil)
            }
            .clipShape(.rect(cornerRadius: 4))
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.15), lineWidth: 1) }
            .task(id: page) {
                // While someone writes on the page, wait for a pause instead of redrawing every stroke.
                if image != nil { try? await Task.sleep(for: .milliseconds(500)) }
                guard !Task.isCancelled else { return }
                let picture = await model.thumbnail(of: page, maxPixels: pixels)
                if !Task.isCancelled, let picture { image = picture }
            }
    }
}

private struct OutlineList: View {
    let model: EditorModel
    let didGo: () -> Void
    @State private var chosen: PageID?
    @State private var isNaming = false
    @State private var title = ""

    private struct Entry: Identifiable {
        let id: PageID
        let index: Int
        let title: String
    }

    private var entries: [Entry] {
        model.document.pages.enumerated().compactMap { index, page in
            model.document.outline[page.id].map { Entry(id: page.id, index: index, title: $0) }
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(entries) { row($0) }
                if entries.isEmpty {
                    Text("Give pages a title to find them here.")
                        .font(.subheadline)
                        .foregroundStyle(ChromeColor.quiet)
                        .padding(.vertical, 16)
                }
                Button { name(model.page.id) } label: {
                    Label(model.document.outline[model.page.id] == nil ? "Add this page" : "Rename this page",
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

    private func row(_ entry: Entry) -> some View {
        Button {
            model.goToPage(entry.index)
            didGo()
        } label: {
            HStack {
                Text(entry.title).lineLimit(2).multilineTextAlignment(.leading)
                Spacer()
                Text("\(entry.index + 1)").foregroundStyle(ChromeColor.quiet)
            }
            .fontWeight(entry.id == model.page.id ? .semibold : .regular)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .contextMenu {
            Button { name(entry.id) } label: { Label("Rename", chrome: .rename) }
            Button(role: .destructive) { model.document.setOutline(nil, for: entry.id) } label: {
                Label("Remove from outline", chrome: .trash)
            }
        }
    }

    private func name(_ id: PageID) {
        chosen = id
        title = model.document.outline[id] ?? ""
        isNaming = true
    }
}
