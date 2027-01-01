import CoreContracts
import DocumentStore
import SwiftUI
import UniformTypeIdentifiers

/// Picture of a paper, drawn by the same code as the page.
struct PaperPreview: View {
    let paper: Paper
    let size: CGSize
    @State private var image: UIImage?

    private struct Request: Equatable {
        let paper: Paper
        let size: CGSize
    }

    var body: some View {
        Rectangle()
            .fill(paper.background.chromeColor)
            .aspectRatio(size.width / size.height, contentMode: .fit)
            .overlay {
                ZStack { if let image { Image(uiImage: image).resizable().transition(.opacity) } }
                    .motion(Motion.quick, value: image == nil)
            }
            .clipShape(.rect(cornerRadius: 4))
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.15), lineWidth: 1) }
            .task(id: Request(paper: paper, size: size)) {
                let picture = await TemplateGallery.preview(of: paper, pageSize: size, pixelWidth: 240)
                guard !Task.isCancelled else { return }
                image = picture.map { UIImage(cgImage: $0) }
            }
    }
}

/// Adds a page in one tap from recent choices, or leads to all templates.
struct AddPagePopover: View {
    enum Place: String, CaseIterable, Identifiable {
        case before = "Before", after = "After", last = "Last"
        var id: String { rawValue }

        func index(current: Int, count: Int) -> Int {
            switch self {
            case .before: current
            case .after: current + 1
            case .last: count
            }
        }
    }

    let model: EditorModel
    /// Called with the index for the new page.
    let showTemplates: (Int) -> Void
    private let settings = ChromeSettings.shared
    @State private var place = Place.after
    /// A second quick tap must not add a second page.
    @State private var isDone = false
    @Environment(AppWindow.self) private var window: AppWindow?
    @Environment(\.dismiss) private var dismiss

    init(model: EditorModel, showTemplates: @escaping (Int) -> Void) {
        self.model = model
        self.showTemplates = showTemplates
    }

    private var index: Int { place.index(current: model.document.currentIndex, count: model.document.pages.count) }
    private var likeThisPage: PageSetup { PageSetup(paper: model.page.paper, size: model.page.size) }

    var body: some View {
        let choose: @MainActor (PageSetup) -> Void = { add($0) }
        PopoverBody(width: 300) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Add page").font(.headline)
                Picker("Place", selection: $place) {
                    ForEach(Place.allCases) { @Sendable place in Text(place.rawValue).tag(place) }
                }
                .pickerStyle(.segmented)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3),
                          spacing: 12) {
                    AddPageTile(setup: likeThisPage, title: "Like this page", add: choose)
                    ForEach(Array(recent.enumerated()), id: \.offset) { @Sendable entry in
                        AddPageTile(setup: entry.element, title: nil, add: choose)
                    }
                }
                Button {
                    showTemplates(index)
                    dismiss()
                } label: {
                    Label("All templates and import", chrome: .template)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                if let window {
                    Button {
                        guard !isDone else { return }
                        isDone = true
                        let pages = model.document.pages
                        window.imports.pickPages(for: model.document.id, after: index > 0 ? pages[index - 1].id : nil)
                        dismiss()
                    } label: {
                        Label("Insert PDF or pictures", chrome: .importFile)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private var recent: [PageSetup] { Array(settings.recentSetups.filter { $0 != likeThisPage }.prefix(5)) }

    private func add(_ setup: PageSetup) {
        guard !isDone else { return }
        isDone = true
        model.addPage(at: index, paper: setup.paper, size: setup.size)
        dismiss()
    }
}

private struct AddPageTile: View {
    let setup: PageSetup
    /// Nil shows the name of the paper.
    let title: String?
    let add: @MainActor (PageSetup) -> Void

    /// SwiftUI may make this view off the main thread. So may it with all others here that have such an `init`.
    nonisolated init(setup: PageSetup, title: String?, add: @escaping @MainActor (PageSetup) -> Void) {
        self.setup = setup
        self.title = title
        self.add = add
    }

    var body: some View {
        let title = title ?? TemplateNames.name(of: setup.paper.template.kind)
        Button { add(setup) } label: {
            VStack(spacing: 4) {
                PaperPreview(paper: setup.paper, size: setup.size).frame(height: 92)
                Text(title).font(.caption).foregroundStyle(ChromeColor.quiet).lineLimit(2)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add page: \(title)")
    }
}

enum TemplateNames {
    static func name(of kind: PaperTemplate.Kind) -> String {
        TemplateGallery.entries.first { $0.kind == kind }?.name ?? "Imported"
    }
}

/// The choices made in the template sheet.
struct TemplateChoice: Equatable {
    enum Format: Hashable {
        /// The size of the page being looked at.
        case current
        case preset(String)
        case custom
    }

    var kind = PaperTemplate.Kind.ruledWide
    var color = PaperColor.white
    /// Overrides `color`.
    var background: InkColor?
    var lineColor: InkColor?
    var asset: PageAsset?
    /// Page of a PDF, from 1.
    var assetPage: Int?
    /// An imported paper brings its own colour, which decides whether ink on it is dark or light.
    var assetIsDark = false
    var format = Format.current
    var isLandscape = false
    /// Millimetres, for a custom size.
    var width = 210.0
    var height = 297.0
    let currentSize: CGSize

    init(paper: Paper, size: CGSize) {
        kind = paper.template.kind
        color = paper.color
        background = paper.template.background
        lineColor = paper.template.lineColor
        asset = paper.template.asset
        assetPage = paper.template.assetPage
        assetIsDark = asset != nil && paper.isDark
        isLandscape = size.width > size.height
        currentSize = size
    }

    func paper(_ kind: PaperTemplate.Kind) -> Paper {
        guard kind == .imported else {
            return Paper(color: color, template: PaperTemplate(kind: kind, background: background, lineColor: lineColor))
        }
        return Paper(color: assetIsDark ? .dark : .white,
                     template: PaperTemplate(kind: kind, lineColor: lineColor, asset: asset, assetPage: assetPage))
    }

    var paper: Paper { paper(kind) }

    var size: CGSize {
        switch format {
        case .current:
            let short = min(currentSize.width, currentSize.height), long = max(currentSize.width, currentSize.height)
            return isLandscape ? CGSize(width: long, height: short) : CGSize(width: short, height: long)
        case .preset(let name):
            return (PageSize.presets.first { $0.name == name } ?? .a4).size(landscape: isLandscape)
        case .custom:
            let points = PenWidth.pointsPerMillimetre
            return PageSize.custom(width: width * points, height: height * points).size(landscape: isLandscape)
        }
    }

    /// Uses an imported file as the paper. `natural` is its size in points or pixels.
    mutating func use(_ new: PageAsset, natural: CGSize, isDark: Bool, fitsPage: Bool) {
        asset = new
        assetPage = nil
        assetIsDark = isDark
        kind = .imported
        guard fitsPage, natural.width > 0, natural.height > 0 else { return }
        // Pictures have no size on paper, so they become as long as A4.
        let longest = max(natural.width, natural.height)
        let scale = new.kind == .image ? PageSize.a4.portrait.height / longest : min(1, 3000 / longest)
        format = .custom
        isLandscape = natural.width > natural.height
        width = Double(natural.width * scale) / PenWidth.pointsPerMillimetre
        height = Double(natural.height * scale) / PenWidth.pointsPerMillimetre
    }
}

/// Chooses paper for a new page, or for the page on screen.
struct TemplateSheet: View {
    enum Purpose: Equatable {
        case newPage(at: Int)
        case change
    }

    let model: EditorModel
    let purpose: Purpose
    @State private var choice: TemplateChoice
    @State private var isImporting = false
    @State private var importFailed = false
    /// The chosen PDF has more than the one page that becomes the paper.
    @State private var leavesOutPages = false
    /// Nil shows every group.
    @State private var group: TemplateGallery.Group?
    @State private var isDone = false
    @Environment(\.dismiss) private var dismiss

    init(model: EditorModel, purpose: Purpose) {
        self.model = model
        self.purpose = purpose
        let last = purpose == .change ? nil : ChromeSettings.shared.recentSetups.first
        _choice = State(initialValue: TemplateChoice(paper: last?.paper ?? model.page.paper, size: model.page.size))
    }

    private var isNew: Bool { purpose != .change }
    private var pageSize: CGSize { isNew ? choice.size : model.page.size }

    var body: some View {
        let shown = choice, size = pageSize
        let choose: @MainActor (PaperTemplate.Kind) -> Void = { choice.kind = $0 }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if isNew { TemplateSizeOptions(choice: $choice) }
                    TemplateColorOptions(choice: $choice)
                    groups
                    ForEach(TemplateGallery.Group.allCases.filter { group == nil || group == $0 }) { @Sendable group in
                        TemplateSection(group: group, choice: shown, pageSize: size, choose: choose)
                    }
                    if group == nil { imported }
                }
                .padding(20)
            }
            .navigationTitle(isNew ? "Add page" : "Change template")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(isNew ? "Add" : "Apply", action: finish) }
            }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.pdf, .image]) { result in
            switch result {
            case .success(let url): Task { await load(url) }
            case .failure: importFailed = true
            }
        }
        .alert("This file could not be used", isPresented: $importFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Choose a PDF without a password, or a picture.")
        }
    }

    private var groups: some View {
        let chosen = group
        let choose: @MainActor (TemplateGallery.Group?) -> Void = { group = $0 }
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                TemplateGroupButton(group: nil, isChosen: chosen == nil, choose: choose)
                ForEach(TemplateGallery.Group.allCases) { @Sendable group in
                    TemplateGroupButton(group: group, isChosen: chosen == group, choose: choose)
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private var imported: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Import").font(.headline)
            LazyVGrid(columns: TemplateSection.columns, alignment: .leading, spacing: 16) {
                if choice.asset != nil {
                    TemplateTile(kind: .imported, name: "Imported", choice: choice, pageSize: pageSize) {
                        choice.kind = $0
                    }
                }
                Button { isImporting = true } label: {
                    VStack(spacing: 6) {
                        ChromeIcon.importFile.image.font(.title2)
                        Text("PDF or picture").font(.caption)
                    }
                    .frame(maxWidth: .infinity, minHeight: 104)
                    .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
            if leavesOutPages {
                Text("""
                    This PDF has more pages. Only the first one is used as paper. \
                    For the whole PDF, go to the library, press New, then Import.
                    """)
                    .font(.footnote)
                    .foregroundStyle(ChromeColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func load(_ url: URL) async {
        guard let (asset, size, isDark, hasMorePages) = await TemplateFile.read(url) else {
            importFailed = true
            return
        }
        leavesOutPages = hasMorePages
        choice.use(asset, natural: size, isDark: isDark, fitsPage: isNew)
    }

    private func finish() {
        guard !isDone else { return }
        isDone = true
        switch purpose {
        case .newPage(let index):
            ChromeSettings.shared.remember(PageSetup(paper: choice.paper, size: choice.size))
            model.addPage(at: index, paper: choice.paper, size: choice.size)
        case .change:
            // The same paper stays the way the page was turned.
            let new = choice.paper, old = model.page.paper
            model.setPaper(Paper(color: new.color, template: new.template,
                                 quarterTurns: new.template.kind == old.template.kind ? old.quarterTurns : 0))
        }
        dismiss()
    }
}

private struct TemplateGroupButton: View {
    /// Nil stands for all of them.
    let group: TemplateGallery.Group?
    let isChosen: Bool
    let choose: @MainActor (TemplateGallery.Group?) -> Void

    nonisolated init(group: TemplateGallery.Group?, isChosen: Bool,
                     choose: @escaping @MainActor (TemplateGallery.Group?) -> Void) {
        self.group = group
        self.isChosen = isChosen
        self.choose = choose
    }

    var body: some View {
        Button { choose(group) } label: {
            Text(group?.rawValue ?? "All")
                .foregroundStyle(isChosen ? ChromeColor.accent : ChromeColor.ink)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(isChosen ? ChromeColor.accent.opacity(0.15) : Color.primary.opacity(0.06), in: .capsule)
                .contentShape(.capsule)
                .motion(Motion.quick, value: isChosen)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

private struct TemplateSection: View {
    static let columns = [GridItem(.adaptive(minimum: 104, maximum: 150), spacing: 16, alignment: .top)]

    let group: TemplateGallery.Group
    let choice: TemplateChoice
    let pageSize: CGSize
    let choose: @MainActor (PaperTemplate.Kind) -> Void

    nonisolated init(group: TemplateGallery.Group, choice: TemplateChoice, pageSize: CGSize,
                     choose: @escaping @MainActor (PaperTemplate.Kind) -> Void) {
        self.group = group
        self.choice = choice
        self.pageSize = pageSize
        self.choose = choose
    }

    var body: some View {
        let shown = choice, size = pageSize, choose = choose
        VStack(alignment: .leading, spacing: 10) {
            Text(group.rawValue).font(.headline)
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 16) {
                ForEach(TemplateGallery.entries(in: group)) { @Sendable entry in
                    TemplateTile(kind: entry.kind, name: entry.name, choice: shown, pageSize: size, choose: choose)
                }
            }
        }
    }
}

private struct TemplateTile: View {
    let kind: PaperTemplate.Kind
    let name: String
    let choice: TemplateChoice
    let pageSize: CGSize
    let choose: @MainActor (PaperTemplate.Kind) -> Void

    nonisolated init(kind: PaperTemplate.Kind, name: String, choice: TemplateChoice, pageSize: CGSize,
                     choose: @escaping @MainActor (PaperTemplate.Kind) -> Void) {
        self.kind = kind
        self.name = name
        self.choice = choice
        self.pageSize = pageSize
        self.choose = choose
    }

    var body: some View {
        let isChosen = choice.kind == kind
        Button { choose(kind) } label: {
            VStack(spacing: 6) {
                PaperPreview(paper: choice.paper(kind), size: pageSize)
                    .frame(height: 140)
                    .padding(4)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(ChromeColor.accent, lineWidth: 3)
                            .opacity(isChosen ? 1 : 0)
                            .motion(Motion.quick, value: isChosen)
                    }
                Text(name).font(.caption).foregroundStyle(isChosen ? ChromeColor.ink : ChromeColor.quiet)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

enum TemplateFile {
    /// Nil when the file is neither a readable PDF nor a picture. Runs off the main thread.
    static func read(_ url: URL) async -> (PageAsset, CGSize, isDark: Bool, hasMorePages: Bool)? {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? FileAccess.reading(url, { try Data(contentsOf: $0) }) else { return nil }
        let isPDF = data.prefix(1024).range(of: Data("%PDF-".utf8)) != nil
        let asset = PageAsset(kind: isPDF ? .pdf : .image, data: data)
        guard let size = BackdropRenderer.naturalSize(of: asset) else { return nil }
        return (asset, size, BackdropRenderer.isDark(asset), ImageImport.leavesOutPages(asset))
    }
}

private struct TemplateSizeOptions: View {
    @Binding var choice: TemplateChoice

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Size")
                Spacer()
                Picker("Size", selection: $choice.format) {
                    Text("Same as this page").tag(TemplateChoice.Format.current)
                    ForEach(PageSize.presets) { @Sendable size in
                        Text(size.name).tag(TemplateChoice.Format.preset(size.name))
                    }
                    Text("Custom").tag(TemplateChoice.Format.custom)
                }
                .pickerStyle(.menu)
            }
            if choice.format == .custom {
                HStack(spacing: 8) {
                    SizeField(title: "Width", millimetres: $choice.width, edited: turnToFit)
                    Text("×")
                    SizeField(title: "Height", millimetres: $choice.height, edited: turnToFit)
                    Text("mm")
                }
                Text("Each side can be 36 to 1058 mm long.").font(.footnote).foregroundStyle(ChromeColor.quiet)
            }
            Picker("Orientation", selection: $choice.isLandscape) {
                Text("Portrait").tag(false)
                Text("Landscape").tag(true)
            }
            .pickerStyle(.segmented)
        }
        .frame(maxWidth: 420)
    }

    /// What was typed as the width stays the width.
    private func turnToFit() { choice.isLandscape = choice.width > choice.height }
}

/// Takes over every valid number while it is typed, because the number pad has no return key.
private struct SizeField: View {
    let title: String
    @Binding var millimetres: Double
    let edited: () -> Void
    @State private var text: String

    init(title: String, millimetres: Binding<Double>, edited: @escaping () -> Void) {
        self.title = title
        self.edited = edited
        _millimetres = millimetres
        _text = State(initialValue: Self.text(for: millimetres.wrappedValue))
    }

    private static func text(for value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)).grouping(.never))
    }

    private var typed: Double? { try? Double(text, format: .number) }

    var body: some View {
        TextField(title, text: $text)
            .textFieldStyle(.roundedBorder)
            .keyboardType(.decimalPad)
            .accessibilityLabel(title)
            .onChange(of: text) { _, new in
                guard let value = try? Double(new, format: .number), value > 0,
                      Self.text(for: value) != Self.text(for: millimetres) else { return }
                millimetres = value
                edited()
            }
            // An imported file brings its own size.
            .onChange(of: millimetres) { _, new in if typed != new { text = Self.text(for: new) } }
    }
}

private struct TemplateColorOptions: View {
    private static let lines: [InkColor] = [
        InkColor(red: 0.62, green: 0.74, blue: 0.88), InkColor(red: 0.65, green: 0.65, blue: 0.68),
        InkColor(red: 0.90, green: 0.62, blue: 0.62), InkColor(red: 0.60, green: 0.80, blue: 0.66),
    ]

    @Binding var choice: TemplateChoice
    @State private var paper = Color.white
    @State private var line = Color.gray

    init(choice: Binding<TemplateChoice>) {
        _choice = choice
        let now = choice.wrappedValue
        _paper = State(initialValue: (now.background ?? now.color.color).chromeColor)
        if let lineColor = now.lineColor { _line = State(initialValue: lineColor.chromeColor) }
    }

    var body: some View {
        let now = choice
        let choosePaper: @MainActor (PaperColor) -> Void = {
            choice.color = $0
            choice.background = nil
        }
        let chooseLine: @MainActor (InkColor) -> Void = { choice.lineColor = $0 }
        VStack(alignment: .leading, spacing: 8) {
            Text("Paper colour").font(.headline)
            HStack(spacing: 4) {
                ForEach(PaperColor.allCases, id: \.self) { @Sendable color in
                    PaperColorButton(color: color, isChosen: now.background == nil && now.color == color,
                                     choose: choosePaper)
                }
                // Set directly, so that choosing the same colour again counts too.
                custom("Own paper colour", Binding(get: { paper }, set: {
                    paper = $0
                    choice.background = InkColor(chrome: $0)
                }), isOn: choice.background != nil)
            }
            Text("Line colour").font(.headline)
            HStack(spacing: 4) {
                Button { choice.lineColor = nil } label: {
                    Text("Automatic")
                        .foregroundStyle(choice.lineColor == nil ? ChromeColor.accent : ChromeColor.ink)
                        .frame(minHeight: 44)
                        .padding(.trailing, 8)
                        .contentShape(.rect)
                }
                .accessibilityAddTraits(choice.lineColor == nil ? .isSelected : [])
                ForEach(TemplateColorOptions.lines, id: \.self) { @Sendable color in
                    LineColorButton(color: color, isChosen: now.lineColor == color, choose: chooseLine)
                }
                custom("Own line colour", Binding(get: { line }, set: {
                    line = $0
                    choice.lineColor = InkColor(chrome: $0)
                }), isOn: isOwnLine)
            }
        }
        .buttonStyle(.plain)
    }

    private var isOwnLine: Bool {
        guard let color = choice.lineColor else { return false }
        return !TemplateColorOptions.lines.contains(color)
    }

    private func custom(_ title: String, _ color: Binding<Color>, isOn: Bool) -> some View {
        ColorPicker(title, selection: color, supportsOpacity: false)
            .labelsHidden()
            .frame(width: 44, height: 44)
            .overlay { if isOn { Circle().strokeBorder(ChromeColor.accent, lineWidth: 2.5).allowsHitTesting(false) } }
    }
}

private struct PaperColorButton: View {
    let color: PaperColor
    let isChosen: Bool
    let choose: @MainActor (PaperColor) -> Void

    nonisolated init(color: PaperColor, isChosen: Bool, choose: @escaping @MainActor (PaperColor) -> Void) {
        self.color = color
        self.isChosen = isChosen
        self.choose = choose
    }

    var body: some View {
        Button { choose(color) } label: { ColorSwatch(color: color.color, isOn: isChosen) }
            .accessibilityLabel(name)
            .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var name: String {
        switch color {
        case .white: "White"
        case .cream: "Cream"
        case .dark: "Dark"
        }
    }
}

private struct LineColorButton: View {
    let color: InkColor
    let isChosen: Bool
    let choose: @MainActor (InkColor) -> Void

    nonisolated init(color: InkColor, isChosen: Bool, choose: @escaping @MainActor (InkColor) -> Void) {
        self.color = color
        self.isChosen = isChosen
        self.choose = choose
    }

    var body: some View {
        Button { choose(color) } label: { ColorSwatch(color: color, isOn: isChosen) }
            .accessibilityLabel(color.chromeName)
            .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
