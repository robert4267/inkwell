import SwiftUI
import UIKit

/// Shows a problem above everything in its window. An alert of SwiftUI cannot appear while a sheet covers the view it
/// belongs to, and a note that could not be saved must not wait for that.
struct ProblemAlert: UIViewRepresentable {
    let problem: String?
    let dismiss: () -> Void

    func makeUIView(context: Context) -> ProblemAlertView { ProblemAlertView() }

    func updateUIView(_ view: ProblemAlertView, context: Context) {
        view.dismiss = dismiss
        view.problem = problem
    }

    static func dismantleUIView(_ view: ProblemAlertView, coordinator: ()) { view.problem = nil }
}

/// Invisible. Knows the window that the alert belongs to.
final class ProblemAlertView: UIView {
    var dismiss: (() -> Void)?
    var problem: String? {
        didSet {
            guard problem != oldValue else { return }
            alert?.message = problem
            if problem == nil {
                watch?.cancel()
                watch = nil
                alert?.dismiss(animated: true)
                alert = nil
            } else if watch == nil {
                watch = Task { [weak self] in
                    // Something else may be coming or going right now, or take the alert along when it goes.
                    while !Task.isCancelled, let self {
                        self.showIfNeeded()
                        try? await Task.sleep(for: .milliseconds(400))
                    }
                }
            }
        }
    }

    private var alert: UIAlertController?
    private var watch: Task<Void, Never>?

    private func showIfNeeded() {
        if let alert, alert.presentingViewController != nil { return }
        guard let problem, var top = window?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        guard !top.isBeingPresented, !top.isBeingDismissed else { return }
        let new = UIAlertController(title: "Inkwell", message: problem, preferredStyle: .alert)
        new.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in
            self?.alert = nil
            self?.problem = nil
            self?.dismiss?()
        })
        alert = new
        top.present(new, animated: true)
    }
}
