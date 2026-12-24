import CoreContracts
import CoreGraphics
import Dispatch
import Metal

/// Draws small pictures of whole pages. It shares nothing with the on-screen renderers, so it
/// never delays a frame or replaces a tile.
public actor InkThumbnailer {
    private static let atlasSide = 1032
    private static let largestSide = 4096
    /// Nodes per command buffer, which bounds the memory a dense page needs.
    private static let nodesPerPass = 60_000

    private let queue = DispatchSerialQueue(label: "app.inkwell.thumbnails", qos: .userInitiated,
                                            autoreleaseFrequency: .workItem)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let shaper: any StrokeShaping
    private let backdrop: (any BackdropDrawing)?
    /// Made on first use, because building the pipelines takes a moment.
    private var tools: (painter: InkPainter, commands: any MTLCommandQueue)?

    public init(shaper: any StrokeShaping, backdrop: (any BackdropDrawing)? = nil) {
        self.shaper = shaper
        self.backdrop = backdrop
    }

    /// The whole page with paper, template, items and ink. `maxPixelSize` is the longer side.
    /// Textures exist only while this runs: 1 MB plus 4 bytes per pixel.
    public func thumbnail(of page: PageDocument, maxPixelSize: Int) async throws -> InkSnapshot {
        try Task.checkCancellation()
        let longest = Double(max(page.size.width, page.size.height, 1))
        let scale = Double(min(max(maxPixelSize, 1), InkThumbnailer.largestSide)) / longest
        let width = max(1, Int((Double(page.size.width) * scale).rounded()))
        let height = max(1, Int((Double(page.size.height) * scale).rounded()))
        let projection = InkProjection(scale: scale, offset: .zero)
        let whole = PixelRect(x0: 0, y0: 0, x1: width, y1: height)
        let dark = page.paper.isDark

        let (painter, queue) = try prepare()
        guard let target = painter.makeTarget(width: width, height: height),
              let atlas = painter.makeAtlas(side: InkThumbnailer.atlasSide),
              var commands = queue.makeCommandBuffer() else { throw InkRendererError.outOfMemory }

        var strokes = StrokeBatcher(atlasSide: InkThumbnailer.atlasSide)
        if let backdrop, backdrop.hasContent(page, hiding: []) {
            guard let pixels = BackdropPainter.paint(page, hiding: [], drawing: backdrop, projection: projection,
                                                     width: width, height: height),
                  painter.encodeUpload(pixels, into: target, commands: commands)
            else { throw InkRendererError.outOfMemory }
        } else {
            guard painter.paint(strokes, layer: .under, dark: dark, clear: InkPalette.fill(page.paper),
                                into: target, atlas: atlas, commands: commands)
            else { throw InkRendererError.outOfMemory }
        }

        for layer in InkLayer.allCases {
            for stroke in page.strokes where stroke.style.tool.rendersUnderInk == (layer == .under) {
                strokes.add(ShapedStroke(stroke, shaper: shaper),
                            color: InkPalette.strokeColor(stroke.style, on: page.paper),
                            projection: projection, clip: whole)
                guard strokes.nodes.count > InkThumbnailer.nodesPerPass else { continue }
                guard painter.paint(strokes, layer: layer, dark: dark, clear: nil, into: target,
                                    atlas: atlas, commands: commands) else { throw InkRendererError.outOfMemory }
                try await run(commands)
                try Task.checkCancellation()
                guard let next = queue.makeCommandBuffer() else { throw InkRendererError.outOfMemory }
                commands = next
                strokes = StrokeBatcher(atlasSide: InkThumbnailer.atlasSide)
            }
            guard painter.paint(strokes, layer: layer, dark: dark, clear: nil, into: target,
                                atlas: atlas, commands: commands) else { throw InkRendererError.outOfMemory }
            strokes = StrokeBatcher(atlasSide: InkThumbnailer.atlasSide)
        }
        guard let readback = painter.encodeReadback(of: target, commands: commands)
        else { throw InkRendererError.outOfMemory }
        try await run(commands)
        return readback.snapshot()
    }

    private func prepare() throws -> (painter: InkPainter, commands: any MTLCommandQueue) {
        if let tools { return tools }
        let painter = try InkPainter()
        guard let commands = painter.device.makeCommandQueue() else { throw InkRendererError.noDevice }
        let made = (painter: painter, commands: commands)
        tools = made
        return made
    }

    private func run(_ commands: any MTLCommandBuffer) async throws {
        let (results, finish) = AsyncStream.makeStream(of: Result<Void, any Error>.self)
        commands.addCompletedHandler { @Sendable done in
            finish.yield(done.error.map { .failure($0) } ?? .success(()))
            finish.finish()
        }
        commands.commit()
        for await result in results { try result.get() }
    }
}
