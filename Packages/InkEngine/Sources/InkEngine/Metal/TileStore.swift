import CoreContracts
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
    var coldNodes = 0.0
}

struct TileWork {
    let key: TileKey
    /// Everything the finished tile shows.
    let contents: [Int]
    /// How many leading entries `base` already shows.
    let baked: Int
    let base: (any MTLTexture)?
}

/// Tile textures and what each one shows. Lives inside the render actor.
///
/// A visible tile is never drawn into: work goes to a spare texture that replaces it when
/// complete. Textures a frame may still be reading wait in `retired` before reuse.
final class TileStore {
    static let memoryLimit = 64 << 20
    /// Textures kept back for work in progress and for the old tier during zooming.
    private static let reserve = 8
    /// Nodes drawn directly per frame for tiles that have never been rendered.
    private static let coldNodeBudget = 60_000.0

    private struct Tile {
        let texture: any MTLTexture
        let contents: [Int]
        var lastFrame: UInt64
    }

    private struct Job {
        let key: TileKey
        let texture: any MTLTexture
        let contents: [Int]
        let epoch: Int
    }

    var book = StrokeBook()

    private let device: any MTLDevice
    private let fixedBytes: Int
    private let tileBytes: Int
    private let capacity: Int
    private var textureCount = 0
    private var tiles: [TileKey: Tile] = [:]
    private var jobs: [Int: Job] = [:]
    private var busy: Set<TileKey> = []
    private var free: [any MTLTexture] = []
    private var retired: [(texture: any MTLTexture, frame: UInt64)] = []
    private var wantedCache: [TileKey: [Int]] = [:]
    private var epoch = 0
    private var nextTicket = 0

    /// `fixedBytes` is texture memory owned elsewhere that counts towards the limit.
    init(device: any MTLDevice, fixedBytes: Int) throws {
        self.device = device
        self.fixedBytes = fixedBytes
        guard let probe = TileStore.makeTexture(device) else { throw InkRendererError.outOfMemory }
        tileBytes = max(probe.allocatedSize, TileKey.side * TileKey.side * 4)
        capacity = (TileStore.memoryLimit - fixedBytes) / tileBytes
        free = [probe]
        textureCount = 1
    }

    var bytes: Int { fixedBytes + textureCount * tileBytes }
    var jobCount: Int { jobs.count }

    private static func makeTexture(_ device: any MTLDevice) -> (any MTLTexture)? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: TileKey.side, height: TileKey.side, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        return device.makeTexture(descriptor: descriptor)
    }

    // MARK: Contents

    private func wanted(_ key: TileKey) -> [Int] {
        if let cached = wantedCache[key] { return cached }
        if wantedCache.count > 4096 { wantedCache.removeAll() }
        let serials = book.serials(touching: key)
        wantedCache[key] = serials
        return serials
    }

    /// Call after `book` changes. Nil means any tile may be affected.
    func pageChanged(in boxes: [SIMD4<Float>]?, currentFrame: UInt64) {
        if let boxes {
            for key in Array(wantedCache.keys) where boxes.contains(where: { boxesTouch($0, key.box) }) {
                wantedCache[key] = nil
            }
        } else {
            wantedCache.removeAll()
        }
        // An outdated tile may stay on screen until its replacement is ready, but must not
        // come back later showing erased strokes.
        for (key, tile) in Array(tiles) {
            let need = wanted(key)
            let hidden = tile.lastFrame < currentFrame
            if need.isEmpty || (hidden && !need.starts(with: tile.contents)) { retire(key) }
        }
    }

    /// Forgets every tile but keeps the textures for reuse.
    func removeAllTiles() {
        epoch += 1
        for key in Array(tiles.keys) { retire(key) }
        wantedCache.removeAll()
    }

    /// Gives the memory back.
    func dropMemory() {
        epoch += 1
        tiles.removeAll()
        free.removeAll()
        retired.removeAll()
        wantedCache.removeAll()
        textureCount = jobs.count
    }

    private func retire(_ key: TileKey) {
        guard let tile = tiles.removeValue(forKey: key) else { return }
        retired.append((tile.texture, tile.lastFrame))
    }

    // MARK: Planning

    /// Tiles that should exist for this view. Uses the sharpest tier that fits in memory.
    func needed(for view: InkViewport) -> (grid: TileGrid, keys: [TileKey]) {
        let area = view.visible
        let ideal = TileGrid.tiers.firstIndex { Double($0) >= view.zoom * 0.999 }
            ?? TileGrid.tiers.count - 1
        var index = ideal
        while true {
            let grid = TileGrid(view, tier: TileGrid.tiers[index])
            let keys = InkLayer.allCases.flatMap { grid.keys($0, in: area) }
                .filter { !wanted($0).isEmpty }
            if index == 0 || keys.count <= capacity - TileStore.reserve { return (grid, keys) }
            index -= 1
        }
    }

    func plan(for view: InkViewport, frame: UInt64) -> FramePlan {
        var plan = FramePlan()
        let area = view.visible
        let (grid, keys) = needed(for: view)
        for key in keys {
            let clip = grid.rect(key).intersection(area)
            guard !clip.isEmpty else { continue }
            if tiles[key] != nil {
                show(key, grid: grid, clip: clip, frame: frame, in: &plan)
            } else if !showOtherTier(key, grid: grid, clip: clip, view: view, frame: frame, in: &plan) {
                showCold(key, clip: clip, view: view, in: &plan)
            }
        }
        return plan
    }

    private func show(_ key: TileKey, grid: TileGrid, clip: PixelRect,
                      frame: UInt64, in plan: inout FramePlan) {
        guard let tile = tiles[key], !clip.isEmpty else { return }
        tiles[key]?.lastFrame = frame
        plan.tiles.append(TileDraw(layer: key.layer, texture: tile.texture, rect: clip,
                                   texelMap: grid.texelMap(key)))
        for serial in missing(from: tile.contents, need: wanted(key)) {
            plan.direct.append(DirectDraw(layer: key.layer, serial: serial, clip: clip))
        }
    }

    /// Strokes on top of everything the tile already shows.
    private func missing(from contents: [Int], need: [Int]) -> [Int] {
        if need.starts(with: contents) { return Array(need.dropFirst(contents.count)) }
        let baked = Set(contents)
        let start = need.lastIndex { baked.contains($0) }.map { $0 + 1 } ?? 0
        return need[start...].filter { book[$0]?.isReplacement == false }
    }

    /// While a new zoom tier renders, the previous one stands in.
    private func showOtherTier(_ key: TileKey, grid: TileGrid, clip: PixelRect, view: InkViewport,
                               frame: UInt64, in plan: inout FramePlan) -> Bool {
        for tier in TileGrid.tiers.reversed() {
            let other = TileGrid(view, tier: tier)
            guard other.density != grid.density else { continue }
            let parts = other.keys(key.layer, in: clip).filter { !wanted($0).isEmpty }
            let usable = !parts.isEmpty && parts.allSatisfy { part in
                guard let tile = tiles[part] else { return false }
                return wanted(part).starts(with: tile.contents)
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
        var serials = wanted(key)[...]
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
    }

    // MARK: Work

    /// Outdated tiles among `keys`: wrong ones first, then absent ones, then ones that only
    /// lack new strokes, which are already drawn directly.
    func work(in keys: [TileKey]) -> [TileWork] {
        var wrong: [TileWork] = [], absent: [TileWork] = [], behind: [TileWork] = []
        for key in keys where !busy.contains(key) {
            let need = wanted(key)
            guard let tile = tiles[key] else {
                absent.append(TileWork(key: key, contents: need, baked: 0, base: nil))
                continue
            }
            if tile.contents == need { continue }
            if need.starts(with: tile.contents) {
                behind.append(TileWork(key: key, contents: need, baked: tile.contents.count,
                                       base: tile.texture))
            } else {
                wrong.append(TileWork(key: key, contents: need, baked: 0, base: nil))
            }
        }
        return wrong + absent + behind
    }

    /// A texture no frame is reading, or nil when the caller should try again after a frame ends.
    func acquire(keeping needed: Set<TileKey>, completedFrame: UInt64) -> (any MTLTexture)? {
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
        tiles[victim.key] = nil
        if victim.value.lastFrame <= completedFrame { return victim.value.texture }
        retired.append((victim.value.texture, victim.value.lastFrame))
        return nil
    }

    func recycle(_ texture: any MTLTexture) { free.append(texture) }

    /// Registers work that has been committed. The ticket identifies it on completion.
    func begin(_ work: TileWork, texture: any MTLTexture) -> Int {
        nextTicket += 1
        jobs[nextTicket] = Job(key: work.key, texture: texture, contents: work.contents, epoch: epoch)
        busy.insert(work.key)
        return nextTicket
    }

    func finish(_ ticket: Int, succeeded: Bool, currentFrame: UInt64) {
        guard let job = jobs.removeValue(forKey: ticket) else { return }
        busy.remove(job.key)
        let need = wanted(job.key)
        let useful = succeeded && job.epoch == epoch && !need.isEmpty
            && (tiles[job.key] != nil || need.starts(with: job.contents))
        guard useful else {
            free.append(job.texture)
            return
        }
        retire(job.key)
        tiles[job.key] = Tile(texture: job.texture, contents: job.contents, lastFrame: currentFrame)
    }
}
