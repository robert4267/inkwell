import CoreContracts
import SwiftUI

/// Contents of the option pill for text, elements, shapes, image, sticky note and laser.
struct MediaOptions: View {
    let model: EditorModel

    var body: some View {
        HStack(spacing: 0) { controls }
            .frame(height: 44)
    }

    @ViewBuilder
    private var controls: some View {
        switch model.tools.kind {
        case .text: TextOptions(model: model)
        case .elements: ElementOptions(model: model)
        case .shapes:
            if model.media.draft == nil { ShapeOptions(model: model) } else { TextOptions(model: model) }
        case .image: ImageOptions(model: model)
        case .stickyNote:
            NoteOptions(model: model)
            if model.media.draft != nil {
                MediaDivider()
                TextOptions(model: model)
            }
        case .laser: LaserOptions(model: model)
        case .lasso, .pen, .eraser: EmptyView()
        }
    }
}

// MARK: - Shapes

private struct ShapeOptions: View {
    let model: EditorModel
    private static let widths: [CGFloat] = [0.75, 1.5, 2.5, 4, 6]

    /// Shows the look of the selected shape, else what the next one gets.
    private var look: ShapeSettings {
        guard let item = model.singleItem, case .shape(let shape) = item.content else { return model.tools.shape }
        return ShapeSettings(kind: model.tools.shape.kind, color: shape.color, width: shape.width,
                             pattern: shape.pattern, fill: shape.fill)
    }

    /// Lines and arrows cannot be filled.
    private var hasNoInside: Bool {
        if let item = model.singleItem, case .shape(let shape) = item.content { return shape.isConnector }
        return ShapeItem(kind: model.tools.shape.kind).isConnector
    }

    /// Resizing a shape changes its line as well, to something between the choices.
    private func nearestWidth(to width: CGFloat) -> CGFloat {
        Self.widths.min { abs($0 - width) < abs($1 - width) } ?? width
    }

    var body: some View {
        let look = self.look
        // Copies, because SwiftUI may run the closure on another thread.
        let model = model, current = look.kind
        ForEach(ShapeItem.Kind.allCases, id: \.self) { @Sendable kind in
            ShapeKindButton(model: model, kind: kind, isOn: kind == current)
        }
        MediaDivider()
        MediaColorButton(label: "Line colour", color: look.color, isInk: true) { color in
            if let color { model.changeShapes { $0.color = color } }
        }
        lineMenu(look)
        MediaColorButton(label: "Fill", color: look.fill, allowsNone: true) { color in
            model.changeShapes { $0.fill = color }
        }
        .disabled(hasNoInside)
        .opacity(hasNoInside ? 0.35 : 1)
    }

    private func lineMenu(_ look: ShapeSettings) -> some View {
        Menu {
            Picker("Thickness", selection: Binding(
                get: { nearestWidth(to: look.width) }, set: { width in model.changeShapes { $0.width = width } })) {
                    ForEach(Self.widths, id: \.self) { @Sendable width in
                        Text("\(Double(width).formatted()) pt").tag(width)
                    }
                }
            Picker("Line", selection: Binding(
                get: { look.pattern }, set: { pattern in model.changeShapes { $0.pattern = pattern } })) {
                    ForEach(StrokePattern.allCases, id: \.self) { @Sendable in Text($0.mediaName).tag($0) }
                }
        } label: {
            MediaIcon(symbol: "lineweight")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Line thickness and dashes")
    }
}

private struct ShapeKindButton: View {
    let model: EditorModel
    let kind: ShapeItem.Kind
    let isOn: Bool

    nonisolated init(model: EditorModel, kind: ShapeItem.Kind, isOn: Bool) {
        self.model = model
        self.kind = kind
        self.isOn = isOn
    }

    var body: some View {
        MediaButton(label: kind.name, symbol: kind.symbol, isOn: isOn) {
            var settings = model.tools.shape
            settings.kind = kind
            model.send(.setShape(settings))
        }
    }
}

// MARK: - Images

private struct ImageOptions: View {
    let model: EditorModel
    @State private var picksPhotos = false
    @State private var picksFiles = false
    @State private var takesPhoto = false
    /// Where the photo goes that is being taken.
    @State private var photo: PictureImport?

    var body: some View {
        MediaButton(label: "Photos", symbol: "photo.on.rectangle") { picksPhotos = true }
            .modifier(PictureSources(picksPhotos: $picksPhotos, picksFiles: $picksFiles,
                                     begin: {
                                         let pictures = PictureImport(into: model)
                                         return PictureReceiver(add: { pictures.add($0) }, finish: { pictures.finish() })
                                     }))
        MediaButton(label: "Files", symbol: "folder") { picksFiles = true }
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            MediaButton(label: "Take photo", symbol: "camera") {
                guard !CameraAccess.isRefused else {
                    model.media.problem = MediaSession.noCamera
                    return
                }
                photo = PictureImport(into: model)
                takesPhoto = true
            }
                .fullScreenCover(isPresented: $takesPhoto) {
                    CameraPicker { taken in
                        takesPhoto = false
                        guard let taken else {
                            // The answer may have been given only now, to the question of the system.
                            if CameraAccess.isRefused { model.media.problem = MediaSession.noCamera }
                            return
                        }
                        let place = photo ?? PictureImport(into: model)
                        Task { place.add(await ImageImport.prepare(taken)) }
                    }
                    .ignoresSafeArea()
                }
        }
        MediaPasteButton(model: model)
        MediaDivider()
        MediaButton(label: "Crop", symbol: "crop") { model.media.cropping = image }
            .disabled(image == nil)
            .opacity(image == nil ? 0.35 : 1)
    }

    private var image: ItemID? {
        guard let item = model.singleItem, case .image = item.content else { return nil }
        return item.id
    }
}

struct MediaPasteButton: View {
    let model: EditorModel

    var body: some View {
        // The system button needs no permission question.
        Group {
            if model.canPaste {
                // Copied inside Inkwell, which the system button does not know.
                Button("Paste", systemImage: "doc.on.clipboard") { model.pasteNewest() }
                    .buttonStyle(.borderedProminent)
            } else {
                PasteButton(supportedContentTypes: MediaTransfer.types) { providers in
                    MediaTransfer.insert(providers, into: model)
                }
            }
        }
        .labelStyle(.iconOnly)
        .controlSize(.large)
        .buttonBorderShape(.capsule)
        .tint(Color(uiColor: .mediaAccent))
        .frame(minWidth: 44, minHeight: 44)
        .padding(.horizontal, 4)
    }
}

// MARK: - Sticky notes

private struct NoteOptions: View {
    let model: EditorModel

    private static let colors: [InkColor] = [
        InkColor(red: 1, green: 0.91, blue: 0.54), InkColor(red: 1, green: 0.79, blue: 0.84),
        InkColor(red: 0.78, green: 0.93, blue: 0.79), InkColor(red: 0.81, green: 0.89, blue: 1),
        InkColor(red: 0.89, green: 0.83, blue: 0.97),
    ]

    var body: some View {
        MediaColorRow(colors: Self.colors, current: current, name: "Note colour") { model.setNoteColor($0) }
    }

    private var current: InkColor {
        if let item = model.media.draft ?? model.singleItem, case .stickyNote(let note) = item.content { return note.color }
        return model.tools.noteColor
    }
}

// MARK: - Laser

private struct LaserOptions: View {
    let model: EditorModel

    private static let colors: [InkColor] = [
        InkColor(red: 1, green: 0.2, blue: 0.2), InkColor(red: 0.2, green: 0.6, blue: 1),
        InkColor(red: 0.2, green: 0.8, blue: 0.4),
    ]

    var body: some View {
        modeButton("Dot", .dot)
        modeButton("Line", .line)
        MediaDivider()
        MediaColorRow(colors: Self.colors, current: model.tools.laser.color) { color in
            var settings = model.tools.laser
            settings.color = color
            model.send(.setLaser(settings))
        }
    }

    private func modeButton(_ name: String, _ mode: LaserSettings.Mode) -> some View {
        let isOn = model.tools.laser.mode == mode
        return Button {
            var settings = model.tools.laser
            settings.mode = mode
            model.send(.setLaser(settings))
        } label: {
            MediaTextLabel(text: name, isOn: isOn)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
