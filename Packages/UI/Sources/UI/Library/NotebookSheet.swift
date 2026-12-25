import CoreContracts
import DocumentStore
import SwiftUI

/// Cover, name, size and paper of a new notebook.
struct NotebookSheet: View {
    let state: LibraryState
    @State private var name = ""
    @State private var hasCover = true
    @State private var cover = CoverDesign()
    @State private var paper: TemplateChoice
    @Environment(\.dismiss) private var dismiss
    /// A second quick tap must not make a second notebook.
    @State private var isDone = false

    init(state: LibraryState) {
        self.state = state
        let page = EditorDocument.firstPage
        var choice = TemplateChoice(paper: page.paper, size: page.size)
        choice.format = .preset(PageSize.a4.name)
        _paper = State(initialValue: choice)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: 28) {
                            previews.frame(width: 260)
                            details.frame(minWidth: 260, idealWidth: 260, maxWidth: .infinity)
                        }
                        VStack(alignment: .leading, spacing: 20) {
                            previews.frame(maxWidth: 260)
                            details
                        }
                    }
                    if hasCover {
                        CoverChoices(cover: $cover).transition(.opacity)
                    }
                    PaperChoices(choice: $paper)
                }
                .padding(20)
                .motion(Motion.standard, value: hasCover)
            }
            .navigationTitle("New notebook")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Create", action: create) }
            }
        }
        .tint(ChromeColor.accent)
    }

    private var previews: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(spacing: 8) {
                ZStack {
                    if hasCover {
                        CoverPicture(design: cover)
                    } else {
                        PaperPreview(paper: paper.paper, size: paper.size)
                    }
                }
                Text(hasCover ? "Cover" : "No cover").font(.footnote).foregroundStyle(ChromeColor.quiet)
            }
            VStack(spacing: 8) {
                PaperPreview(paper: paper.paper, size: paper.size)
                Text("Paper").font(.footnote).foregroundStyle(ChromeColor.quiet)
            }
        }
        .accessibilityHidden(true)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            NameField(name: $name, prompt: "Untitled notebook")
            HStack {
                Text("Size")
                Spacer()
                Menu {
                    Picker("Size", selection: $paper.format) {
                        ForEach(PageSize.presets) { Text($0.name).tag(TemplateChoice.Format.preset($0.name)) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(sizeName)
                        Image(systemName: "chevron.up.chevron.down").font(.footnote)
                    }
                    .foregroundStyle(ChromeColor.accent)
                    .padding(.horizontal, 8)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
                }
                .accessibilityLabel("Size, \(sizeName)")
            }
            Picker("Orientation", selection: $paper.isLandscape) {
                Text("Portrait").tag(false)
                Text("Landscape").tag(true)
            }
            .pickerStyle(.segmented)
            Toggle("Cover", isOn: $hasCover).frame(minHeight: 44)
        }
    }

    private var sizeName: String {
        if case .preset(let name) = paper.format { name } else { "" }
    }

    private func create() {
        guard !isDone else { return }
        isDone = true
        state.createNotebook(title: name, cover: hasCover ? cover : nil,
                             page: PageDocument(size: paper.size, paper: paper.paper))
        dismiss()
    }
}

/// Another cover for a notebook, or none.
struct CoverSheet: View {
    let state: LibraryState
    let id: NotebookID
    @State private var hasCover: Bool
    @State private var cover: CoverDesign
    @Environment(\.dismiss) private var dismiss

    init(state: LibraryState, id: NotebookID) {
        self.state = state
        self.id = id
        let now = state.library.notebook(id)?.cover
        _hasCover = State(initialValue: now != nil)
        _cover = State(initialValue: now ?? CoverDesign())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    CoverPicture(design: cover)
                        .opacity(hasCover ? 1 : 0.25)
                        .frame(width: 130)
                        .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Cover", isOn: $hasCover).frame(minHeight: 44)
                        if !hasCover {
                            Text("Without a cover the first page is shown, unless the notebook is locked.")
                                .font(.footnote)
                                .foregroundStyle(ChromeColor.quiet)
                        }
                    }
                    if hasCover { CoverChoices(cover: $cover).transition(.opacity) }
                }
                .padding(20)
                .motion(Motion.standard, value: hasCover)
            }
            .navigationTitle("Cover")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        state.library.change(id) { $0.cover = hasCover ? cover : nil }
                        dismiss()
                    }
                }
            }
        }
        .tint(ChromeColor.accent)
    }
}

/// The name of something new.
struct NameField: View {
    @Binding var name: String
    let prompt: String
    var submit: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Name").fontWeight(.semibold).accessibilityHidden(true)
            TextField("Name", text: $name, prompt: Text(prompt))
                .submitLabel(.done)
                .onSubmit(submit)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 10))
        }
    }
}

/// A frame around the chosen one in a strip of pictures with names.
struct StripTile<Picture: View>: View {
    let name: String
    let isOn: Bool
    let choose: () -> Void
    @ViewBuilder let picture: Picture

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 4) {
                picture
                    .frame(width: 76)
                    .padding(5)
                    .overlay {
                        RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(ChromeColor.accent, lineWidth: 3)
                            .opacity(isOn ? 1 : 0)
                            .motion(Motion.quick, value: isOn)
                    }
                Text(name)
                    .font(.caption)
                    .foregroundStyle(isOn ? ChromeColor.ink : ChromeColor.quiet)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .frame(width: 90)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .contentShape(.rect)
        }
        .buttonStyle(ChromeButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, choose)
    }
}

/// Colour dots of 44 pt that wrap to the width there is.
struct DotGrid<Value: Hashable>: View {
    let values: [Value]
    let chosen: Value
    let color: (Value) -> UInt32
    let name: (Value) -> String
    let choose: (Value) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44, maximum: 52), spacing: 2)], alignment: .leading, spacing: 2) {
            ForEach(values, id: \.self) { value in
                Button { choose(value) } label: {
                    Circle()
                        .fill(Color(cgColor: .library(color(value))))
                        .overlay { Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 1) }
                        .frame(width: 30, height: 30)
                        .padding(4)
                        .overlay {
                            Circle()
                                .strokeBorder(ChromeColor.accent, lineWidth: 2.5)
                                .opacity(value == chosen ? 1 : 0)
                                .motion(Motion.quick, value: value == chosen)
                        }
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(ChromeButtonStyle())
                .accessibilityLabel(name(value))
                .accessibilityAddTraits(value == chosen ? .isSelected : [])
            }
        }
    }
}

private struct CoverChoices: View {
    @Binding var cover: CoverDesign

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Colour and pattern").font(.headline)
            DotGrid(values: CoverDesign.Tint.allCases, chosen: cover.tint, color: { $0.shades.base },
                    name: { $0.name }, choose: { cover.tint = $0 })
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 6) {
                        ForEach(CoverDesign.Style.allCases, id: \.self) { style in
                            StripTile(name: style.name, isOn: cover.style == style, choose: { cover.style = style }) {
                                CoverPicture(design: CoverDesign(style: style, tint: cover.tint))
                            }
                        }
                    }
                }
                .frame(height: 166)
                .onAppear { scroll.scrollTo(cover.style, anchor: .center) }
            }
        }
    }
}

private struct PaperChoices: View {
    @Binding var choice: TemplateChoice

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Paper").font(.headline)
                HStack(spacing: 4) {
                    ForEach(PaperColor.allCases, id: \.self) { color in
                        Button { choice.color = color } label: {
                            ColorSwatch(color: color.color, isOn: choice.color == color)
                        }
                        .buttonStyle(ChromeButtonStyle())
                        .accessibilityLabel(name(color))
                        .accessibilityAddTraits(choice.color == color ? .isSelected : [])
                    }
                }
            }
            ForEach(TemplateGallery.Group.allCases) { group in strip(group) }
        }
    }

    private func strip(_ group: TemplateGallery.Group) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(group.rawValue).font(.subheadline.weight(.semibold))
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 6) {
                    ForEach(TemplateGallery.entries(in: group)) { entry in
                        StripTile(name: entry.name, isOn: choice.kind == entry.kind,
                                  choose: { choice.kind = entry.kind }) {
                            PaperPreview(paper: choice.paper(entry.kind), size: choice.size)
                        }
                    }
                }
            }
            .frame(height: choice.isLandscape ? 116 : 170)
        }
    }

    private func name(_ color: PaperColor) -> String {
        switch color {
        case .white: "White paper"
        case .cream: "Cream paper"
        case .dark: "Dark paper"
        }
    }
}
