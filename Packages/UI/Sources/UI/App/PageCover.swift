import SwiftUI
import UIKit

/// What lies over the pages of a locked notebook.
enum PageCover {
    case none
    /// While the app is not in front, so that the app switcher shows no page.
    case hidden
    /// Until the passcode was given again.
    case asking
}

/// Covers locked pages with a window of its own, because sheets and the page overview can show pages as well.
struct PageCoverModifier: ViewModifier {
    let window: AppWindow
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content.background {
            PageCoverReader(window: window, cover: window.cover(isInFront: phase == .active))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct PageCoverReader: UIViewRepresentable {
    let window: AppWindow
    let cover: PageCover

    func makeUIView(context: Context) -> PageCoverView { PageCoverView(owner: window) }
    func updateUIView(_ view: PageCoverView, context: Context) { view.cover = cover }
    static func dismantleUIView(_ view: PageCoverView, coordinator: ()) { view.cover = .none }
}

/// Invisible. Knows the window whose pages are to be covered.
private final class PageCoverView: UIView {
    private let owner: AppWindow
    private var over: UIWindow?
    var cover = PageCover.none {
        didSet { if cover != oldValue { update() } }
    }

    init(owner: AppWindow) {
        self.owner = owner
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        update()
    }

    private func update() {
        guard cover != .none, let below = window, let scene = below.windowScene else {
            over?.isHidden = true
            over = nil
            return
        }
        // The keyboard would stay above the cover.
        if cover == .asking { below.endEditing(true) }
        let sheet = over ?? UIWindow(windowScene: scene)
        sheet.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        sheet.rootViewController = UIHostingController(
            rootView: PageCoverScreen(window: owner, asks: cover == .asking) { [weak self] in self?.goHome() })
        sheet.isHidden = false
        over = sheet
    }

    private func goHome() {
        // A sheet of the notebook must not lie over the library.
        window?.rootViewController?.dismiss(animated: false)
        owner.goHome()
    }
}

private struct PageCoverScreen: View {
    let window: AppWindow
    let asks: Bool
    let goHome: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            LibraryIcon.lock.image.font(.system(size: 44, weight: .light)).accessibilityHidden(true)
            if asks {
                Text("\u{201C}\(window.editor?.document.title ?? "")\u{201D} is locked.").multilineTextAlignment(.center)
                Button("Unlock") { Task { await window.unlockEditor() } }
                    .buttonStyle(.borderedProminent)
                    .tint(ChromeColor.bar)
                Button("Library", action: goHome).frame(minWidth: 60, minHeight: 44)
            }
        }
        .controlSize(.large)
        .foregroundStyle(.white)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ChromeColor.tabs, ignoresSafeAreaEdges: .all)
        .task { if asks { await window.unlockEditor() } }
    }
}
