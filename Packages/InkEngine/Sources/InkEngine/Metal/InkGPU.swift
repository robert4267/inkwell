import CoreContracts
import Metal
import simd

/// The Metal objects of one on-screen renderer, plus the encoding of its frames and tiles.
/// Created by the render actor and never handed out of it.
final class InkGPU {
    let painter: InkPainter
    let frameQueue: any MTLCommandQueue
    let tileQueue: any MTLCommandQueue
    let store: TileStore
    let arenas = (0..<RenderSignals.frameSlots).map { _ in InstanceArena() }
    let frameAtlasSide: Int

    private let tileAtlasSide: Int
    private let frameAtlas: any MTLTexture
    private let tileAtlas: any MTLTexture

    /// A small memory limit gets smaller coverage atlases. Those only cost extra passes when a lot
    /// of ink is drawn at once.
    init(memoryLimit: Int) throws {
        painter = try InkPainter()
        let isSmall = memoryLimit < 32 << 20
        frameAtlasSide = isSmall ? 1032 : 2048
        // Room for two or three strokes side by side that each fill a tile.
        tileAtlasSide = isSmall ? 1032 : 1544
        guard let frameQueue = painter.device.makeCommandQueue(),
              let tileQueue = painter.device.makeCommandQueue() else { throw InkRendererError.noDevice }
        guard let frameAtlas = painter.makeAtlas(side: frameAtlasSide),
              let tileAtlas = painter.makeAtlas(side: tileAtlasSide) else { throw InkRendererError.outOfMemory }
        store = try TileStore(device: painter.device,
                              fixedBytes: frameAtlas.allocatedSize + tileAtlas.allocatedSize,
                              memoryLimit: memoryLimit)
        self.frameQueue = frameQueue
        self.tileQueue = tileQueue
        self.frameAtlas = frameAtlas
        self.tileAtlas = tileAtlas
    }

    /// Bottom to top: desk, paper, under tiles, highlighter strokes, ink tiles, ink strokes.
    func encodeFrame(_ plan: FramePlan, strokes: StrokeBatcher, view: InkViewport, paper: Paper,
                     into target: any MTLTexture, arena: InstanceArena,
                     commands: any MTLCommandBuffer) -> Bool {
        let upload = arena.upload(strokes, device: painter.device)
        let batches = upload == nil ? [] : strokes.batches
        let dark = paper.isDark
        if let upload, let first = batches.first {
            painter.encodeCoverage(first, of: strokes, upload: upload, atlas: frameAtlas, commands: commands)
        }
        guard var encoder = painter.pass(on: target, clear: InkPalette.desk(paper), commands: commands)
        else { return false }
        painter.fillPaper(view.visible, paper: paper, target: view.target, encoder: encoder)
        painter.draw(plan.tiles, layer: .under, target: view.target, encoder: encoder)

        var inkTilesDrawn = false
        for (index, batch) in batches.enumerated() {
            guard let upload else { break }
            if index > 0 {
                encoder.endEncoding()
                painter.encodeCoverage(batch, of: strokes, upload: upload, atlas: frameAtlas, commands: commands)
                guard let next = painter.pass(on: target, clear: nil, commands: commands) else { return false }
                encoder = next
            }
            let split = min(max(strokes.inkStart, batch.composites.lowerBound), batch.composites.upperBound)
            painter.composite(batch.composites.lowerBound..<split, layer: .under, dark: dark, upload: upload,
                              atlas: frameAtlas, target: view.target, encoder: encoder)
            if split < batch.composites.upperBound, !inkTilesDrawn {
                painter.draw(plan.tiles, layer: .ink, target: view.target, encoder: encoder)
                inkTilesDrawn = true
            }
            painter.composite(split..<batch.composites.upperBound, layer: .ink, dark: dark, upload: upload,
                              atlas: frameAtlas, target: view.target, encoder: encoder)
        }
        if !inkTilesDrawn {
            painter.draw(plan.tiles, layer: .ink, target: view.target, encoder: encoder)
        }
        encoder.endEncoding()
        return true
    }

    /// Renders `work` into a texture nothing else is using.
    func encodeTile(_ work: TileWork, paper: Paper, into texture: any MTLTexture,
                    commands: any MTLCommandBuffer) -> Bool {
        let whole = PixelRect(x0: 0, y0: 0, x1: TileKey.side, y1: TileKey.side)
        var strokes = StrokeBatcher(atlasSide: tileAtlasSide)
        for serial in work.contents.strokes.dropFirst(work.baked) {
            guard let shaped = store.book[serial] else { continue }
            strokes.add(shaped, color: InkPalette.strokeColor(shaped.stroke.style, on: paper),
                        projection: work.key.projection, clip: whole)
        }
        var clear: SIMD4<Float>? = work.key.layer == .under ? InkPalette.fill(paper) : SIMD4(0, 0, 0, 0)
        if let base = work.base {
            guard let blit = commands.makeBlitCommandEncoder() else { return false }
            blit.copy(from: base, to: texture)
            blit.endEncoding()
            clear = nil
        } else if let bitmap = work.bitmap {
            guard painter.encodeUpload(bitmap, into: texture, commands: commands) else { return false }
            clear = nil
        }
        return painter.paint(strokes, layer: work.key.layer, dark: paper.isDark, clear: clear,
                             into: texture, atlas: tileAtlas, commands: commands)
    }
}
