import SwiftUI
import UIKit

/// Knows the window that a part of the interface is in, and whether something covers that window.
@MainActor
final class WindowAnchor {
    weak var view: UIView?

    private var root: UIViewController? { view?.window?.rootViewController }

    /// False while a picker, sheet, menu or message is open or still on its way out. iPadOS shows no other one then.
    var isFree: Bool { root?.presentedViewController == nil }

    /// Returns at once when nothing covers the window. Also returns when the task is cancelled.
    func waitUntilFree() async {
        while !isFree, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// The system's share sheet, pointing at the picture's place. Calls `failed` when a chosen action did not work.
    func share(_ picture: SharedPicture, failed: @escaping @MainActor () -> Void) {
        guard let view, let root else { return failed() }
        let sheet = UIActivityViewController(activityItems: [picture.file], applicationActivities: nil)
        let folder = picture.file.deletingLastPathComponent()
        sheet.completionWithItemsHandler = { @Sendable _, isDone, _, error in
            if isDone { try? FileManager.default.removeItem(at: folder) }
            guard let error, (error as? CocoaError)?.code != CocoaError.Code.userCancelled else { return }
            Task { @MainActor in failed() }
        }
        let place = picture.place.intersection(view.bounds)
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = place.isEmpty
            ? CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1) : place
        root.present(sheet, animated: true)
    }
}

/// Put behind a view, it tells the anchor where that view is. Takes no touches.
struct WindowReader: UIViewRepresentable {
    let anchor: WindowAnchor

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        anchor.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { anchor.view = view }
}
