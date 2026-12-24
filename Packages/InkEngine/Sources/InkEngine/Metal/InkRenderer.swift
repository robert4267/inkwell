import CoreContracts
import CoreGraphics
import Dispatch
import Metal
import QuartzCore

/// Draws one page. Everything runs on a private serial queue, so neither the main thread nor
/// a live frame ever waits for the other's work. Templates and items are painted by CoreGraphics
/// on further background threads.
public actor InkRenderer: InkRendering {
    private static let tilesInFlight = 4
    private static let paintingsInFlight = 3
    /// The zoom counts as settled after this many seconds without a change.
    private static let settleDelay = 0.08
    private static let tileSlice = Duration.milliseconds(3)
    private static let toleratedFailures = 3

    private let queue = DispatchSerialQueue(label: "app.inkwell.render", qos: .userInteractive,
                                            autoreleaseFrequency: .workItem)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let paintQueue = DispatchQueue(label: "app.inkwell.backdrop", qos: .userInitiated,
                                           attributes: .concurrent, autoreleaseFrequency: .workItem)

    private let gpu: InkGPU
    private let shaper: any StrokeShaping
    private let mailbox: LiveInkMailbox
    private let counters: PerformanceCounters
    private let backdrop: (any BackdropDrawing)?
    private let thumbnailer: InkThumbnailer
    private let signals = RenderSignals()
    private let meter = FrameMeter()

    private var layer: CAMetalLayer?
    private var pixelWidth = 0
    private var pixelHeight = 0
    private var scale: CGFloat = 1
    private var transform = PageTransform.identity
    /// When the zoom last changed. Nil once it has settled.
    private var zoomChange: Double?
    private var settleCheckScheduled = false
    private var floatingPlacement = InkPlacement(.identity)
    private var pageID: PageID?
    private var pageSize = CGSize.zero
    private var paper = Paper()
    private var isActive = true
    private var submittedFrame: UInt64 = 0
    private var tileFailures = 0
    private var isTileFrameScheduled = false
    private var frameBeforeNewestTile: UInt64 = 0
    private var idleCheckScheduled = false
    private var tileWaiters: [CheckedContinuation<Void, Never>] = []
    private var liveCache: (generation: UInt64, shaped: ShapedStroke)?

    /// `memoryLimit` covers all textures of this renderer in bytes. Below 32 MB it also uses
    /// smaller working textures. Two renderers on screen must share 64 MB between them.
    public init(shaper: any StrokeShaping, mailbox: LiveInkMailbox, counters: PerformanceCounters,
                backdrop: (any BackdropDrawing)? = nil, memoryLimit: Int = 64 << 20) throws {
        gpu = try InkGPU(memoryLimit: memoryLimit)
        self.shaper = shaper
        self.mailbox = mailbox
        self.counters = counters
        self.backdrop = backdrop
        thumbnailer = InkThumbnailer(shaper: shaper, backdrop: backdrop)
    }

    // MARK: Page and view

    public func setPage(_ page: PageDocument, change: PageChange) {
        let isOtherPage = page.id != pageID
        // Ink changes colour between light and dark paper.
        if isOtherPage || page.paper.isDark != paper.isDark { gpu.store.removeAllTiles() }
        if isOtherPage { _ = gpu.store.setFloating([], currentFrame: submittedFrame) }
        pageID = page.id
        pageSize = page.size
        paper = page.paper
        tileFailures = 0
        let below = gpu.store.backdrop.update(to: page, drawing: backdrop)
        let strokes = gpu.store.book.update(to: page, change: change, shaper: shaper)
        var boxes: [SIMD4<Float>]?
        if let below, let strokes { boxes = below + strokes }
        gpu.store.pageChanged(in: boxes, currentFrame: submittedFrame)
        // Tiles first, so erased ink is usually gone by the very next frame.
        requestTiles()
        requestFrame()
    }

    public func setTransform(_ transform: PageTransform) {
        guard transform != self.transform else { return }
        // While zooming, existing tiles are stretched. Rendering every step would be wasted work.
        if transform.zoom != self.transform.zoom, gpu.store.hasTiles {
            zoomChange = CACurrentMediaTime()
            scheduleSettleCheck(after: InkRenderer.settleDelay)
        }
        self.transform = transform
        requestFrame()
        requestTiles()
    }

    private func scheduleSettleCheck(after delay: Double) {
        guard !settleCheckScheduled else { return }
        settleCheckScheduled = true
        queue.asyncAfter(deadline: .now() + delay) {
            self.assumeIsolated { $0.checkSettled() }
        }
    }

    private func checkSettled() {
        settleCheckScheduled = false
        guard let zoomChange else { return }
        let remaining = InkRenderer.settleDelay - (CACurrentMediaTime() - zoomChange)
        if remaining > 0.001 {
            scheduleSettleCheck(after: remaining)
        } else {
            self.zoomChange = nil
            requestFrame()
            requestTiles()
        }
    }

    /// Shows strokes moved, scaled or turned while they are dragged. To drop them, call `setPage`
    /// with the edit and then `setFloating(nil)`: a stroke the edit replaced stops floating at once
    /// and appears at its new place, so no frame lacks it or shows it twice.
    public func setFloating(_ ink: FloatingInk?) {
        let transform = ink?.transform ?? .identity
        let values = [transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty]
        guard values.allSatisfy(\.isFinite) else { return }
        floatingPlacement = InkPlacement(transform)
        if gpu.store.setFloating(ink?.strokes ?? [], currentFrame: submittedFrame) { requestTiles() }
        requestFrame()
    }

    public func setHidden(_ items: Set<ItemID>) {
        let boxes = gpu.store.backdrop.setHidden(items)
        guard !boxes.isEmpty else { return }
        gpu.store.pageChanged(in: boxes, currentFrame: submittedFrame)
        requestTiles()
        requestFrame()
    }

    /// Takes effect at once. When handing memory to a second renderer, shrink this one first.
    public func setMemoryLimit(_ bytes: Int) {
        gpu.store.setMemoryLimit(bytes)
        publishMemory()
        requestFrame()
        requestTiles()
    }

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

    public nonisolated func enqueueFloating(_ ink: FloatingInk?) {
        queue.async { self.assumeIsolated { $0.setFloating(ink) } }
    }

    public nonisolated func enqueueHidden(_ items: Set<ItemID>) {
        queue.async { self.assumeIsolated { $0.setHidden(items) } }
    }

    public nonisolated func enqueueMemoryLimit(_ bytes: Int) {
        queue.async { self.assumeIsolated { $0.setMemoryLimit(bytes) } }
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
        layer.device = gpu.painter.device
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
        let plan = gpu.store.plan(for: view, frame: frame, isSettled: zoomChange == nil)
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

    /// Strokes drawn directly this frame: finished ones that tiles lack, then floating ones, then
    /// the live one.
    private func collectStrokes(_ plan: FramePlan, view: InkViewport) -> StrokeBatcher {
        let live = shapeLiveStroke()
        if !plan.showsLifted || tileFailures >= InkRenderer.toleratedFailures { gpu.store.finishLifting() }
        let isLifting = gpu.store.isLifting
        let direct = isLifting ? plan.direct + plan.grounded : plan.direct
        var strokes = StrokeBatcher(atlasSide: gpu.frameAtlasSide)
        for layer in InkLayer.allCases {
            if layer == .ink { strokes.beginInk() }
            for item in direct where item.layer == layer {
                guard let shaped = gpu.store.book[item.serial] else { continue }
                strokes.add(shaped, color: InkPalette.strokeColor(shaped.stroke.style, on: paper),
                            projection: view.projection, clip: item.clip)
            }
            for serial in isLifting ? [] : gpu.store.book.floating {
                guard let shaped = gpu.store.book[serial], shaped.layer == layer else { continue }
                strokes.add(shaped, color: InkPalette.strokeColor(shaped.stroke.style, on: paper),
                            projection: view.projection, clip: view.visible, placement: floatingPlacement)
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
        guard isActive, zoomChange == nil, layer != nil, pixelWidth > 0, pixelHeight > 0 else { return }
        startTiles(for: viewport(width: pixelWidth, height: pixelHeight, scale: scale), sliced: true)
        publishMemory()
    }

    /// Starts as many tiles as allowed. A sliced turn ends early when a frame is waiting or
    /// its time is up. The rest continues from later turns.
    private func startTiles(for view: InkViewport, sliced: Bool) {
        guard tileFailures < InkRenderer.toleratedFailures else { return }
        let start = ContinuousClock.now
        let (needed, paint, draw) = gpu.store.work(for: view)
        for key in paint.prefix(max(0, InkRenderer.paintingsInFlight - gpu.store.paintingCount)) {
            startPainting(key)
        }
        for (index, work) in draw.enumerated() {
            if gpu.store.jobCount >= InkRenderer.tilesInFlight { return }
            if sliced, index > 0,
               signals.isFramePending || start.duration(to: .now) > InkRenderer.tileSlice {
                requestTiles()
                return
            }
            // Set before reading the completed frame, so a frame ending in between still wakes us.
            signals.setStarved(true)
            guard let texture = gpu.store.acquire(keeping: needed, currentFrame: submittedFrame,
                                                   completedFrame: signals.completedFrame)
            else { return }
            signals.setStarved(false)
            guard startTile(work, texture: texture) else {
                gpu.store.recycle(texture)
                tileFailures += 1
                return
            }
        }
    }

    /// Paints template and items for one tile on another thread. `startTiles` picks up the result.
    private func startPainting(_ key: TileKey) {
        guard let backdrop, let page = gpu.store.backdrop.page else { return }
        let hidden = gpu.store.backdrop.hidden
        let contents = gpu.store.beginPainting(key)
        paintQueue.async {
            let pixels = BackdropPainter.paint(page, hiding: hidden, drawing: backdrop,
                                               projection: key.projection,
                                               width: TileKey.side, height: TileKey.side)
            self.queue.async {
                self.assumeIsolated { $0.finishPainting(key, contents: contents, pixels: pixels) }
            }
        }
    }

    private func finishPainting(_ key: TileKey, contents: TileContents, pixels: [UInt8]?) {
        gpu.store.finishPainting(key, contents: contents, pixels: pixels)
        if pixels == nil { tileFailures += 1 }
        resumeTileWaiters()
        requestTiles()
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

    /// While frames are running, the next one shows the tile anyway.
    private func showFinishedTiles() {
        frameBeforeNewestTile = submittedFrame
        guard !isTileFrameScheduled else { return }
        isTileFrameScheduled = true
        queue.asyncAfter(deadline: .now() + .milliseconds(8)) {
            self.assumeIsolated { $0.checkFinishedTiles() }
        }
    }

    private func checkFinishedTiles() {
        isTileFrameScheduled = false
        if submittedFrame == frameBeforeNewestTile { requestFrame() }
    }

    /// Returns once everything on screen is drawn in full, or after about half a second.
    public func screenIsComplete() async {
        for _ in 0..<30 {
            guard isActive, layer != nil, pixelWidth > 0, pixelHeight > 0,
                  tileFailures < InkRenderer.toleratedFailures else { return }
            let left = gpu.store.work(for: viewport(width: pixelWidth, height: pixelHeight, scale: scale))
            if gpu.store.jobCount + gpu.store.paintingCount == 0, left.paint.isEmpty, left.draw.isEmpty { return }
            try? await Task.sleep(for: .milliseconds(16))
            if Task.isCancelled { return }
        }
    }

    private func finishTile(_ ticket: Int, succeeded: Bool) {
        gpu.store.finish(ticket, succeeded: succeeded, currentFrame: submittedFrame)
        tileFailures = succeeded ? 0 : tileFailures + 1
        resumeTileWaiters()
        showFinishedTiles()
        requestTiles()
    }

    private func resumeTileWaiters() {
        let waiters = tileWaiters
        tileWaiters = []
        for waiter in waiters { waiter.resume() }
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

        guard let target = gpu.painter.makeTarget(width: width, height: height),
              let commands = gpu.frameQueue.makeCommandBuffer() else { throw InkRendererError.outOfMemory }

        let frame = submittedFrame + 1
        let plan = gpu.store.plan(for: view, frame: frame, isSettled: waitForTiles || zoomChange == nil)
        let strokes = collectStrokes(plan, view: view)
        guard gpu.encodeFrame(plan, strokes: strokes, view: view, paper: paper, into: target,
                              arena: InstanceArena(), commands: commands),
              let readback = gpu.painter.encodeReadback(of: target, commands: commands)
        else { throw InkRendererError.outOfMemory }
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

        return readback.snapshot()
    }

    /// The whole page, longer side `maxPixelSize`, for the page overview and page turns. Drawn
    /// elsewhere, so it neither waits for this renderer nor touches its tiles.
    public nonisolated func thumbnail(of page: PageDocument, maxPixelSize: Int) async throws -> InkSnapshot {
        try await thumbnailer.thumbnail(of: page, maxPixelSize: maxPixelSize)
    }

    private func finishTiles(for view: InkViewport) async throws {
        while true {
            startTiles(for: view, sliced: false)
            if tileFailures >= InkRenderer.toleratedFailures { throw InkRendererError.tileRenderingFailed }
            if gpu.store.jobCount + gpu.store.paintingCount > 0 {
                await withCheckedContinuation { tileWaiters.append($0) }
            } else if signals.isStarved, signals.completedFrame < submittedFrame {
                try await Task.sleep(for: .milliseconds(1))
            } else {
                return
            }
        }
    }
}
