import QuartzCore
import UIKit

/// Shows what an `InkRenderer` draws. Frames are produced only when something changed.
@MainActor
public final class InkMetalView: UIView {
    public override class var layerClass: AnyClass { CAMetalLayer.self }

    /// Refreshes without a change before the display link pauses. Waking it can cost a refresh, so
    /// it stays awake through the short stops of writing and scrolling.
    private static let patience = 12

    private let renderer: InkRenderer
    private var quietRefreshes = 0
    private var link: CADisplayLink?
    private var needsFrame = false
    private var sentSize = CGSize.zero
    private var sentScale: CGFloat = 0

    public init(renderer: InkRenderer) {
        self.renderer = renderer
        super.init(frame: .zero)
        isOpaque = true
        // Seen for a moment before the first frame, and where the view has just grown.
        backgroundColor = .secondarySystemBackground
        // Until a frame of the new size arrives, the old one keeps its middle instead of being
        // stretched. Set on the view, because a layer's own gravity names top and bottom the other way round.
        contentMode = .top
        if let metalLayer = layer as? CAMetalLayer { renderer.attach(layer: metalLayer) }

        registerForTraitChanges([UITraitDisplayScale.self]) { (view: InkMetalView, _: UITraitCollection) in
            view.setNeedsLayout()
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(didEnterBackground),
                           name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(willEnterForeground),
                           name: UIApplication.willEnterForegroundNotification, object: nil)
        center.addObserver(self, selector: #selector(didReceiveMemoryWarning),
                           name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("InkMetalView is created in code")
    }

    /// Asks for one frame at the next display refresh, or at once when nothing has been drawn lately.
    public func setNeedsInkFrame() {
        if let link, link.isPaused {
            quietRefreshes = 0
            link.isPaused = false
            renderer.requestFrame()
        } else {
            needsFrame = true
        }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let scale = max(traitCollection.displayScale, 1)
        guard bounds.width > 0, bounds.height > 0,
              bounds.size != sentSize || scale != sentScale else { return }
        sentSize = bounds.size
        sentScale = scale
        contentScaleFactor = scale
        renderer.enqueueResize(to: CGSize(width: bounds.width * scale, height: bounds.height * scale),
                               scale: scale)
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        link?.invalidate()
        link = nil
        guard let window else { return }
        let newLink = CADisplayLink(target: DisplayLinkTarget(self),
                                    selector: #selector(DisplayLinkTarget.tick(_:)))
        let rate = Float(window.screen.maximumFramesPerSecond)
        newLink.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, rate), maximum: rate, preferred: rate)
        newLink.add(to: .main, forMode: .common)
        link = newLink
        setNeedsLayout()
        setNeedsInkFrame()
    }

    /// Returns whether the link should keep running.
    fileprivate func refresh() -> Bool {
        guard needsFrame else {
            quietRefreshes += 1
            return quietRefreshes < Self.patience
        }
        needsFrame = false
        quietRefreshes = 0
        renderer.requestFrame()
        return true
    }

    @objc private func didEnterBackground() { renderer.enqueueActive(false) }

    @objc private func willEnterForeground() {
        renderer.enqueueActive(true)
        setNeedsInkFrame()
    }

    @objc private func didReceiveMemoryWarning() { renderer.enqueueMemoryWarning() }
}

/// CADisplayLink keeps its target alive, so it gets this instead of the view.
@MainActor
private final class DisplayLinkTarget: NSObject {
    private weak var view: InkMetalView?

    init(_ view: InkMetalView) { self.view = view }

    @objc func tick(_ link: CADisplayLink) {
        guard let view else {
            link.invalidate()
            return
        }
        if !view.refresh() { link.isPaused = true }
    }
}
