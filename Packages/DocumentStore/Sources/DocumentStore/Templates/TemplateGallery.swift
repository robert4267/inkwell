import CoreContracts
import CoreGraphics

/// What the template picker shows.
public enum TemplateGallery {
    public enum Group: String, Sendable, CaseIterable, Identifiable {
        case basic = "Basic"
        case writing = "Writing"
        case planner = "Planners"
        case music = "Music"

        public var id: String { rawValue }
    }

    public struct Entry: Identifiable, Hashable, Sendable {
        public let kind: PaperTemplate.Kind
        public let name: String
        public let group: Group

        public var id: PaperTemplate.Kind { kind }
    }

    /// In display order. Imported paper is not listed, because it needs a file.
    public static let entries = [
        Entry(kind: .blank, name: "Blank", group: .basic),
        Entry(kind: .dotted, name: "Dotted", group: .basic),
        Entry(kind: .squared, name: "Squared", group: .basic),
        Entry(kind: .ruledNarrow, name: "Ruled Narrow", group: .basic),
        Entry(kind: .ruledWide, name: "Ruled Wide", group: .basic),
        Entry(kind: .cornell, name: "Cornell", group: .writing),
        Entry(kind: .dailyPlanner, name: "Daily Planner", group: .planner),
        Entry(kind: .weeklyPlanner, name: "Weekly Planner", group: .planner),
        Entry(kind: .monthlyPlanner, name: "Monthly Planner", group: .planner),
        Entry(kind: .music, name: "Music", group: .music),
    ]

    public static func entries(in group: Group) -> [Entry] { entries.filter { $0.group == group } }

    /// Draws `paper` with the proportions of `pageSize`, `pixelWidth` pixels wide. The page is laid
    /// out smaller than it is, so that lines stay apart in a thumbnail. Runs off the main thread.
    public static func preview(of paper: Paper, pageSize: CGSize,
                               pixelWidth: Int) async -> CGImage? {
        guard pixelWidth > 0, pageSize.width > 0, pageSize.height > 0 else { return nil }
        let shrink = min(1, 300 / min(pageSize.width, pageSize.height))
        let size = CGSize(width: pageSize.width * shrink, height: pageSize.height * shrink)
        let scale = CGFloat(pixelWidth) / size.width
        let pixelHeight = max(1, Int((size.height * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(pixelHeight))
        context.scaleBy(x: scale, y: -scale)
        let all = CGRect(origin: .zero, size: size)
        context.setFillColor(paper.background.cgColor)
        context.fill(all.insetBy(dx: -1, dy: -1))
        BackdropRenderer().draw(PageDocument(size: size, paper: paper), hiding: [], in: all,
                                scale: scale, context: context)
        return context.makeImage()
    }
}
