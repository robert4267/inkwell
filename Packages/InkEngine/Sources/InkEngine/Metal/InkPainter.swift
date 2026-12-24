import CoreContracts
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

/// Pixels on their way back from the GPU. Read them once the command buffer has completed.
struct Readback {
    let buffer: any MTLBuffer
    let width: Int
    let height: Int
    let rowBytes: Int

    func snapshot() -> InkSnapshot {
        var pixels: [UInt8] = []
        pixels.reserveCapacity(width * height * 4)
        let raw = UnsafeRawBufferPointer(start: buffer.contents(), count: rowBytes * height)
        for y in 0..<height {
            pixels.append(contentsOf: raw[(y * rowBytes)..<(y * rowBytes + width * 4)])
        }
        return InkSnapshot(width: width, height: height, pixels: pixels)
    }
}

/// The pipelines and passes shared by frames, tiles and thumbnails. Lives inside one actor.
final class InkPainter {
    let device: any MTLDevice

    private let coverage: any MTLRenderPipelineState
    private let fill: any MTLRenderPipelineState
    private let strokeOver: any MTLRenderPipelineState
    private let strokeMultiply: any MTLRenderPipelineState
    private let tileOver: any MTLRenderPipelineState
    private let tileOpaque: any MTLRenderPipelineState

    private enum Blend { case none, largest, over, multiply }

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw InkRendererError.noDevice }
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
        tileOpaque = try pipeline("quadVertex", "opaqueTileFragment", .none)
        self.device = device
    }

    // MARK: Textures

    func makeAtlas(side: Int) -> (any MTLTexture)? {
        makeTarget(width: side, height: side, format: .r8Unorm)
    }

    func makeTarget(width: Int, height: Int, format: MTLPixelFormat = .bgra8Unorm) -> (any MTLTexture)? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        return device.makeTexture(descriptor: descriptor)
    }

    /// Copies pixels painted by the CPU into the whole texture.
    func encodeUpload(_ pixels: [UInt8], into texture: any MTLTexture,
                      commands: any MTLCommandBuffer) -> Bool {
        let rowBytes = texture.width * 4
        let count = rowBytes * texture.height
        guard pixels.count == count,
              let buffer = device.makeBuffer(length: count, options: .storageModeShared),
              let blit = commands.makeBlitCommandEncoder() else { return false }
        pixels.withUnsafeBytes { bytes in
            if let base = bytes.baseAddress {
                buffer.contents().copyMemory(from: base, byteCount: bytes.count)
            }
        }
        blit.copy(from: buffer, sourceOffset: 0, sourceBytesPerRow: rowBytes, sourceBytesPerImage: count,
                  sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1),
                  to: texture, destinationSlice: 0, destinationLevel: 0,
                  destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.endEncoding()
        return true
    }

    func encodeReadback(of texture: any MTLTexture, commands: any MTLCommandBuffer) -> Readback? {
        let width = texture.width
        let height = texture.height
        // Linear textures need aligned rows.
        let rowBytes = (width * 4 + 255) / 256 * 256
        guard let buffer = device.makeBuffer(length: rowBytes * height, options: .storageModeShared),
              let blit = commands.makeBlitCommandEncoder() else { return nil }
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0,
                  sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: width, height: height, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: rowBytes,
                  destinationBytesPerImage: rowBytes * height)
        blit.endEncoding()
        return Readback(buffer: buffer, width: width, height: height, rowBytes: rowBytes)
    }

    // MARK: Passes

    /// Draws strokes of one layer into a whole texture. A nil `clear` keeps what is there.
    func paint(_ strokes: StrokeBatcher, layer: InkLayer, dark: Bool, clear: SIMD4<Float>?,
               into texture: any MTLTexture, atlas: any MTLTexture, commands: any MTLCommandBuffer) -> Bool {
        var clear = clear
        guard !strokes.batches.isEmpty else {
            guard let clear else { return true }
            guard let encoder = pass(on: texture, clear: clear, commands: commands) else { return false }
            encoder.endEncoding()
            return true
        }
        guard let upload = InstanceArena().upload(strokes, device: device) else { return false }
        let target = SIMD4<Float>(Float(texture.width), Float(texture.height), 0, 0)
        for batch in strokes.batches {
            encodeCoverage(batch, of: strokes, upload: upload, atlas: atlas, commands: commands)
            guard let encoder = pass(on: texture, clear: clear, commands: commands) else { return false }
            clear = nil
            composite(batch.composites, layer: layer, dark: dark, upload: upload,
                      atlas: atlas, target: target, encoder: encoder)
            encoder.endEncoding()
        }
        return true
    }

    func pass(on texture: any MTLTexture, clear: SIMD4<Float>?,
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

    func encodeCoverage(_ batch: StrokeBatcher.Batch, of strokes: StrokeBatcher,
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

    /// Highlighter multiplies on light paper and is blended over on dark paper.
    func composite(_ range: Range<Int>, layer: InkLayer, dark: Bool, upload: InstanceArena.Upload,
                   atlas: any MTLTexture, target: SIMD4<Float>, encoder: any MTLRenderCommandEncoder) {
        guard !range.isEmpty else { return }
        var size = target
        encoder.setRenderPipelineState(layer == .under && !dark ? strokeMultiply : strokeOver)
        encoder.setVertexBuffer(
            upload.buffer,
            offset: upload.compositeOffset + range.lowerBound * MemoryLayout<CompositeInstance>.stride,
            index: 0)
        encoder.setVertexBytes(&size, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
        encoder.setFragmentTexture(atlas, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                               instanceCount: range.count)
    }

    func fillPaper(_ rect: PixelRect, paper: Paper, target: SIMD4<Float>, encoder: any MTLRenderCommandEncoder) {
        guard !rect.isEmpty else { return }
        var quad = QuadUniforms(rect: rect.simd, params: InkPalette.fill(paper), target: target)
        encoder.setRenderPipelineState(fill)
        encoder.setVertexBytes(&quad, length: MemoryLayout<QuadUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&quad, length: MemoryLayout<QuadUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    func draw(_ tiles: [TileDraw], layer: InkLayer, target: SIMD4<Float>, encoder: any MTLRenderCommandEncoder) {
        encoder.setRenderPipelineState(layer == .under ? tileOpaque : tileOver)
        for tile in tiles where tile.layer == layer {
            var quad = QuadUniforms(rect: tile.rect.simd, params: tile.texelMap, target: target)
            encoder.setVertexBytes(&quad, length: MemoryLayout<QuadUniforms>.stride, index: 0)
            encoder.setFragmentTexture(tile.texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
    }
}
