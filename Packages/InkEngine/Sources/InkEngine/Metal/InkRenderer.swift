import CoreContracts
import CoreGraphics
import Dispatch
import Metal
import QuartzCore

/// Pixels read back from an offscreen frame: BGRA, no row padding.
public struct InkSnapshot: Sendable {
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]
}

/// Draws one page. Everything runs on a private serial queue, so neither the main thread nor
/// a live frame ever waits for the other's work.
public actor InkRenderer: InkRendering {
    private static let tilesInFlight = 4
    private static let tileSlice = Duration.milliseconds(3)
    private static let toleratedFailures = 3

    private let queue = DispatchSerialQueue(label: "app.inkwell.render", qos: .userInteractive,
                                            autoreleaseFrequency: .workItem)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let gpu: InkGPU
    private let shaper: any StrokeShaping
    private let mailbox: LiveInkMailbox
    private let counters: PerformanceCounters
    private let signals = RenderSignals()
    private let meter = FrameMeter()

    private var layer: CAMetalLayer?
    private var pixelWidth = 0
    private var pixelHeight = 0
    private var scale: CGFloat = 1
    private var transform = PageTransform.identity
    private var pageID: PageID?
    private var pageSize = CGSize.zero
    private var paper = Paper()
    private var isActive = true
    private var submittedFrame: UInt64 = 0
    private var tileFailures = 0
    private var idleCheckScheduled = false
    private var tileWaiters: [CheckedContinuation<Void, Never>] = []
    private var liveCache: (generation: UInt64, shaped: ShapedStroke)?

    public init(shaper: any StrokeShaping, mailbox: LiveInkMailbox, counters: PerformanceCounters) throws {
        gpu = try InkGPU()
        self.shaper = shaper
        self.mailbox = mailbox
        self.counters = counters
    }

    // MARK: Page and view

    public func setPage(_ page: PageDocument, change: PageChange) {
        if page.id != pageID || page.paper != paper { gpu.store.removeAllTiles() }
        pageID = page.id
        pageSize = page.size
        paper = page.paper
        tileFailures = 0
        let boxes = gpu.store.book.update(to: page, change: change, shaper: shaper)
        gpu.store.pageChanged(in: boxes, currentFrame: submittedFrame)
        // Tiles first, so erased ink is usually gone by the very next frame.
        requestTiles()
        requestFrame()
    }

    public func setTransform(_ transform: PageTransform) {
        guard transform != self.transform else { return }
        self.transform = transform
        requestFrame()
        requestTiles()
    }

    // Slice 2 fills these in.
    public func setFloating(_ ink: FloatingInk?) {}
    public func setHidden(_ items: Set<ItemID>) {}

    public func resize(to pixelSize: CGSize, scale: CGFloat) {
        pixelWidth = max(0, Int(pixelSize.width.rounded()))
        pixelHeight = max(0, Int(pixelSize.height.rounded()))
        self.scale = max(scale, 0.5)
        tileFailures = 0
        if let layer, pixelWidth > 0, pixelHeight > 0 {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.drawableSize = CGSize(width: pixelWidth, height: pixelHeight)
            CATransaction.commit()
        }
        requestFrame()
        requestTiles()
    }

    // MARK: Ordered calls from the main thread

    // Separate tasks may reach an actor out of order. These keep the order they were called in.

    public nonisolated func enqueuePage(_ page: PageDocument, change: PageChange) {
        queue.async { self.assumeIsolated { $0.setPage(page, change: change) } }
    }

    public nonisolated func enqueueTransform(_ transform: PageTransform) {
        queue.async { self.assumeIsolated { $0.setTransform(transform) } }
    }

    nonisolated func enqueueResize(to pixelSize: CGSize, scale: CGFloat) {
        queue.async { self.assumeIsolated { $0.resize(to: pixelSize, scale: scale) } }
    }

    nonisolated func enqueueActive(_ active: Bool) {
        queue.async { self.assumeIsolated { $0.setActive(active) } }
    }

    nonisolated func enqueueMemoryWarning() {
        queue.async { self.assumeIsolated { $0.dropTiles() } }
    }

    /// Takes over the layer. The caller must not touch its Metal properties afterwards.
    nonisolated func attach(layer: CAMetalLayer) {
        // CAMetalLayer is not Sendable. This is the only object that crosses to the render
        // queue, it crosses once, and from then on only this actor uses its Metal side.
        nonisolated(unsafe) let handedOver = layer
        queue.async { self.assumeIsolated { $0.adopt(handedOver) } }
    }

    private func adopt(_ layer: CAMetalLayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.device = gpu.device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        // With two, one is on screen and the other waits its turn there, so the next frame can
        // miss a refresh and the rate halves.
        layer.maximumDrawableCount = 3
        layer.presentsWithTransaction = false
        if pixelWidth > 0, pixelHeight > 0 {
            layer.drawableSize = CGSize(width: pixelWidth, height: pixelHeight)
        }
        CATransaction.commit()
        self.layer = layer
        requestFrame()
    }

    private func setActive(_ active: Bool) {
        isActive = active
        guard active else { return }
        tileFailures = 0
        requestFrame()
        requestTiles()
    }

    private func dropTiles() {
        gpu.store.dropMemory()
        publishMemory()
        requestFrame()
        requestTiles()
    }

    // MARK: Frames

    /// Safe from any thread. Requests made before the next frame starts are merged.
    public nonisolated func requestFrame() {
        guard signals.requestFrame() else { return }
        queue.async { self.assumeIsolated { $0.renderFrame() } }
    }

    private func renderFrame() {
        signals.beginFrame()
        guard isActive, let layer, pixelWidth > 0, pixelHeight > 0,
              let slot = signals.acquireSlot() else { return }
        let presented = present(on: layer, slot: slot)
        if presented {
            requestTiles()
            scheduleIdleCheck()
        } else {
            _ = signals.release(slot)
            queue.asyncAfter(deadline: .now() + .milliseconds(16)) { self.requestFrame() }
        }
    }

    private func present(on layer: CAMetalLayer, slot: Int) -> Bool {
        let view = viewport(width: pixelWidth, height: pixelHeight, scale: scale)
        let frame = submittedFrame + 1
        let plan = gpu.store.plan(for: view, frame: frame)
        guard let drawable = layer.nextDrawable(),
              let commands = gpu.frameQueue.makeCommandBuffer() else { return false }
        // The newest pencil position is read only now, after any wait for the drawable.
        let strokes = collectStrokes(plan, view: view)
        guard gpu.encodeFrame(plan, strokes: strokes, view: view, paper: paper, into: drawable.texture,
                              arena: gpu.arenas[slot], commands: commands) else { return false }
        commands.addCompletedHandler { @Sendable [signals, meter, counters] done in
            meter.record(at: CACurrentMediaTime(),
                         gpuMilliseconds: max(0, done.gpuEndTime - done.gpuStartTime) * 1000,
                         into: counters)
            if signals.complete(frame: frame) { self.requestTiles() }
            if signals.release(slot) { self.requestFrame() }
        }
        commands.present(drawable)
        commands.commit()
        submittedFrame = frame
        return true
    }

    private func viewport(width: Int, height: Int, scale: CGFloat) -> InkViewport {
        InkViewport(width: width, height: height, scale: scale, transform: transform, pageSize: pageSize)
    }

    /// Strokes drawn directly this frame: finished ones that tiles lack, then the live one.
    private func collectStrokes(_ plan: FramePlan, view: InkViewport) -> StrokeBatcher {
        let live = shapeLiveStroke()
        var strokes = StrokeBatcher()
        for layer in InkLayer.allCases {
            if layer == .ink { strokes.beginInk() }
            for item in plan.direct where item.layer == layer {
                guard let shaped = gpu.store.book[item.serial] else { continue }
                strokes.add(shaped, color: InkPalette.strokeColor(shaped.stroke.style, on: paper),
                            projection: view.projection, clip: item.clip)
            }
            if let live, live.layer == layer {
                strokes.add(live, color: InkPalette.strokeColor(live.stroke.style, on: paper),
                            projection: view.projection, clip: view.visible)
            }
        }
        return strokes
    }

    private func shapeLiveStroke() -> ShapedStroke? {
        guard let live = mailbox.latest() else {
            liveCache = nil
            return nil
        }
        if gpu.store.book.contains(live.id) {
            mailbox.clear(live.id)
            liveCache = nil
            return nil
        }
        if let cached = liveCache, cached.generation == live.generation, cached.shaped.stroke.id == live.id {
            return cached.shaped
        }
        let points = live.committed + live.pendingEstimates + live.predicted
        let shaped = ShapedStroke(Stroke(id: live.id, style: live.style, points: points), shaper: shaper)
        liveCache = (live.generation, shaped)
        return shaped
    }

    private func scheduleIdleCheck() {
        guard !idleCheckScheduled else { return }
        idleCheckScheduled = true
        queue.asyncAfter(deadline: .now() + .milliseconds(600)) {
            self.assumeIsolated { $0.checkIdle() }
        }
    }

    private func checkIdle() {
        idleCheckScheduled = false
        if !meter.settle(at: CACurrentMediaTime(), into: counters) { scheduleIdleCheck() }
    }

    // MARK: Tiles

    private nonisolated func requestTiles() {
        guard signals.requestTiles() else { return }
        queue.async { self.assumeIsolated { $0.renderTiles() } }
    }

    private func renderTiles() {
        signals.beginTiles()
        guard isActive, layer != nil, pixelWidth > 0, pixelHeight > 0 else { return }
        startTiles(for: viewport(width: pixelWidth, height: pixelHeight, scale: scale), sliced: true)
        publishMemory()
    }

    /// Starts as many tiles as allowed. A sliced turn ends early when a frame is waiting or
    /// its time is up. The rest continues from later turns.
    private func startTiles(for view: InkViewport, sliced: Bool) {
        guard tileFailures < InkRenderer.toleratedFailures else { return }
        let start = ContinuousClock.now
        let keys = gpu.store.needed(for: view).keys
        let needed = Set(keys)
        for (index, work) in gpu.store.work(in: keys).enumerated() {
            if gpu.store.jobCount >= InkRenderer.tilesInFlight { return }
            if sliced, index > 0,
               signals.isFramePending || start.duration(to: .now) > InkRenderer.tileSlice {
                requestTiles()
                return
            }
            // Set before reading the completed frame, so a frame ending in between still wakes us.
            signals.setStarved(true)
            guard let texture = gpu.store.acquire(keeping: needed, completedFrame: signals.completedFrame)
            else { return }
            signals.setStarved(false)
            guard startTile(work, texture: texture) else {
                gpu.store.recycle(texture)
                tileFailures += 1
                return
            }
        }
    }

    private func startTile(_ work: TileWork, texture: any MTLTexture) -> Bool {
        guard let commands = gpu.tileQueue.makeCommandBuffer(),
              gpu.encodeTile(work, paper: paper, into: texture, commands: commands) else { return false }
        let ticket = gpu.store.begin(work, texture: texture)
        commands.addCompletedHandler { @Sendable done in
            let succeeded = done.error == nil
            self.queue.async {
                self.assumeIsolated { $0.finishTile(ticket, succeeded: succeeded) }
            }
        }
        commands.commit()
        return true
    }

    private func finishTile(_ ticket: Int, succeeded: Bool) {
        gpu.store.finish(ticket, succeeded: succeeded, currentFrame: submittedFrame)
        tileFailures = succeeded ? 0 : tileFailures + 1
        let waiters = tileWaiters
        tileWaiters = []
        for waiter in waiters { waiter.resume() }
        requestFrame()
        requestTiles()
    }

    private func publishMemory() {
        let bytes = gpu.store.bytes
        counters.update { $0.textureBytes = bytes }
    }

    // MARK: Snapshots

    /// Renders the current page and transform offscreen through the same tiles and passes as the
    /// screen. `size` is in points. Without `waitForTiles`, whatever tiles exist now are used.
    public func snapshot(size: CGSize, scale: CGFloat, waitForTiles: Bool) async throws -> InkSnapshot {
        let width = max(1, Int((size.width * scale).rounded()))
        let height = max(1, Int((size.height * scale).rounded()))
        let view = viewport(width: width, height: height, scale: scale)
        if waitForTiles { try await finishTiles(for: view) }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        let rowBytes = (width * 4 + 255) / 256 * 256
        guard let target = gpu.device.makeTexture(descriptor: descriptor),
              let buffer = gpu.device.makeBuffer(length: rowBytes * height, options: .storageModeShared),
              let commands = gpu.frameQueue.makeCommandBuffer() else { throw InkRendererError.outOfMemory }

        let frame = submittedFrame + 1
        let plan = gpu.store.plan(for: view, frame: frame)
        let strokes = collectStrokes(plan, view: view)
        guard gpu.encodeFrame(plan, strokes: strokes, view: view, paper: paper, into: target,
                              arena: InstanceArena(), commands: commands),
              let blit = commands.makeBlitCommandEncoder() else { throw InkRendererError.outOfMemory }
        blit.copy(from: target, sourceSlice: 0, sourceLevel: 0,
                  sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: width, height: height, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: rowBytes,
                  destinationBytesPerImage: rowBytes * height)
        blit.endEncoding()
        submittedFrame = frame
        publishMemory()

        let (results, finish) = AsyncStream.makeStream(of: Result<Void, any Error>.self)
        commands.addCompletedHandler { @Sendable [signals] finished in
            if signals.complete(frame: frame) { self.requestTiles() }
            finish.yield(finished.error.map { .failure($0) } ?? .success(()))
            finish.finish()
        }
        commands.commit()
        for await result in results { try result.get() }

        var pixels: [UInt8] = []
        pixels.reserveCapacity(width * height * 4)
        let raw = UnsafeRawBufferPointer(start: buffer.contents(), count: rowBytes * height)
        for y in 0..<height {
            pixels.append(contentsOf: raw[(y * rowBytes)..<(y * rowBytes + width * 4)])
        }
        return InkSnapshot(width: width, height: height, pixels: pixels)
    }

    private func finishTiles(for view: InkViewport) async throws {
        while true {
            startTiles(for: view, sliced: false)
            if tileFailures >= InkRenderer.toleratedFailures { throw InkRendererError.tileRenderingFailed }
            if gpu.store.jobCount > 0 {
                await withCheckedContinuation { tileWaiters.append($0) }
            } else if signals.isStarved, signals.completedFrame < submittedFrame {
                try await Task.sleep(for: .milliseconds(1))
            } else {
                return
            }
        }
    }
}
