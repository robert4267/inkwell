import CoreContracts
import CoreGraphics
import Foundation

/// Turns pages and edits into the bytes described by `PageFileFormat` and back.
///
/// Points are stored as differences from the point before: places in 1/100 pt, force in 1/10,000, angles in
/// 1/10,000 rad and time in microseconds. A point with a value that is not a number keeps the value before it.
/// The bytes of images and imported paper are left out. `assets(of:)` names them, and reading asks for them.
enum PageCodec {
    private static let unitsPerForce = 10_000.0
    private static let unitsPerRadian = 10_000.0
    private static let unitsPerSecond = 1_000_000.0

    /// What the first record says.
    struct Head {
        let revision: UInt64
        let id: PageID
        let size: CGSize
        let paper: Paper
        let assets: Set<AssetID>
    }

    // MARK: Pages

    static func encode(_ page: PageDocument, revision: UInt64) throws -> [UInt8] {
        var out = PageByteWriter()
        out.putHeader()
        try out.record(.pageInfo) {
            $0.put(revision)
            $0.put(page.id.rawValue)
            $0.put(Double(page.size.width))
            $0.put(Double(page.size.height))
            let assets = Set(self.assets(of: page).map(\.id))
            $0.put(count: assets.count)
            for id in assets { $0.put(id.rawValue) }
            $0.put(sized: try StorageJSON.encode(page.paper.withoutData))
        }
        for item in page.items {
            try out.record(tag(of: item)) { try put(item, in: &$0) }
        }
        var styles: [InkStyle: Int] = [:]
        for stroke in page.strokes {
            let style: Int
            if let known = styles[stroke.style] {
                style = known
            } else {
                style = styles.count
                styles[stroke.style] = style
                out.record(.strokeStyle) { put(stroke.style, in: &$0) }
            }
            out.record(.stroke) {
                $0.put(stroke.id.rawValue)
                $0.put(count: style)
                put(stroke.points, in: &$0)
            }
        }
        out.record(.end) { _ in }
        return out.bytes
    }

    /// `resolve` gets an asset without its bytes and returns the full one.
    static func decode(_ bytes: [UInt8],
                       resolve: (PageAsset) -> PageAsset) throws -> (page: PageDocument, revision: UInt64) {
        var reader = PageByteReader(bytes)
        try reader.header()
        guard case .record(PageFileFormat.Tag.pageInfo.rawValue, var info) = reader.nextRecord() else {
            throw StorageError.damaged
        }
        let head = try self.head(&info)
        var items: [PageItem] = [], styles: [InkStyle] = [], strokes: [Stroke] = []
        while case .record(let tag, var payload) = reader.nextRecord() {
            switch PageFileFormat.Tag(rawValue: tag) {
            case .textBox, .image, .shape, .stickyNote:
                items.append(try item(&payload, resolve: resolve))
            case .strokeStyle:
                styles.append(try style(&payload))
            case .stroke:
                let id = StrokeID(try payload.uuid()), number = try payload.index()
                guard styles.indices.contains(number) else { throw StorageError.damaged }
                strokes.append(Stroke(id: id, style: styles[number], points: try points(&payload)))
            case .end:
                guard reader.remaining == 0 else { throw StorageError.damaged }
                return (PageDocument(id: head.id, size: head.size, paper: head.paper.resolved(by: resolve),
                                     items: items, strokes: strokes), head.revision)
            case .pageInfo:
                throw StorageError.damaged
            case .strokePoints, .link, .edit, .logInfo, nil:
                continue
            }
        }
        throw StorageError.damaged
    }

    /// Looks at the start of a page file only, which matters for a mapped one.
    static func head(of file: Data) throws -> Head {
        let start = [UInt8](file.prefix(12))
        guard start.count == 12 else { throw StorageError.damaged }
        let length = (0..<4).reduce(0) { $0 | Int(start[8 + $1]) << (8 * $1) }
        var reader = PageByteReader([UInt8](file.prefix(12 + length + 4)))
        try reader.header()
        guard case .record(PageFileFormat.Tag.pageInfo.rawValue, var info) = reader.nextRecord() else {
            throw StorageError.damaged
        }
        return try head(&info)
    }

    private static func head(_ info: inout PageByteReader) throws -> Head {
        let revision = try info.integer(UInt64.self), id = PageID(try info.uuid())
        let size = CGSize(width: try info.double(), height: try info.double())
        var assets: Set<AssetID> = []
        for _ in try 0..<info.count(ofAtLeast: 16) { assets.insert(AssetID(try info.uuid())) }
        return Head(revision: revision, id: id, size: size,
                    paper: try StorageJSON.decode(Paper.self, from: info.sized()), assets: assets)
    }

    static func assets(of page: PageDocument) -> [PageAsset] {
        page.items.compactMap(asset(of:)) + [page.paper.template.asset].compactMap { $0 }
    }

    // MARK: Change log

    /// An edit as it was logged. Removed things are known by their ID only.
    struct LoggedEdit {
        fileprivate(set) var removals: [(index: Int, id: StrokeID)] = []
        fileprivate(set) var insertions: [PageEdit.Placed] = []
        fileprivate(set) var itemRemovals: [(index: Int, id: ItemID)] = []
        fileprivate(set) var itemInsertions: [PageEdit.PlacedItem] = []
        fileprivate(set) var paper: Paper?

        var assets: [PageAsset] {
            itemInsertions.compactMap { PageCodec.asset(of: $0.item) } + [paper?.template.asset].compactMap { $0 }
        }
    }

    struct Log {
        /// The page file it continues. Nil when not even the start is there.
        var revision: UInt64?
        var edits: [LoggedEdit] = []
        /// Something other than the last record cannot be read.
        var isDamaged = false
    }

    static func logStart(revision: UInt64) -> [UInt8] {
        var out = PageByteWriter()
        out.putHeader()
        out.record(.logInfo) { $0.put(revision) }
        return out.bytes
    }

    static func assets(addedBy edit: PageEdit) -> [PageAsset] {
        edit.itemInsertions.compactMap { asset(of: $0.item) } + [edit.paper?.after.template.asset].compactMap { $0 }
    }

    /// One record for the log.
    static func encode(_ edit: PageEdit) throws -> [UInt8] {
        var out = PageByteWriter()
        try out.record(.edit) {
            $0.put(count: edit.removals.count)
            for removal in edit.removals {
                $0.put(count: removal.index)
                $0.put(removal.stroke.id.rawValue)
            }
            $0.put(count: edit.insertions.count)
            for insertion in edit.insertions {
                $0.put(count: insertion.index)
                put(insertion.stroke, in: &$0)
            }
            $0.put(count: edit.itemRemovals.count)
            for removal in edit.itemRemovals {
                $0.put(count: removal.index)
                $0.put(removal.item.id.rawValue)
            }
            $0.put(count: edit.itemInsertions.count)
            for insertion in edit.itemInsertions {
                $0.put(count: insertion.index)
                try put(insertion.item, in: &$0)
            }
            $0.put(count: edit.paper == nil ? 0 : 1)
            if let paper = edit.paper { $0.put(sized: try StorageJSON.encode(paper.after.withoutData)) }
        }
        return out.bytes
    }

    /// Reads up to the first record that is not whole.
    static func decodeLog(_ bytes: [UInt8], resolve: (PageAsset) -> PageAsset) -> Log {
        var log = Log()
        var reader = PageByteReader(bytes)
        guard (try? reader.header()) != nil else { return log }
        while true {
            switch reader.nextRecord() {
            case .finished, .cut:
                return log
            case .damaged:
                log.isDamaged = true
                return log
            case .record(PageFileFormat.Tag.logInfo.rawValue, var payload):
                log.revision = try? payload.integer(UInt64.self)
            case .record(PageFileFormat.Tag.edit.rawValue, var payload):
                guard let edit = try? loggedEdit(&payload, resolve: resolve) else {
                    log.isDamaged = true
                    return log
                }
                log.edits.append(edit)
            case .record:
                continue
            }
        }
    }

    private static func loggedEdit(_ reader: inout PageByteReader,
                                   resolve: (PageAsset) -> PageAsset) throws -> LoggedEdit {
        var edit = LoggedEdit()
        for _ in try 0..<reader.count(ofAtLeast: 17) {
            edit.removals.append((try reader.index(), StrokeID(try reader.uuid())))
        }
        for _ in try 0..<reader.count(ofAtLeast: 17) {
            edit.insertions.append(.init(index: try reader.index(), stroke: try stroke(&reader)))
        }
        for _ in try 0..<reader.count(ofAtLeast: 17) {
            edit.itemRemovals.append((try reader.index(), ItemID(try reader.uuid())))
        }
        for _ in try 0..<reader.count(ofAtLeast: 2) {
            edit.itemInsertions.append(.init(index: try reader.index(), item: try item(&reader, resolve: resolve)))
        }
        if try reader.count(ofAtLeast: 1) > 0 {
            edit.paper = try StorageJSON.decode(Paper.self, from: reader.sized()).resolved(by: resolve)
        }
        return edit
    }

    // MARK: Items

    private static func tag(of item: PageItem) -> PageFileFormat.Tag {
        switch item.content {
        case .text: .textBox
        case .image: .image
        case .shape: .shape
        case .stickyNote: .stickyNote
        }
    }

    private static func asset(of item: PageItem) -> PageAsset? {
        if case .image(let image) = item.content { image.asset } else { nil }
    }

    /// The ink of a collapsed note follows its JSON in the compact form.
    private static func put(_ item: PageItem, in out: inout PageByteWriter) throws {
        var bare = item
        var ink: [Stroke] = []
        switch item.content {
        case .text, .shape:
            break
        case .image(let image):
            bare = item.with(content: .image(ImageItem(asset: image.asset.withoutData, crop: image.crop)))
        case .stickyNote(var note):
            ink = note.ink
            note.ink = []
            bare = item.with(content: .stickyNote(note))
        }
        out.put(sized: try StorageJSON.encode(bare))
        out.put(count: ink.count)
        for stroke in ink { put(stroke, in: &out) }
    }

    private static func item(_ reader: inout PageByteReader, resolve: (PageAsset) -> PageAsset) throws -> PageItem {
        let item = try StorageJSON.decode(PageItem.self, from: reader.sized())
        var ink: [Stroke] = []
        for _ in try 0..<reader.count(ofAtLeast: 17) { ink.append(try stroke(&reader)) }
        switch item.content {
        case .text, .shape:
            return item
        case .image(let image):
            return item.with(content: .image(ImageItem(asset: resolve(image.asset), crop: image.crop)))
        case .stickyNote(var note):
            note.ink = ink
            return item.with(content: .stickyNote(note))
        }
    }

    // MARK: Strokes

    private static func put(_ stroke: Stroke, in out: inout PageByteWriter) {
        out.put(stroke.id.rawValue)
        put(stroke.style, in: &out)
        put(stroke.points, in: &out)
    }

    private static func stroke(_ reader: inout PageByteReader) throws -> Stroke {
        Stroke(id: StrokeID(try reader.uuid()), style: try style(&reader), points: try points(&reader))
    }

    private static func put(_ style: InkStyle, in out: inout PageByteWriter) {
        out.put(style.tool.rawValue)
        out.put(style.pattern.rawValue)
        out.put(UInt8((style.reactsToRoll ? 1 : 0) | (style.adjustsWidthBySpeed ? 2 : 0)))
        for value in [style.color.red, style.color.green, style.color.blue, style.color.alpha, style.width,
                      style.tipSharpness, style.pressureSensitivity, style.tipFlatness, style.stabilization] {
            out.put(value)
        }
    }

    private static func style(_ reader: inout PageByteReader) throws -> InkStyle {
        guard let tool = InkTool(rawValue: try reader.byte()),
              let pattern = StrokePattern(rawValue: try reader.byte()) else { throw StorageError.newerVersion }
        let flags = try reader.byte()
        let color = InkColor(red: try reader.float(), green: try reader.float(), blue: try reader.float(),
                             alpha: try reader.float())
        return InkStyle(tool: tool, color: color, width: try reader.float(), pattern: pattern,
                        tipSharpness: try reader.float(), pressureSensitivity: try reader.float(),
                        tipFlatness: try reader.float(), stabilization: try reader.float(),
                        reactsToRoll: flags & 1 != 0, adjustsWidthBySpeed: flags & 2 != 0)
    }

    /// Whole units from zero, and the value they started from for time.
    private struct Units {
        var x: Int64 = 0, y: Int64 = 0, force: Int64 = 0
        var altitude: Int64 = 0, azimuth: Int64 = 0, roll: Int64 = 0, time: Int64 = 0
    }

    private static func put(_ points: [StrokePoint], in out: inout PageByteWriter) {
        out.put(count: points.count)
        guard let first = points.first else { return }
        let start = first.timestamp.isFinite ? first.timestamp : 0
        out.put(start)
        let perPoint = Double(PageFileFormat.unitsPerPoint)
        var last = Units()
        for point in points {
            put(Double(point.x), perPoint, &last.x, in: &out)
            put(Double(point.y), perPoint, &last.y, in: &out)
            put(Double(point.force), unitsPerForce, &last.force, in: &out)
            put(Double(point.altitude), unitsPerRadian, &last.altitude, in: &out)
            put(Double(point.azimuth), unitsPerRadian, &last.azimuth, in: &out)
            put(Double(point.rollAngle), unitsPerRadian, &last.roll, in: &out)
            put(point.timestamp - start, unitsPerSecond, &last.time, in: &out)
        }
    }

    private static func put(_ value: Double, _ scale: Double, _ last: inout Int64, in out: inout PageByteWriter) {
        let scaled = value * scale
        let units = scaled.isFinite ? Int64(min(max(scaled, -1e15), 1e15).rounded()) : last
        out.put(signed: units - last)
        last = units
    }

    private static func points(_ reader: inout PageByteReader) throws -> [StrokePoint] {
        let count = try reader.count(ofAtLeast: 7)
        guard count > 0 else { return [] }
        let start = try reader.double()
        let perPoint = Double(PageFileFormat.unitsPerPoint)
        var points: [StrokePoint] = []
        points.reserveCapacity(count)
        var last = Units()
        for _ in 0..<count {
            // Nonsense may overflow here, but must not stop the app.
            last.x &+= try reader.signed()
            last.y &+= try reader.signed()
            last.force &+= try reader.signed()
            last.altitude &+= try reader.signed()
            last.azimuth &+= try reader.signed()
            last.roll &+= try reader.signed()
            last.time &+= try reader.signed()
            points.append(StrokePoint(x: Float(Double(last.x) / perPoint), y: Float(Double(last.y) / perPoint),
                                      force: Float(Double(last.force) / unitsPerForce),
                                      altitude: Float(Double(last.altitude) / unitsPerRadian),
                                      azimuth: Float(Double(last.azimuth) / unitsPerRadian),
                                      rollAngle: Float(Double(last.roll) / unitsPerRadian),
                                      timestamp: start + Double(last.time) / unitsPerSecond))
        }
        return points
    }
}

/// A page while its change log is applied.
struct PageReplay {
    private let page: PageDocument
    private var items: [PageItem]
    private var strokes: [Stroke]
    private var paper: Paper

    init(_ page: PageDocument) {
        self.page = page
        items = page.items
        strokes = page.strokes
        paper = page.paper
    }

    var result: PageDocument {
        PageDocument(id: page.id, size: page.size, paper: paper, items: items, strokes: strokes)
    }

    /// False, with nothing changed, when the edit does not belong to this page.
    mutating func apply(_ edit: PageCodec.LoggedEdit) -> Bool {
        guard Self.fits(edit.removals, edit.insertions.map(\.index), in: strokes),
              Self.fits(edit.itemRemovals, edit.itemInsertions.map(\.index), in: items) else { return false }
        for removal in edit.removals.sorted(by: { $0.index > $1.index }) { strokes.remove(at: removal.index) }
        for new in edit.insertions.sorted(by: { $0.index < $1.index }) { strokes.insert(new.stroke, at: new.index) }
        for removal in edit.itemRemovals.sorted(by: { $0.index > $1.index }) { items.remove(at: removal.index) }
        for new in edit.itemInsertions.sorted(by: { $0.index < $1.index }) { items.insert(new.item, at: new.index) }
        if let new = edit.paper { paper = new }
        return true
    }

    private static func fits<Element: Identifiable>(_ removals: [(index: Int, id: Element.ID)], _ insertions: [Int],
                                                    in elements: [Element]) -> Bool {
        guard Set(removals.map { $0.index }).count == removals.count,
              removals.allSatisfy({ elements.indices.contains($0.index) && elements[$0.index].id == $0.id }) else {
            return false
        }
        let kept = elements.count - removals.count
        return insertions.sorted().enumerated().allSatisfy { $0.element >= 0 && $0.element <= kept + $0.offset }
    }
}

extension PageAsset {
    fileprivate var withoutData: PageAsset { PageAsset(id: id, kind: kind, data: Data()) }
}

extension Paper {
    private func replacingAsset(_ change: (PageAsset) -> PageAsset) -> Paper {
        guard let asset = template.asset else { return self }
        return Paper(color: color,
                     template: PaperTemplate(kind: template.kind, background: template.background,
                                             lineColor: template.lineColor, asset: change(asset),
                                             assetPage: template.assetPage),
                     quarterTurns: quarterTurns)
    }

    fileprivate var withoutData: Paper { replacingAsset(\.withoutData) }
    fileprivate func resolved(by resolve: (PageAsset) -> PageAsset) -> Paper { replacingAsset(resolve) }
}
