import CoreContracts
import DocumentStore
import InkEngine
import SwiftUI
import UIKit

/// Covers and folders as pictures, each drawn once.
@MainActor
enum LibraryArt {
    private final class Key: NSObject {
        let value: AnyHashable
        init(_ value: AnyHashable) { self.value = value }
        override var hash: Int { value.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? Key)?.value == value }
    }

    private static let cache: NSCache<Key, UIImage> = {
        let cache = NSCache<Key, UIImage>()
        cache.countLimit = 60
        return cache
    }()

    static func picture(of cover: CoverDesign) -> UIImage {
        picture(for: Key(cover), sheet: CoverPainter.sheet, isOpaque: true) { CoverPainter.draw(cover, in: $0) }
    }

    static func picture(of folder: FolderLook) -> UIImage {
        picture(for: Key(folder), sheet: FolderPainter.sheet, isOpaque: false) { FolderPainter.draw(folder, in: $0) }
    }

    /// 400 pixels wide, enough for the largest place these are shown at.
    private static func picture(for key: Key, sheet: CGSize, isOpaque: Bool, draw: (CGContext) -> Void) -> UIImage {
        if let known = cache.object(forKey: key) { return known }
        let scale = 400 / sheet.width
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = isOpaque
        let size = CGSize(width: 400, height: sheet.height * scale)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { drawing in
            drawing.cgContext.scaleBy(x: scale, y: scale)
            draw(drawing.cgContext)
        }
        cache.setObject(image, forKey: key)
        return image
    }
}

/// Pictures of first pages, for notebooks without a cover.
@MainActor
final class FirstPages {
    static let shared = FirstPages()
    private static let pixels = 440

    private let thumbnailer = InkThumbnailer(shaper: StrokeShaper(), backdrop: BackdropRenderer())
    private var pictures: [NotebookID: (edited: Date, made: Date, image: UIImage)] = [:]

    /// The last picture made, which may be out of date.
    func known(_ id: NotebookID) -> UIImage? { pictures[id]?.image }

    /// `openPage` is the first page of a notebook that is open in this window, where pages may have moved.
    func picture(of info: NotebookInfo, openPage: PageID?, from store: any LibraryStoring) async -> UIImage? {
        // The date of a notebook follows changes only every 30 seconds, so a picture made sooner may miss some.
        if let known = pictures[info.id], known.edited == info.edited,
           known.made.timeIntervalSince(known.edited) > 31 { return known.image }
        let made = Date()
        guard let page = await Self.firstPage(of: info.id, openPage: openPage, from: store),
              let shot = try? await thumbnailer.thumbnail(of: page, maxPixelSize: Self.pixels),
              let picture = shot.makeImage() else { return nil }
        let image = UIImage(cgImage: picture)
        if pictures.count > 80 { pictures.removeAll() }
        pictures[info.id] = (info.edited, made, image)
        return image
    }

    /// Reads the page away from the main thread.
    private nonisolated static func firstPage(of id: NotebookID, openPage: PageID?,
                                              from store: any LibraryStoring) async -> PageDocument? {
        guard let session = try? await store.open(id), let page = openPage ?? session.outline.pages.first?.id
        else { return nil }
        return try? session.page(page)
    }
}

struct CoverPicture: View {
    let design: CoverDesign

    var body: some View {
        Image(uiImage: LibraryArt.picture(of: design))
            .resizable()
            .interpolation(.high)
            .aspectRatio(CoverPainter.sheet, contentMode: .fit)
            .modifier(BookShape())
            .accessibilityHidden(true)
    }
}

struct FolderPicture: View {
    let look: FolderLook

    var body: some View {
        Image(uiImage: LibraryArt.picture(of: look))
            .resizable()
            .interpolation(.high)
            .aspectRatio(FolderPainter.sheet, contentMode: .fit)
            .accessibilityHidden(true)
    }
}

/// Rounder at the open side than at the spine, with a quiet shadow.
private struct BookShape: ViewModifier {
    private let shape = UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3,
                                               bottomTrailingRadius: 6, topTrailingRadius: 6)

    func body(content: Content) -> some View {
        content
            .clipShape(shape)
            .overlay { shape.strokeBorder(.black.opacity(0.15), lineWidth: 0.5) }
            // The shadow belongs to the plain shape, which is much cheaper to draw than one of a picture.
            .background { shape.fill(.black).shadow(color: .black.opacity(0.22), radius: 5, y: 3).padding(0.5) }
    }
}

/// The cover, or the first page when there is none. A locked notebook never shows a page.
struct NotebookPicture: View {
    private struct Request: Equatable {
        let id: NotebookID
        let edited: Date
        let showsPage: Bool
    }

    let info: NotebookInfo
    let library: LibraryModel
    /// The first page of the notebook while it is open in this window.
    let openPage: PageID?
    @State private var page: UIImage?

    init(info: NotebookInfo, library: LibraryModel, openPage: PageID? = nil) {
        self.info = info
        self.library = library
        self.openPage = openPage
        _page = State(initialValue: FirstPages.shared.known(info.id))
    }

    private var design: CoverDesign? {
        info.cover ?? (info.isLocked ? CoverDesign(style: .plain, tint: .graphite) : nil)
    }

    var body: some View {
        ZStack {
            if let design {
                CoverPicture(design: design)
            } else {
                Rectangle()
                    .fill(.white)
                    .aspectRatio(page?.size ?? PageSize.a4.portrait, contentMode: .fit)
                    .overlay { if let page { Image(uiImage: page).resizable().interpolation(.high) } }
                    .modifier(BookShape())
                    .accessibilityHidden(true)
            }
        }
        .task(id: Request(id: info.id, edited: info.edited, showsPage: design == nil)) {
            guard design == nil else { return }
            // A copy that was just made is not on disk yet.
            await library.saved()
            let picture = await FirstPages.shared.picture(of: info, openPage: openPage, from: library.store)
            if !Task.isCancelled, let picture { page = picture }
        }
    }
}

/// A folder icon drawn with lines, in the colour of the text around it.
struct FolderIcon: View {
    let icon: FolderLook.Icon

    var body: some View {
        Lines(notation: icon.notation)
            .stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            .frame(width: 24, height: 24)
            .accessibilityHidden(true)
    }

    private struct Lines: Shape {
        let notation: String

        func path(in rect: CGRect) -> Path {
            Path(PathNotation.path(notation)).applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24))
        }
    }
}
