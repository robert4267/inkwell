import CoreContracts
import Foundation
import Metal
import simd

struct TileDraw {
    let layer: InkLayer
    let texture: any MTLTexture
    let rect: PixelRect
    let texelMap: SIMD4<Float>
}

/// A finished stroke that no tile shows yet, limited to the area that lacks it.
struct DirectDraw {
    let layer: InkLayer
    let serial: Int
    let clip: PixelRect
}

struct FramePlan {
    var tiles: [TileDraw] = []
    var direct: [DirectDraw] = []
    /// While strokes are being lifted: the ones already gone from a tile, at their stored place.
    var grounded: [DirectDraw] = []
    /// Some tile on screen still shows a lifted stroke.
    var showsLifted = false
    var coldNodes = 0.0
}

/// Exactly what a tile shows.
struct TileContents: Equatable, Sendable {
    /// Paper version. 0 for ink tiles, which are transparent.
    var paper = 0
    /// Page items, back to front.
    var items: [Int] = []
    /// There is a template or an item here, so CoreGraphics has to draw it.
    var isPainted = false
    /// Strokes, back to front.
    var strokes: [Int] = []

    var isEmpty: Bool { !isPainted && strokes.isEmpty }

    func sharesBase(with other: TileContents) -> Bool { paper == other.paper && items == other.items }

    /// True when drawing more strokes on top is all it takes to reach `need`.
    func leads(to need: TileContents) -> Bool {
        sharesBase(with: need) && need.strokes.starts(with: strokes)
    }
}

struct TileWork {
    let key: TileKey
    /// Everything the finished tile shows.
    let contents: TileContents
    /// How many leading strokes `base` already shows.
    let baked: Int
    let base: (any MTLTexture)?
    /// Paper, template and items, when CoreGraphics drew them.
    let bitmap: [UInt8]?
}

/// Which tiles a view should have.
struct TileLayout {
    let under: TileGrid
    let ink: TileGrid
    /// The most important first.
    var keys: [TileKey] = []
    /// One small picture of the whole page that fills in wherever no better tile is ready.
    var overview: TileKey?

    func grid(_ layer: InkLayer) -> TileGrid { layer == .under ? under : ink }
}

/// Tile textures and what each one shows. Lives inside the render actor.
///
/// A visible tile is never drawn into: work goes to a spare texture that replaces it when
/// complete. Textures a frame may still be reading wait in `retired` before reuse.
///
/// Under tiles with a template or items take two steps: a background thread paints a bitmap, then
/// the GPU copies it into a texture and adds the highlighter.
final class TileStore {
    /// Nodes drawn directly per frame for tiles that have never been rendered.
    private static let coldNodeBudget = 60_000.0
    /// A stand-in made of more parts than this is not worth looking for.
    private static let mostParts = 16

    private struct Tile {
        let texture: any MTLTexture
        let contents: TileContents
        var lastFrame: UInt64
    }

    private struct Job {
        let key: TileKey
        let texture: any MTLTexture
        let contents: TileContents
        let epoch: Int
    }

    private struct Bitmap {
        let contents: TileContents
        let pixels: [UInt8]
    }

    /// How far the densities were lowered to fit this view into memory.
    private struct Fit: Equatable {
        let scale: Double
        let width: Int
        let height: Int
        var step = 0
    }

    var book = StrokeBook()
    var backdrop = BackdropBook()

    private let device: any MTLDevice
    private let fixedBytes: Int
    private let tileBytes: Int
    private var memoryLimit: Int
    private var textureCount = 0
    private var tiles: [TileKey: Tile] = [:]
    private var jobs: [Int: Job] = [:]
    private var busy: Set<TileKey> = []
    private var painting: Set<TileKey> = []
    private var bitmaps: [TileKey: Bitmap] = [:]
    private var free: [any MTLTexture] = []
    private var retired: [(texture: any MTLTexture, frame: UInt64)] = []
    private var wantedCache: [TileKey: TileContents] = [:]
    private var fit: Fit?
    private var isLiftRequested = false
    private var epoch = 0
    private var nextTicket = 0

    /// `fixedBytes` is texture memory owned elsewhere that counts towards the limit.
    init(device: any MTLDevice, fixedBytes: Int, memoryLimit: Int) throws {
        self.device = device
        self.fixedBytes = fixedBytes
        self.memoryLimit = memoryLimit
        guard let probe = TileStore.makeTexture(device) else { throw InkRendererError.outOfMemory }
        tileBytes = max(probe.allocatedSize, TileKey.side * TileKey.side * 4)
        free = [probe]
        textureCount = 1
    }

    var bytes: Int { fixedBytes + textureCount * tileBytes }
    var jobCount: Int { jobs.count }
    var paintingCount: Int { painting.count }
    var hasTiles: Bool { !tiles.isEmpty }

    private var capacity: Int { max((memoryLimit - fixedBytes) / tileBytes, 4) }
    /// Textures kept back for work in progress and for old tiles during zooming.
    private var reserve: Int { max(capacity / 8, 2) }

    private static func makeTexture(_ device: any MTLDevice) -> (any MTLTexture)? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: TileKey.side, height: TileKey.side, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        return device.makeTexture(descriptor: descriptor)
    }

    // MARK: Contents

    private func wanted(_ key: TileKey) -> TileContents {
        if let cached = wantedCache[key] { return cached }
        if wantedCache.count > 4096 { wantedCache.removeAll() }
        var contents = TileContents(strokes: book.serials(touching: key))
        if key.layer == .under {
            contents.paper = backdrop.paperSerial
            contents.items = backdrop.items(touching: key.box)
            contents.isPainted = backdrop.hasTemplate || !contents.items.isEmpty
        }
        wantedCache[key] = contents
        return contents
    }

    /// Call after `book` or `backdrop` changes. Nil means any tile may be affected.
    func pageChanged(in boxes: [SIMD4<Float>]?, currentFrame: UInt64) {
        if let boxes {
            for key in Array(wantedCache.keys) where boxes.contains(where: { boxesTouch($0, key.box) }) {
                wantedCache[key] = nil
            }
        } else {
            wantedCache.removeAll()
        }
        // An outdated tile may stay on screen until its replacement is ready, but must not
        // come back later showing something that is gone.
        for (key, tile) in Array(tiles) {
            let need = wanted(key)
            let isHidden = tile.lastFrame < currentFrame
            if need.isEmpty || (isHidden && !tile.contents.leads(to: need)) { retire(key) }
        }
    }

    /// Forgets every tile but keeps the textures for reuse.
    func removeAllTiles() {
        epoch += 1
        for key in Array(tiles.keys) { retire(key) }
        wantedCache.removeAll()
        bitmaps.removeAll()
        fit = nil
    }

    /// Gives the memory back.
    func dropMemory() {
        epoch += 1
        tiles.removeAll()
        free.removeAll()
        retired.removeAll()
        wantedCache.removeAll()
        bitmaps.removeAll()
        textureCount = jobs.count
    }

    /// Textures given up here stay alive until the GPU is done with them.
    func setMemoryLimit(_ bytes: Int) {
        memoryLimit = bytes
        fit = nil
        trim()
    }

    private func trim() {
        while textureCount > capacity {
            if free.popLast() == nil && retired.popLast() == nil {
                guard let oldest = tiles.min(by: { $0.value.lastFrame < $1.value.lastFrame }) else { return }
                tiles[oldest.key] = nil
            }
            textureCount -= 1
        }
    }

    private func retire(_ key: TileKey) {
        guard let tile = tiles.removeValue(forKey: key) else { return }
        retired.append((tile.texture, tile.lastFrame))
    }

    // MARK: Lifting strokes

    /// Lifted strokes stay visible at their stored place until every tile on screen has let go
    /// of them. Only then do they start to float, so no frame shows them twice.
    var isLifting: Bool { isLiftRequested && !book.floating.isEmpty }

    /// Returns false when these strokes were already the lifted ones.
    func setFloating(_ strokes: Set<StrokeID>, currentFrame: UInt64) -> Bool {
        guard let boxes = book.setFloating(strokes) else { return false }
        isLiftRequested = true
        pageChanged(in: boxes, currentFrame: currentFrame)
        return true
    }

    func finishLifting() { isLiftRequested = false }

    // MARK: Layout

    /// Tiles that should exist for this view.
    ///
    /// Ink uses fixed zoom tiers, so its tiles survive small zoom changes. The layer below has
    /// thin printed lines that would shimmer when resampled, so it is made for the exact zoom.
    /// When that does not fit in memory, ink goes to the exact zoom too, then the lower layer gets
    /// coarser, and only then the ink.
    private func layout(for view: InkViewport, isSettled: Bool) -> TileLayout {
        let exact = view.projection.scale
        let ideal = TileGrid.tiers.map { $0 * view.scale }.first { $0 >= exact * 0.999 } ?? exact
        guard isSettled else {
            let grid = TileGrid(view, density: ideal)
            return TileLayout(under: grid, ink: grid)
        }
        // Stepping back up while panning would redraw everything again and again, so a view keeps
        // its step until the zoom or the page changes.
        var current = Fit(scale: exact, width: view.width, height: view.height)
        if let fit, fit.scale == exact, fit.width == view.width, fit.height == view.height { current = fit }
        defer { fit = current }
        let budget = capacity - reserve
        while true {
            let (under, ink) = TileStore.densities(step: current.step, ideal: ideal, exact: exact)
            var layout = TileLayout(under: TileGrid(view, density: under), ink: TileGrid(view, density: ink))
            layout.keys = InkLayer.allCases
                .flatMap { layout.grid($0).keys($0, in: view.visible) }
                .filter { !wanted($0).isEmpty }
            if layout.keys.count <= budget || current.step >= 12 {
                addOverview(to: &layout, budget: budget)
                return layout
            }
            current.step += 1
        }
    }

    private static func densities(step: Int, ideal: Double, exact: Double) -> (under: Double, ink: Double) {
        switch step {
        case 0: return (exact, ideal)
        case 1: return (exact, exact)
        case 2: return (exact * 0.7, exact)
        case 3: return (exact * 0.5, exact)
        default:
            let ink = exact * pow(0.7, Double(step - 3))
            return (ink * 0.5, ink)
        }
    }

    private func addOverview(to layout: inout TileLayout, budget: Int) {
        guard let size = backdrop.page?.size, layout.keys.count < budget else { return }
        // Slightly less than a tile, so rounding never asks for a second one.
        let density = Double(TileKey.stride - 2) / Double(max(size.width, size.height, 1))
        let key = TileKey(layer: .under, density: density, column: 0, row: 0)
        guard density < layout.under.density * 0.9, wanted(key).isPainted else { return }
        layout.keys.append(key)
        layout.overview = key
    }

    // MARK: Planning

    /// `isSettled` is false while the zoom is changing. Then existing tiles are stretched.
    func plan(for view: InkViewport, frame: UInt64, isSettled: Bool) -> FramePlan {
        var plan = FramePlan()
        let area = view.visible
        let layout = self.layout(for: view, isSettled: isSettled)
        let isLifting = self.isLifting
        for layer in InkLayer.allCases {
            let grid = layout.grid(layer)
            let others = standInDensities(for: layer, besides: grid.density, near: view.projection.scale)
            for key in grid.keys(layer, in: area) {
                guard !wanted(key).isEmpty || (isLifting && !book.floating(touching: key).isEmpty) else { continue }
                let clip = grid.rect(key).intersection(area)
                dropIfOutdated(key, frame: frame)
                if tiles[key] != nil {
                    show(key, grid: grid, clip: clip, frame: frame, in: &plan)
                } else if !showStandIn(for: key, densities: others, clip: clip, view: view,
                                       frame: frame, in: &plan) {
                    showCold(key, clip: clip, view: view, in: &plan)
                }
            }
        }
        return plan
    }

    /// A wrong tile that was not in the previous frame has left the screen and may not return.
    private func dropIfOutdated(_ key: TileKey, frame: UInt64) {
        guard let tile = tiles[key], tile.lastFrame + 1 < frame,
              !tile.contents.leads(to: wanted(key)) else { return }
        retire(key)
    }

    private func show(_ key: TileKey, grid: TileGrid, clip: PixelRect,
                      frame: UInt64, in plan: inout FramePlan) {
        guard let tile = tiles[key], !clip.isEmpty else { return }
        tiles[key]?.lastFrame = frame
        plan.tiles.append(TileDraw(layer: key.layer, texture: tile.texture, rect: clip,
                                   texelMap: grid.texelMap(key)))
        for serial in missing(from: tile.contents.strokes, need: wanted(key).strokes) {
            plan.direct.append(DirectDraw(layer: key.layer, serial: serial, clip: clip))
        }
        guard isLifting else { return }
        let shown = Set(tile.contents.strokes)
        if book.floating.contains(where: { shown.contains($0) }) { plan.showsLifted = true }
        for serial in book.floating(touching: key) where !shown.contains(serial) {
            plan.grounded.append(DirectDraw(layer: key.layer, serial: serial, clip: clip))
        }
    }

    /// Strokes the tile lacks that can be drawn over it.
    private func missing(from contents: [Int], need: [Int]) -> [Int] {
        if need.starts(with: contents) { return Array(need.dropFirst(contents.count)) }
        let shown = Set(contents)
        if shown.isSubset(of: need) { return need.filter { !shown.contains($0) } }
        // The tile still shows something that is gone. Drawing what replaced it would show both.
        let start = need.lastIndex { shown.contains($0) }.map { $0 + 1 } ?? 0
        return need[start...].filter { book[$0]?.isReplacement == false }
    }

    /// Densities that have tiles: sharper ones first, the closest leading, then coarser ones.
    private func standInDensities(for layer: InkLayer, besides density: Double, near exact: Double) -> [Double] {
        let all = Set(tiles.keys.filter { $0.layer == layer && $0.density != density }.map(\.density))
        let sharp = all.filter { $0 >= exact * 0.999 }.sorted()
        let soft = all.filter { $0 < exact * 0.999 }.sorted(by: >)
        return sharp + soft
    }

    /// While a tile renders, tiles of another density stand in.
    private func showStandIn(for key: TileKey, densities: [Double], clip: PixelRect, view: InkViewport,
                             frame: UInt64, in plan: inout FramePlan) -> Bool {
        for density in densities {
            let other = TileGrid(view, density: density)
            // Checked first, because very small parts would be costly to list.
            let cells = (Double(clip.width) / other.span + 1) * (Double(clip.height) / other.span + 1)
            guard cells <= Double(TileStore.mostParts) * 2 else { continue }
            let all = other.keys(key.layer, in: clip)
            guard all.count <= TileStore.mostParts else { continue }
            let parts = all.filter { !wanted($0).isEmpty }
            let usable = !parts.isEmpty && parts.allSatisfy { part in
                guard let tile = tiles[part] else { return false }
                return tile.contents.leads(to: wanted(part))
            }
            guard usable else { continue }
            for part in parts {
                show(part, grid: other, clip: other.rect(part).intersection(clip), frame: frame, in: &plan)
            }
            return true
        }
        return false
    }

    private func showCold(_ key: TileKey, clip: PixelRect, view: InkViewport, in plan: inout FramePlan) {
        var serials = wanted(key).strokes[...]
        // Past the budget only the newest strokes are drawn until the tile is ready.
        if plan.coldNodes > TileStore.coldNodeBudget { serials = serials.suffix(2) }
        for serial in serials {
            guard let shaped = book[serial] else { continue }
            plan.direct.append(DirectDraw(layer: key.layer, serial: serial, clip: clip))
            let bounds = view.projection.pixels(shaped.box)
            let part = bounds.intersection(clip)
            guard !part.isEmpty else { continue }
            let share = Double(part.width) * Double(part.height)
                / (Double(bounds.width) * Double(bounds.height))
            plan.coldNodes += Double(shaped.nodes.count) * share
        }
        guard isLifting else { return }
        for serial in book.floating(touching: key) {
            plan.grounded.append(DirectDraw(layer: key.layer, serial: serial, clip: clip))
        }
    }

    // MARK: Work

    /// What the view still lacks: areas to paint, and tiles ready for the GPU. Wrong tiles come
    /// first, then absent ones, then ones that only lack new strokes, which are drawn directly
    /// anyway. Bitmaps for tiles that are no longer needed are thrown away.
    func work(for view: InkViewport) -> (needed: Set<TileKey>, paint: [TileKey], draw: [TileWork]) {
        let layout = self.layout(for: view, isSettled: true)
        let needed = Set(layout.keys)
        bitmaps = bitmaps.filter { needed.contains($0.key) }
        var paint: [TileKey] = []
        var wrong: [TileWork] = [], absent: [TileWork] = [], behind: [TileWork] = [], last: [TileWork] = []
        for key in layout.keys where !busy.contains(key) {
            let need = wanted(key)
            let tile = tiles[key]
            if let tile {
                if tile.contents == need { continue }
                if tile.contents.leads(to: need) {
                    behind.append(TileWork(key: key, contents: need, baked: tile.contents.strokes.count,
                                           base: tile.texture, bitmap: nil))
                    continue
                }
            }
            var contents = need
            var pixels: [UInt8]?
            if need.isPainted {
                guard let bitmap = bitmaps[key], isUseful(bitmap.contents, for: key) else {
                    bitmaps[key] = nil
                    if !painting.contains(key) { paint.append(key) }
                    continue
                }
                contents = bitmap.contents
                contents.strokes = need.strokes
                pixels = bitmap.pixels
            }
            let work = TileWork(key: key, contents: contents, baked: 0, base: nil, bitmap: pixels)
            if key == layout.overview {
                last.append(work)
            } else if tile == nil {
                absent.append(work)
            } else {
                wrong.append(work)
            }
        }
        return (needed, paint, wrong + absent + behind + last)
    }

    /// A picture that is itself outdated still helps while the tile on screen is older. Without
    /// this, an item that changes on every frame would not move until it stops.
    private func isUseful(_ painted: TileContents, for key: TileKey) -> Bool {
        let need = wanted(key)
        if painted.sharesBase(with: need) { return true }
        guard let tile = tiles[key] else { return false }
        return !tile.contents.sharesBase(with: need)
    }

    /// Returns what the bitmap will show.
    func beginPainting(_ key: TileKey) -> TileContents {
        painting.insert(key)
        return wanted(key)
    }

    func finishPainting(_ key: TileKey, contents: TileContents, pixels: [UInt8]?) {
        painting.remove(key)
        guard let pixels, isUseful(contents, for: key) else { return }
        bitmaps[key] = Bitmap(contents: contents, pixels: pixels)
    }

    /// A texture no frame is reading, or nil when the caller should try again after a frame or
    /// a job ends.
    func acquire(keeping needed: Set<TileKey>, currentFrame: UInt64,
                 completedFrame: UInt64) -> (any MTLTexture)? {
        if let texture = free.popLast() { return texture }
        if let index = retired.firstIndex(where: { $0.frame <= completedFrame }) {
            return retired.remove(at: index).texture
        }
        if textureCount < capacity, let texture = TileStore.makeTexture(device) {
            textureCount += 1
            return texture
        }
        guard retired.isEmpty else { return nil }
        let spare = tiles.filter { !needed.contains($0.key) }
        guard let victim = spare.min(by: { $0.value.lastFrame < $1.value.lastFrame }) else { return nil }
        // It stands in for a tile that is on its way. Once that arrives, this one is free to go.
        if victim.value.lastFrame >= currentFrame, !jobs.isEmpty { return nil }
        tiles[victim.key] = nil
        if victim.value.lastFrame <= completedFrame { return victim.value.texture }
        retired.append((victim.value.texture, victim.value.lastFrame))
        return nil
    }

    func recycle(_ texture: any MTLTexture) {
        free.append(texture)
        trim()
    }

    /// Registers work that has been committed. The ticket identifies it on completion.
    func begin(_ work: TileWork, texture: any MTLTexture) -> Int {
        nextTicket += 1
        jobs[nextTicket] = Job(key: work.key, texture: texture, contents: work.contents, epoch: epoch)
        busy.insert(work.key)
        if work.bitmap != nil { bitmaps[work.key] = nil }
        return nextTicket
    }

    func finish(_ ticket: Int, succeeded: Bool, currentFrame: UInt64) {
        guard let job = jobs.removeValue(forKey: ticket) else { return }
        busy.remove(job.key)
        guard succeeded, job.epoch == epoch, improves(job, currentFrame: currentFrame) else {
            recycle(job.texture)
            return
        }
        retire(job.key)
        tiles[job.key] = Tile(texture: job.texture, contents: job.contents, lastFrame: currentFrame)
        trim()
    }

    private func improves(_ job: Job, currentFrame: UInt64) -> Bool {
        let need = wanted(job.key)
        guard !need.isEmpty else { return false }
        let isRight = job.contents.leads(to: need)
        guard let tile = tiles[job.key] else { return isRight }
        if tile.contents.leads(to: need) {
            return isRight && job.contents.strokes.count >= tile.contents.strokes.count
        }
        // Both are outdated, but the new one less so. Only a tile on screen may stay outdated.
        return isRight || tile.lastFrame >= currentFrame
    }
}
