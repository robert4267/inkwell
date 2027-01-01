import CoreGraphics
import Foundation

/// The pages of a GoodNotes file in their order, from its three index files. IDs are kept in capitals.
///
/// The format is not published. Field numbers follow independent descriptions of real files. The main one is
/// docs/FORMAT.md of the MIT-licensed project goodnotes-codec, checked by its author against 206 notebooks.
struct GoodNotesIndex {
    struct Page {
        /// Nil when no ink file belongs to the page.
        let notes: String?
        /// In GoodNotes units.
        let size: CGSize?
        /// ID of the PDF or image below the ink.
        let background: String?
        /// Counts from 1.
        let backgroundPage: Int
        let isTurned: Bool
    }

    private(set) var title: String?
    private(set) var pages: [Page] = []
    /// Paths in the archive by attachment ID.
    private(set) var attachments: [String: String] = [:]
    private(set) var isOrderKnown = true
    private(set) var isComplete = true
    private(set) var hasMarks = false
    private(set) var hasAudio = false

    /// The file keeps a log of changes. The latest one counts.
    private struct Latest<Value> {
        private(set) var values: [String: Value] = [:]
        private var clocks: [String: UInt64] = [:]

        subscript(id: String) -> Value? { values[id] }

        mutating func set(_ value: Value, for id: String, clock: UInt64) {
            guard clock >= clocks[id] ?? 0 else { return }
            values[id] = value
            clocks[id] = clock
        }
    }

    private struct Layer {
        let attachment: String?
        let page: Int
        let size: CGSize?
    }

    init(notes: Data?, attachments attachmentData: Data?, events: Data?) {
        var isWhole = true
        func records(_ data: Data?) -> [ProtoMessage] {
            guard let data else { return [] }
            let (messages, isComplete) = ProtoMessage.stream(data)
            if !isComplete { isWhole = false }
            return messages
        }
        func paths(_ data: Data?) -> [(id: String, path: String)] {
            records(data).compactMap { record in
                guard let id = record.string(1), let path = record.string(2) else { return nil }
                return (id.uppercased(), path)
            }
        }

        let inkFiles = paths(notes)
        let inkPaths = Dictionary(inkFiles.map { ($0.id, $0.path) }, uniquingKeysWith: { $1 })

        var titles = Latest<String>()
        var layers = Latest<Layer>()
        var layerOfPage = Latest<String>()
        var keys = Latest<String>()
        var isDeleted = Latest<Bool>()
        var turns = Latest<UInt64>()
        /// In the order they appear.
        var pageIDs: [String] = []

        for event in records(events) {
            for (kind, value) in event.fields {
                guard kind > 1, case .bytes(let data) = value, let body = try? ProtoMessage(data) else { continue }
                let clock = body.number(14) ?? 0
                let target = event.string(1)?.uppercased()
                switch kind {
                case 30, 31:
                    if let name = body.message(2)?.string(1) { titles.set(name, for: "", clock: clock) }
                case 2:
                    guard let id = body.string(2)?.uppercased() ?? target else { continue }
                    layers.set(Layer(attachment: body.string(4)?.uppercased(),
                                     page: Int(clamping: body.number(5) ?? 1),
                                     size: body.message(8).flatMap(Self.size)), for: id, clock: clock)
                case 3:
                    // The page got other paper.
                    guard let id = body.string(2)?.uppercased() ?? target,
                          let layer = body.message(3)?.string(1) else { continue }
                    layerOfPage.set(layer.uppercased(), for: id, clock: clock)
                case 6:
                    if let id = body.string(1)?.uppercased(), let file = body.string(2) {
                        attachments[id] = "attachments/\(file)"
                    }
                case 54:
                    guard let id = body.string(2)?.uppercased() else { continue }
                    if !pageIDs.contains(id) { pageIDs.append(id) }
                    isDeleted.set(false, for: id, clock: clock)
                    if let layer = body.message(3)?.string(1) { layerOfPage.set(layer.uppercased(), for: id, clock: clock) }
                    if let key = body.message(4)?.string(1) { keys.set(key, for: id, clock: clock) }
                case 55:
                    if let id = body.string(2)?.uppercased(), let key = body.message(3)?.string(1) {
                        keys.set(key, for: id, clock: clock)
                    }
                case 56:
                    if let id = body.string(2)?.uppercased() { isDeleted.set(true, for: id, clock: clock) }
                case 57: if body.message(3)?.number(1) == 1 { hasMarks = true }
                case 63:
                    if let target { turns.set((body.message(3)?.number(1) ?? 0) % 4, for: target, clock: clock) }
                case 65: hasMarks = true
                case 160, 161, 210, 213: hasAudio = true
                default: break
                }
            }
        }
        // The index of attachments knows best.
        for (id, path) in paths(attachmentData) { attachments[id] = path }
        isComplete = isWhole
        title = titles[""]

        var usedInk = Set<String>()
        for id in pageIDs + isDeleted.values.keys { usedInk.formUnion(Self.inkIDs(of: id)) }
        let live = pageIDs.enumerated().filter { isDeleted[$1] != true }
        let ordered = live.sorted { a, b in
            guard let first = keys[a.element], let second = keys[b.element], first != second else {
                // Pages without a place follow the others.
                let hasPlace = (keys[a.element] != nil, keys[b.element] != nil)
                return hasPlace.0 == hasPlace.1 ? a.offset < b.offset : hasPlace.0
            }
            return first.utf8.lexicographicallyPrecedes(second.utf8)
        }
        pages = ordered.map { _, id in
            let layer = layerOfPage[id].flatMap { layers[$0] }
            let ink = Self.inkIDs(of: id).lazy.compactMap { inkPaths[$0] }.first
            return Page(notes: ink, size: layer?.size, background: layer?.attachment,
                        backgroundPage: layer?.page ?? 1, isTurned: (turns[id] ?? 0) != 0)
        }
        let lost = inkFiles.filter { !usedInk.contains($0.id) }
        pages += lost.map { Page(notes: $0.path, size: nil, background: nil, backgroundPage: 1, isTurned: false) }
        isOrderKnown = pages.count < 2 || (lost.isEmpty && live.allSatisfy { keys[$0.element] != nil })
    }

    static func size(_ message: ProtoMessage) -> CGSize? {
        guard let width = message.float(1), let height = message.float(2), width > 0, height > 0 else { return nil }
        return CGSize(width: CGFloat(width), height: CGFloat(height))
    }

    /// The ink of a page is filed under the number after that of the page. Descriptions of the format disagree
    /// on what follows an ID that ends in FF, so both are tried, and then the ID itself.
    private static func inkIDs(of id: String) -> [String] {
        [next(after: id), next(after: id, carries: false), id].compactMap { $0 }
    }

    /// The ID one higher, read as a 128-bit number. Without carrying only the last byte changes.
    static func next(after id: String, carries: Bool = true) -> String? {
        guard let uuid = UUID(uuidString: id) else { return nil }
        var bytes = withUnsafeBytes(of: uuid.uuid) { [UInt8]($0) }
        for i in bytes.indices.reversed() {
            bytes[i] &+= 1
            if bytes[i] != 0 || !carries { break }
        }
        return (NSUUID(uuidBytes: bytes) as UUID).uuidString
    }
}
