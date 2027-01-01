import SwiftUI

/// Measures how much of the bottom of its area the keyboard or the home indicator covers.
/// Works in window coordinates, so it is right in Split View, Slide Over and Stage Manager.
/// Belongs behind something that stays in place: in a view that slides in, it would measure the way still to go.
struct BottomClearance: UIViewRepresentable {
    let onChange: @MainActor (CGFloat) -> Void

    func makeUIView(context: Context) -> BottomClearanceView { BottomClearanceView() }

    func updateUIView(_ view: BottomClearanceView, context: Context) { view.onChange = onChange }
}

final class BottomClearanceView: UIView {
    var onChange: (@MainActor (CGFloat) -> Void)?
    /// Screen coordinates. Nil while no docked keyboard shows.
    private var keyboard: CGRect?
    private var sent: CGFloat = 0

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(keyboardWillMove),
                           name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        center.addObserver(self, selector: #selector(keyboardWillHide),
                           name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        measure()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        measure()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        measure()
    }

    @objc private func keyboardWillMove(_ notification: Notification) {
        guard let window,
              let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        // A floating or split keyboard does not reach the bottom edge and may cover the panel.
        let isDocked = frame.height > 0 && frame.maxY >= window.screen.bounds.maxY - 1
        keyboard = isDocked ? frame : nil
        measure()
    }

    @objc private func keyboardWillHide() {
        keyboard = nil
        measure()
    }

    private func measure() {
        guard let window, bounds.height > 0 else { return }
        let safeBottom = convert(CGPoint(x: 0, y: window.bounds.maxY - window.safeAreaInsets.bottom), from: window).y
        var covered = bounds.maxY - safeBottom
        if let keyboard {
            covered = max(covered, bounds.maxY - window.screen.coordinateSpace.convert(keyboard, to: self).minY)
        }
        let clearance = max(0, covered.rounded(.up))
        guard clearance != sent else { return }
        sent = clearance
        // Not during layout, because this changes the layout.
        Task { [weak self] in
            guard let self, self.sent == clearance else { return }
            self.onChange?(clearance)
        }
    }
}
