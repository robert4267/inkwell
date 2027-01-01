import CoreContracts
import SwiftUI

/// Covers the canvas while an image is cropped. Shows the image upright and as large as fits.
struct CropLayer: View {
    let model: EditorModel

    var body: some View {
        if let id = model.media.cropping, let item = model.item(id), case .image(let image) = item.content {
            CropEditor(item: item, image: image, paper: model.page.paper) { crop in
                model.media.cropping = nil
                guard let crop else { return }
                model.replace(item.with(content: .image(ImageItem(asset: image.asset, crop: crop))))
            }
            .id(id)
            .transition(.quietFade)
        }
    }
}

struct CropEditor: View {
    let item: PageItem
    let image: ImageItem
    let paper: Paper
    /// Nil when cancelled.
    let finish: @MainActor ([CGPoint]?) -> Void

    var body: some View {
        // Copies, because SwiftUI may run the closure on another thread.
        let item = item, image = image, paper = paper, finish = finish
        GeometryReader { @Sendable space in
            SizedCropBoard(item: item, image: image, paper: paper, size: space.size, finish: finish)
        }
    }
}

/// Carries the size to the board, which keeps the state.
private struct SizedCropBoard: View {
    let item: PageItem
    let image: ImageItem
    let paper: Paper
    let size: CGSize
    let finish: @MainActor ([CGPoint]?) -> Void

    nonisolated init(item: PageItem, image: ImageItem, paper: Paper, size: CGSize,
                     finish: @escaping @MainActor ([CGPoint]?) -> Void) {
        self.item = item
        self.image = image
        self.paper = paper
        self.size = size
        self.finish = finish
    }

    var body: some View { CropBoard(item: item, image: image, paper: paper, size: size, finish: finish) }
}

private struct CropBoard: View {
    enum Mode { case rectangle, freehand }

    let item: PageItem
    let image: ImageItem
    let paper: Paper
    let size: CGSize
    let finish: @MainActor ([CGPoint]?) -> Void

    @State private var mode: Mode
    /// 0...1 across the image.
    @State private var box: CGRect
    @State private var loop: [CGPoint]
    @State private var grabbed: (box: CGRect, corner: Int?)?
    @State private var isDrawing = false

    private static let whole = CGRect(x: 0, y: 0, width: 1, height: 1)

    init(item: PageItem, image: ImageItem, paper: Paper, size: CGSize, finish: @escaping @MainActor ([CGPoint]?) -> Void) {
        self.item = item
        self.image = image
        self.paper = paper
        self.size = size
        self.finish = finish
        let bounds = CropMath.bounds(of: image.crop)
        let isBox = bounds.map { image.crop == CropMath.corners(of: $0) } ?? true
        _mode = State(initialValue: isBox ? .rectangle : .freehand)
        _box = State(initialValue: bounds ?? Self.whole)
        _loop = State(initialValue: isBox ? [] : image.crop)
    }

    var body: some View {
        let area = CGRect(origin: .zero, size: size)
            .inset(by: UIEdgeInsets(top: MenuPlacement.cropBarTop + 76, left: 32, bottom: 48, right: 32))
        let place = CropMath.fit(item.frame.size, in: area)
        ZStack {
            Color.black.opacity(0.78)
            CropPicture(item: item, asset: image.asset, place: place, paper: paper)
                .allowsHitTesting(false)
            shade(place)
            if mode == .rectangle { knobs(place) }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { drag($0, in: place) }
            .onEnded { _ in
                grabbed = nil
                isDrawing = false
            })
        .overlay(alignment: .top) { bar.padding(.top, MenuPlacement.cropBarTop) }
    }

    private var bar: some View {
        HStack(spacing: 4) {
            Button { finish(nil) } label: { MediaTextLabel(text: "Cancel") }
            Picker("Crop shape", selection: $mode) {
                Text("Rectangle").tag(Mode.rectangle)
                Text("Freehand").tag(Mode.freehand)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 190)
            Button {
                box = Self.whole
                loop = []
            } label: {
                MediaIcon(symbol: "arrow.counterclockwise")
            }
            .accessibilityLabel("Reset")
            Button { finish(result) } label: { MediaTextLabel(text: "Done", isOn: true) }
        }
        .buttonStyle(.plain)
        .padding(4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 8)
    }

    private static func area(of loop: [CGPoint]) -> CGFloat {
        let next = loop.dropFirst() + loop.prefix(1)
        return abs(zip(loop, next).reduce(CGFloat(0)) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }) / 2
    }

    private var result: [CGPoint] {
        switch mode {
        case .rectangle: return CropMath.crop(for: box)
        case .freehand:
            // Nothing drawn, or a line that encloses nothing, leaves the rectangle.
            guard let bounds = CropMath.bounds(of: loop), bounds.width > 0.02, bounds.height > 0.02,
                  Self.area(of: loop) > 0.001 else { return CropMath.crop(for: box) }
            return loop
        }
    }

    private func outline(_ place: CGRect) -> Path {
        let points = mode == .rectangle ? CropMath.corners(of: box) : loop
        var path = Path()
        path.addLines(points.map { CropMath.place($0, in: place) })
        if !isDrawing { path.closeSubpath() }
        return path
    }

    /// Darkens what is cut away.
    private func shade(_ place: CGRect) -> some View {
        let outline = self.outline(place)
        return ZStack {
            if mode == .rectangle || (loop.count >= 3 && !isDrawing) {
                Path { path in
                    path.addRect(place)
                    path.addPath(outline)
                }
                .fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
            }
            outline.stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .allowsHitTesting(false)
    }

    private func knobs(_ place: CGRect) -> some View {
        let corners = CropMath.corners(of: box).map { CropMath.place($0, in: place) }
        return ForEach(0..<4, id: \.self) { @Sendable corner in
            Circle()
                .fill(.white)
                .frame(width: 16, height: 16)
                .shadow(radius: 2)
                .position(corners[corner])
        }
        .allowsHitTesting(false)
    }

    private func drag(_ value: DragGesture.Value, in place: CGRect) {
        guard place.width > 0, place.height > 0 else { return }
        if mode == .freehand {
            if !isDrawing {
                isDrawing = true
                loop = [CropMath.unit(value.startLocation, in: place)]
            }
            let next = CropMath.unit(value.location, in: place)
            guard let last = loop.last,
                  hypot((next.x - last.x) * place.width, (next.y - last.y) * place.height) >= 3 else { return }
            loop.append(next)
            return
        }
        guard let start = grabbed ?? grab(at: value.startLocation, in: place) else { return }
        grabbed = start
        box = CropMath.moved(start.box, corner: start.corner, by: CGVector(
            dx: value.translation.width / place.width, dy: value.translation.height / place.height))
    }

    private func grab(at point: CGPoint, in place: CGRect) -> (box: CGRect, corner: Int?)? {
        let corners = CropMath.corners(of: box).map { CropMath.place($0, in: place) }
        func gap(_ i: Int) -> CGFloat { hypot(corners[i].x - point.x, corners[i].y - point.y) }
        if let nearest = corners.indices.min(by: { gap($0) < gap($1) }), gap(nearest) <= 30 { return (box, nearest) }
        return CropMath.place(box, in: place).contains(point) ? (box, nil) : nil
    }
}

/// The whole image, drawn the same way as on the page.
private struct CropPicture: UIViewRepresentable {
    let item: PageItem
    let asset: PageAsset
    let place: CGRect
    let paper: Paper

    func makeUIView(context: Context) -> PictureBoard { PictureBoard(frame: .zero) }

    func updateUIView(_ view: PictureBoard, context: Context) {
        let whole = PageItem(id: item.id, frame: place, content: .image(ImageItem(asset: asset)))
        view.show(ItemPicture(items: [whole], paper: paper), camera: .identity)
    }
}

/// Holds one picture at a fixed place.
final class PictureBoard: UIView {
    private let view = ItemPictureView(frame: .zero)
    private var content: (picture: ItemPicture, camera: PageTransform)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        addSubview(view)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    func show(_ picture: ItemPicture, camera: PageTransform) {
        content = (picture, camera)
        refresh()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        refresh()
    }

    private func refresh() {
        guard let content, !bounds.isEmpty else { return }
        view.show(content.picture, camera: content.camera, canvas: bounds)
    }
}
