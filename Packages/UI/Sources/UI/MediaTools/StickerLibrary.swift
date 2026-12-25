import CoreContracts
import CoreGraphics
import DocumentStore
import Foundation
import Observation

/// Items and ink on a small page of their own.
struct Sticker: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    let page: PageDocument

    /// Nil when there is nothing to keep.
    init?(items: [PageItem], strokes: [Stroke] = []) {
        let box = ItemPicture(items: items, strokes: strokes).extent
        guard !box.isNull, box.width > 0, box.height > 0 else { return nil }
        id = UUID()
        page = PageDocument(
            size: box.size,
            items: items.map { $0.with(frame: $0.frame.offsetBy(dx: -box.minX, dy: -box.minY)) },
            strokes: strokes.map { stroke in
                Stroke(id: stroke.id, style: stroke.style, points: stroke.points.map {
                    StrokePoint(x: $0.x - Float(box.minX), y: $0.y - Float(box.minY), force: $0.force,
                                altitude: $0.altitude, azimuth: $0.azimuth, rollAngle: $0.rollAngle,
                                timestamp: $0.timestamp)
                })
            })
    }

    /// A picture up to 160 points wide or high.
    init?(_ asset: PageAsset) {
        guard let size = BackdropRenderer.naturalSize(of: asset) else { return nil }
        let frame = CropMath.fit(size, in: CGRect(x: 0, y: 0, width: 160, height: 160))
        self.init(items: [PageItem(frame: frame, content: .image(ImageItem(asset: asset)))])
    }

    var picture: ItemPicture { ItemPicture(items: page.items, strokes: page.strokes, paper: page.paper) }
}

struct StickerCollection: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    var name: String
    var stickers: [Sticker]

    init(id: UUID = UUID(), name: String, stickers: [Sticker] = []) {
        self.id = id
        self.name = name
        self.stickers = stickers
    }
}

/// Reads the file of the user's stickers. One that cannot be read does not take the others along.
enum StickerFile {
    private struct Entry: Decodable {
        let sticker: Sticker?
        init(from decoder: any Decoder) throws { sticker = try? Sticker(from: decoder) }
    }

    private struct SavedCollection: Decodable {
        let id: UUID
        let name: String
        let stickers: [Entry]
    }

    /// Nil when it is no list of collections at all.
    static func read(_ data: Data) -> (collections: [StickerCollection], lost: Int)? {
        guard let saved = try? JSONDecoder().decode([SavedCollection].self, from: data) else { return nil }
        let collections = saved.map {
            StickerCollection(id: $0.id, name: $0.name, stickers: $0.stickers.compactMap(\.sticker))
        }
        let kept = collections.reduce(0) { $0 + $1.stickers.count }
        return (collections, saved.reduce(0) { $0 + $1.stickers.count } - kept)
    }
}

/// The user's stickers, kept in one file.
@MainActor
@Observable
final class StickerLibrary {
    /// All windows share it.
    static let shared = StickerLibrary()

    private(set) var collections: [StickerCollection]
    /// Set when the last change could not be saved.
    private(set) var saveFailed = false
    /// What could not be read when the app started, for the user.
    private(set) var damage: String?

    @ObservationIgnored private let file: URL
    /// Saves run one after the other, so an old state never replaces a newer one.
    @ObservationIgnored private var saving: Task<Void, Never>?

    init(file: URL = StickerLibrary.defaultFile) {
        self.file = file
        if let data = try? Data(contentsOf: file), let saved = StickerFile.read(data) {
            collections = saved.collections
            if saved.lost > 0 {
                damage = saved.lost == 1 ? "One sticker could not be read." : "\(saved.lost) stickers could not be read."
                // The next save leaves them out, so the file as it was is kept beside it.
                try? FileManager.default.copyItem(at: file, to: StickerLibrary.asideName(for: file))
                save()
            }
        } else {
            var wasUnreadable = false
            // A file that cannot be read is put aside, so that the next change does not replace it.
            if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
                try? FileManager.default.moveItem(at: file, to: StickerLibrary.asideName(for: file))
                wasUnreadable = true
            }
            collections = StarterStickers.collections
            if wasUnreadable { damage = "Your stickers could not be read. These are the ones to begin with." }
        }
    }

    private static func asideName(for file: URL) -> URL {
        file.appendingPathExtension("damaged-\(UUID().uuidString)")
    }

    nonisolated static var defaultFile: URL {
        URL.applicationSupportDirectory.appending(path: "stickers.json")
    }

    func collection(_ id: UUID) -> StickerCollection? { collections.first { $0.id == id } }

    @discardableResult
    func addCollection(named name: String) -> UUID {
        let new = StickerCollection(name: Self.tidy(name))
        collections.append(new)
        save()
        return new.id
    }

    /// An empty name changes nothing.
    func rename(_ id: UUID, to name: String) {
        guard !name.allSatisfy(\.isWhitespace) else { return }
        change(id) { $0.name = Self.tidy(name) }
    }

    /// Adds what a backup holds. Nothing is replaced.
    func merge(_ data: Data) {
        guard let saved = StickerFile.read(data)?.collections else { return }
        let old = collections, starters = StarterStickers.collections
        for new in saved {
            if let i = collections.firstIndex(where: { $0.id == new.id }) {
                let known = Set(collections[i].stickers.map(\.id))
                collections[i].stickers += new.stickers.filter { !known.contains($0.id) }
            } else if !starters.contains(where: { $0.name == new.name && $0.stickers.count == new.stickers.count })
                        || !collections.contains(where: { $0.name == new.name }) {
                // The set to begin with has other IDs on each iPad and is needed only once.
                collections.append(new)
            }
        }
        if collections != old { save() }
    }

    func removeCollection(_ id: UUID) {
        collections.removeAll { $0.id == id }
        save()
    }

    func add(_ sticker: Sticker, to id: UUID) { change(id) { $0.stickers.append(sticker) } }

    func remove(_ sticker: UUID, from id: UUID) { change(id) { $0.stickers.removeAll { $0.id == sticker } } }

    /// Returns when everything changed so far is on disk.
    func finishSaving() async {
        if let saving { await saving.value }
    }

    private func change(_ id: UUID, _ edit: (inout StickerCollection) -> Void) {
        guard let i = collections.firstIndex(where: { $0.id == id }) else { return }
        edit(&collections[i])
        save()
    }

    private func save() {
        let state = collections, file = self.file, previous = saving
        saving = Task { [weak self] in
            if let previous { await previous.value }
            let isSaved = await Task.detached(priority: .utility) { StickerLibrary.write(state, to: file) }.value
            self?.saveFailed = !isSaved
        }
    }

    nonisolated private static func write(_ state: [StickerCollection], to file: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(state).write(to: file, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func tidy(_ name: String) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Stickers" : name
    }
}

/// A small set to begin with, drawn from our own shapes and text.
enum StarterStickers {
    static var collections: [StickerCollection] {
        [StickerCollection(name: "Labels", stickers: labels),
         StickerCollection(name: "Arrows", stickers: arrows),
         StickerCollection(name: "Check boxes", stickers: boxes)]
    }

    private static let blue = InkColor(red: 0.12, green: 0.47, blue: 0.78)
    private static let red = InkColor(red: 0.85, green: 0.16, blue: 0.16)
    private static let green = InkColor(red: 0.11, green: 0.54, blue: 0.31)

    private static var labels: [Sticker] {
        let looks: [(String, InkColor)] = [
            ("To do", InkColor(red: 1, green: 0.91, blue: 0.54)),
            ("Important", InkColor(red: 1, green: 0.79, blue: 0.77)),
            ("Idea", InkColor(red: 0.78, green: 0.93, blue: 0.79)),
            ("Question", InkColor(red: 0.81, green: 0.89, blue: 1)),
            ("Remember", InkColor(red: 0.89, green: 0.83, blue: 0.97)),
        ]
        return looks.compactMap { text, color in
            let style = TextStyle(size: 14, isBold: true, alignment: .center, background: color, cornerRadius: 9)
            let height = TextLayout.height(of: text, style: style, width: 100)
            return Sticker(items: [PageItem(frame: CGRect(x: 0, y: 0, width: 100, height: height),
                                            content: .text(TextBox(text: text, style: style)))])
        }
    }

    private static var arrows: [Sticker] {
        let looks: [(ShapeItem.Kind, InkColor, StrokePattern, CGSize)] = [
            (.arrow, .black, .solid, CGSize(width: 90, height: 0)),
            (.arrow, blue, .dashed, CGSize(width: 90, height: 0)),
            (.arrow, red, .solid, CGSize(width: 64, height: 64)),
            (.curvedArrow, .black, .solid, CGSize(width: 90, height: 24)),
            (.curvedArrow, green, .solid, CGSize(width: 70, height: 50)),
        ]
        return looks.compactMap { kind, color, pattern, size in
            Sticker(items: [PageItem(frame: CGRect(origin: .zero, size: size), content: .shape(
                ShapeItem(kind: kind, color: color, width: 2.5, pattern: pattern)))])
        }
    }

    private static var boxes: [Sticker] {
        let looks: [(String, InkColor)] = [("", .black), ("✓", green), ("✕", red)]
        return looks.compactMap { mark, color in
            let text = mark.isEmpty ? nil : TextBox(text: mark, style: TextStyle(size: 15, isBold: true, color: color, padding: 0))
            return Sticker(items: [PageItem(frame: CGRect(x: 0, y: 0, width: 22, height: 22), content: .shape(
                ShapeItem(kind: .rectangle, color: color, width: 1.8, text: text)))])
        }
    }
}
