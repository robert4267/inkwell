import CoreContracts
import Foundation
import Metal
import simd

public enum InkRendererError: Error {
    case noDevice
    case outOfMemory
    case tileRenderingFailed
}

/// One frame's instance data. Reused once the GPU has finished with it.
final class InstanceArena {
    struct Upload {
        let buffer: any MTLBuffer
        let compositeOffset: Int
    }

    private var buffer: (any MTLBuffer)?

    func upload(_ batcher: StrokeBatcher, device: any MTLDevice) -> Upload? {
        let nodeBytes = batcher.nodes.count * MemoryLayout<InkNodeGPU>.stride
        let compositeOffset = (nodeBytes + 255) / 256 * 256
        let total = compositeOffset + batcher.composites.count * MemoryLayout<CompositeInstance>.stride
        guard nodeBytes > 0 else { return nil }
        if (buffer?.length ?? 0) < total {
            buffer = device.makeBuffer(length: max(total + total / 2, 64 << 10), options: .storageModeShared)
        }
        guard let buffer else { return nil }
        batcher.nodes.withUnsafeBytes { bytes in
            if let base = bytes.baseAddress {
                buffer.contents().copyMemory(from: base, byteCount: bytes.count)
            }
        }
        batcher.composites.withUnsafeBytes { bytes in
            if let base = bytes.baseAddress {
                buffer.contents().advanced(by: compositeOffset)
                    .copyMemory(from: base, byteCount: bytes.count)
            }
        }
        return Upload(buffer: buffer, compositeOffset: compositeOffset)
    }
}

/// Every Metal object, plus the encoding that uses them. Created by the render actor and
/// never handed out of it.
final class InkGPU {
    let device: any MTLDevice
    let frameQueue: any MTLCommandQueue
    let tileQueue: any MTLCommandQueue
    let store: TileStore
    let arenas = (0..<RenderSignals.frameSlots).map { _ in InstanceArena() }

    private let frameAtlas: any MTLTexture
    private let tileAtlas: any MTLTexture
    private let coverage: any MTLRenderPipelineState
    private let fill: any MTLRenderPipelineState
    private let strokeOver: any MTLRenderPipelineState
    private let strokeMultiply: any MTLRenderPipelineState
    private let tileOver: any MTLRenderPipelineState
    private let tileMultiply: any MTLRenderPipelineState

    private enum Blend { case none, largest, over, multiply }

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              let frameQueue = device.makeCommandQueue(),
              let tileQueue = device.makeCommandQueue() else { throw InkRendererError.noDevice }
        let library = try device.makeDefaultLibrary(bundle: .module)

        func pipeline(_ vertex: String, _ fragment: String, _ blend: Blend) throws -> any MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "\(fragment) \(blend)"
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            if let color = descriptor.colorAttachments[0] {
                color.pixelFormat = blend == .largest ? .r8Unorm : .bgra8Unorm
                color.isBlendingEnabled = blend != .none
                switch blend {
                case .none:
                    break
                case .largest:
                    color.rgbBlendOperation = .max
                    color.alphaBlendOperation = .max
                    color.sourceRGBBlendFactor = .one
                    color.destinationRGBBlendFactor = .one
                    color.sourceAlphaBlendFactor = .one
                    color.destinationAlphaBlendFactor = .one
                case .over, .multiply:
                    color.sourceRGBBlendFactor = blend == .over ? .one : .destinationColor
                    color.destinationRGBBlendFactor = .oneMinusSourceAlpha
                    color.sourceAlphaBlendFactor = .one
                    color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                }
            }
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        coverage = try pipeline("coverageVertex", "coverageFragment", .largest)
        fill = try pipeline("quadVertex", "fillFragment", .none)
        strokeOver = try pipeline("compositeVertex", "compositeFragment", .over)
        strokeMultiply = try pipeline("compositeVertex", "compositeFragment", .multiply)
        tileOver = try pipeline("quadVertex", "tileFragment", .over)
        tileMultiply = try pipeline("quadVertex", "tileFragment", .multiply)

        let atlas = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm, width: StrokeBatcher.atlasSide, height: StrokeBatcher.atlasSide,
            mipmapped: false)
        atlas.usage = [.renderTarget, .shaderRead]
        atlas.storageMode = .private
        guard let frameAtlas = device.makeTexture(descriptor: atlas),
              let tileAtlas = device.makeTexture(descriptor: atlas) else {
            throw InkRendererError.outOfMemory
        }
        store = try TileStore(device: device,
                              fixedBytes: frameAtlas.allocatedSize + tileAtlas.allocatedSize)
        self.device = device
        self.frameQueue = frameQueue
        self.tileQueue = tileQueue
        self.frameAtlas = frameAtlas
        self.tileAtlas = tileAtlas
    }

    // MARK: Frames

    /// Bottom to top: desk, paper, highlighter tiles and strokes, ink tiles and strokes.
    func encodeFrame(_ plan: FramePlan, strokes: StrokeBatcher, view: InkViewport, paper: PaperColor,
                     into target: any MTLTexture, arena: InstanceArena,
                     commands: any MTLCommandBuffer) -> Bool {
        let upload = arena.upload(strokes, device: device)
        let batches = upload == nil ? [] : strokes.batches
        let dark = InkPalette.paper(paper).isDark
        if let upload, let first = batches.first {
            encodeCoverage(first, of: strokes, upload: upload, atlas: frameAtlas, commands: commands)
        }
        guard var encoder = pass(on: target, clear: InkPalette.paper(paper).desk, commands: commands) else { return false }
        if !view.visible.isEmpty {
            var paperQuad = QuadUniforms(rect: view.visible.simd, params: InkPalette.paper(paper).color,
                                         target: view.target)
            encoder.setRenderPipelineState(fill)
            encoder.setVertexBytes(&paperQuad, length: MemoryLayout<QuadUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&paperQuad, length: MemoryLayout<QuadUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        draw(plan.tiles, layer: .highlighter, dark: dark, target: view.target, encoder: encoder)

        var inkTilesDrawn = false
        for (index, batch) in batches.enumerated() {
            guard let upload else { break }
            if index > 0 {
                encoder.endEncoding()
                encodeCoverage(batch, of: strokes, upload: upload, atlas: frameAtlas, commands: commands)
                guard let next = pass(on: target, clear: nil, commands: commands) else { return false }
                encoder = next
            }
            let split = min(max(strokes.inkStart, batch.composites.lowerBound), batch.composites.upperBound)
            composite(batch.composites.lowerBound..<split, layer: .highlighter, dark: dark, upload: upload,
                      atlas: frameAtlas, target: view.target, encoder: encoder)
            if split < batch.composites.upperBound, !inkTilesDrawn {
                draw(plan.tiles, layer: .ink, dark: dark, target: view.target, encoder: encoder)
                inkTilesDrawn = true
            }
            composite(split..<batch.composites.upperBound, layer: .ink, dark: dark, upload: upload,
                      atlas: frameAtlas, target: view.target, encoder: encoder)
        }
        if !inkTilesDrawn {
            draw(plan.tiles, layer: .ink, dark: dark, target: view.target, encoder: encoder)
        }
        encoder.endEncoding()
        return true
    }

    // MARK: Tiles

    /// Renders `work` into a texture nothing else is using.
    func encodeTile(_ work: TileWork, paper: PaperColor, into texture: any MTLTexture,
                    commands: any MTLCommandBuffer) -> Bool {
        let layer = work.key.layer
        let dark = InkPalette.paper(paper).isDark
        let whole = PixelRect(x0: 0, y0: 0, x1: TileKey.side, y1: TileKey.side)
        var strokes = StrokeBatcher()
        for serial in work.contents.dropFirst(work.baked) {
            guard let shaped = store.book[serial] else { continue }
            strokes.add(shaped, color: InkPalette.strokeColor(shaped.stroke.style, on: paper),
                        projection: work.key.projection, clip: whole)
        }
        let upload = InstanceArena().upload(strokes, device: device)
        if upload == nil && !strokes.batches.isEmpty { return false }

        // On light paper a highlighter tile is an opaque filter: white leaves paper unchanged, and
        // multiplying strokes into it gives the same result as multiplying them onto the page.
        var clear: SIMD4<Float>? = layer == .highlighter && !dark
            ? SIMD4(1, 1, 1, 1) : SIMD4(0, 0, 0, 0)
        if let base = work.base {
            guard let blit = commands.makeBlitCommandEncoder() else { return false }
            blit.copy(from: base, to: texture)
            blit.endEncoding()
            clear = nil
        } else if strokes.batches.isEmpty {
            guard let encoder = pass(on: texture, clear: clear, commands: commands) else { return false }
            encoder.endEncoding()
        }
        guard let upload else { return true }
        let target = SIMD4<Float>(Float(TileKey.side), Float(TileKey.side), 0, 0)
        for batch in strokes.batches {
            encodeCoverage(batch, of: strokes, upload: upload, atlas: tileAtlas, commands: commands)
            guard let encoder = pass(on: texture, clear: clear, commands: commands) else { return false }
            clear = nil
            composite(batch.composites, layer: layer, dark: dark, upload: upload,
                      atlas: tileAtlas, target: target, encoder: encoder)
            encoder.endEncoding()
        }
        return true
    }

    // MARK: Passes

    private func pass(on texture: any MTLTexture, clear: SIMD4<Float>?,
                      commands: any MTLCommandBuffer) -> (any MTLRenderCommandEncoder)? {
        let descriptor = MTLRenderPassDescriptor()
        if let attachment = descriptor.colorAttachments[0] {
            attachment.texture = texture
            attachment.storeAction = .store
            attachment.loadAction = clear == nil ? .load : .clear
            if let clear {
                attachment.clearColor = MTLClearColor(red: Double(clear.x), green: Double(clear.y),
                                                      blue: Double(clear.z), alpha: Double(clear.w))
            }
        }
        return commands.makeRenderCommandEncoder(descriptor: descriptor)
    }

    private func encodeCoverage(_ batch: StrokeBatcher.Batch, of strokes: StrokeBatcher,
                                upload: InstanceArena.Upload, atlas: any MTLTexture,
                                commands: any MTLCommandBuffer) {
        guard let encoder = pass(on: atlas, clear: SIMD4(0, 0, 0, 0), commands: commands) else { return }
        encoder.setRenderPipelineState(coverage)
        encoder.setVertexBuffer(upload.buffer, offset: 0, index: 0)
        var bound = -1
        for draw in strokes.draws[batch.draws] {
            if draw.uniforms != bound {
                bound = draw.uniforms
                var uniforms = strokes.uniforms[bound]
                encoder.setVertexBytes(&uniforms, length: MemoryLayout<CoverageUniforms>.stride, index: 1)
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<CoverageUniforms>.stride, index: 0)
            }
            // An offset instead of a base instance, which the simulator's GPU family lacks.
            encoder.setVertexBufferOffset(draw.firstNode * MemoryLayout<InkNodeGPU>.stride, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                                   instanceCount: draw.segments)
        }
        encoder.endEncoding()
    }

    private func composite(_ range: Range<Int>, layer: InkLayer, dark: Bool, upload: InstanceArena.Upload,
                           atlas: any MTLTexture, target: SIMD4<Float>, encoder: any MTLRenderCommandEncoder) {
        guard !range.isEmpty else { return }
        var size = target
        encoder.setRenderPipelineState(layer == .highlighter && !dark ? strokeMultiply : strokeOver)
        encoder.setVertexBuffer(
            upload.buffer,
            offset: upload.compositeOffset + range.lowerBound * MemoryLayout<CompositeInstance>.stride,
            index: 0)
        encoder.setVertexBytes(&size, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
        encoder.setFragmentTexture(atlas, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                               instanceCount: range.count)
    }

    private func draw(_ tiles: [TileDraw], layer: InkLayer, dark: Bool, target: SIMD4<Float>,
                      encoder: any MTLRenderCommandEncoder) {
        encoder.setRenderPipelineState(layer == .highlighter && !dark ? tileMultiply : tileOver)
        for tile in tiles where tile.layer == layer {
            var quad = QuadUniforms(rect: tile.rect.simd, params: tile.texelMap, target: target)
            encoder.setVertexBytes(&quad, length: MemoryLayout<QuadUniforms>.stride, index: 0)
            encoder.setFragmentTexture(tile.texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
    }
}
