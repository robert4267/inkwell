import UIKit

/// Lies over the canvas during a page turn: the incoming page's picture, or the "add page" hint.
/// After the turn the picture stays as a cover until the canvas has drawn that page.
@MainActor
final class TurnOverlay: UIView {
    private var incoming = UIImageView()
    private var cover = UIImageView()
    private let hint = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    private let icon = UIImageView()
    private let label = UILabel()
    private var isReady: Bool?
    private var hintSize = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        for picture in [cover, incoming] {
            picture.contentMode = .scaleToFill
            picture.isHidden = true
            addSubview(picture)
        }

        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .title2)
        icon.contentMode = .center
        label.font = .preferredFont(forTextStyle: .footnote)
        label.textAlignment = .center
        let stack = UIStackView(arrangedSubviews: [icon, label])
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        hint.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: hint.contentView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: hint.contentView.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: hint.contentView.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: hint.contentView.bottomAnchor, constant: -12),
        ])
        hint.layer.cornerRadius = 14
        hint.clipsToBounds = true
        hint.isHidden = true
        addSubview(hint)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("TurnOverlay is created in code") }

    private func clear(_ picture: UIImageView) {
        picture.layer.removeAllAnimations()
        picture.isHidden = true
        picture.image = nil
    }

    // MARK: Incoming page

    /// Shows plain paper until the picture arrives. Hand that to the returned view with `fill`.
    func showPage(paper: UIColor) -> UIImageView {
        clear(incoming)
        incoming.backgroundColor = paper
        incoming.alpha = 1
        incoming.isHidden = false
        if !hint.isHidden {
            UIView.animate(withDuration: 0.15, animations: { self.hint.alpha = 0 },
                           completion: { finished in if finished { self.hint.isHidden = true } })
        }
        return incoming
    }

    func fill(_ picture: UIImageView, with image: UIImage) {
        guard !picture.isHidden else { return }
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.12
        picture.layer.add(fade, forKey: "arrival")
        picture.image = image
    }

    func placePage(_ frame: CGRect) { incoming.frame = frame }

    func fadePageIn(completion: @escaping @MainActor () -> Void) {
        incoming.alpha = 0
        UIView.animate(withDuration: 0.2, animations: { self.incoming.alpha = 1 },
                       completion: { _ in completion() })
    }

    func removePage() {
        clear(incoming)
        hint.isHidden = true
    }

    // MARK: Cover

    /// The incoming page has become the current one.
    func keepPageAsCover() {
        swap(&incoming, &cover)
        clear(incoming)
        insertSubview(incoming, aboveSubview: cover)
    }

    func placeCover(_ frame: CGRect) { cover.frame = frame }

    func removeCover() { clear(cover) }

    func fadeCover() {
        let picture = cover
        UIView.animate(withDuration: 0.12, animations: { picture.alpha = 0 },
                       completion: { finished in if finished { self.clear(picture) } })
    }

    // MARK: Hint

    /// `progress` reaches 1 when letting go adds a page.
    func showHint(progress: CGFloat, axis: PageTurnAxis, visible: CGSize) {
        let ready = progress >= 1
        // Called on every movement, so the content is only laid out when it changes.
        if ready != isReady {
            isReady = ready
            icon.image = UIImage(systemName: ready ? "checkmark.circle.fill" : "plus.circle")
            label.text = ready ? "Release to add page" : "Pull to add page"
            hintSize = hint.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        }
        // It may still be fading out.
        hint.layer.removeAllAnimations()
        hint.isHidden = false
        hint.alpha = min(1, max(0, progress * 1.5))
        hint.bounds.size = hintSize
        hint.center = axis == .horizontal
            ? CGPoint(x: visible.width - hintSize.width / 2 - 16, y: visible.height / 2)
            : CGPoint(x: visible.width / 2, y: visible.height - hintSize.height / 2 - 16)
    }
}
