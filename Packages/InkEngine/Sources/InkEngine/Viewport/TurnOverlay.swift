import UIKit

/// Lies over the canvas during a page turn: the incoming page's picture, or the "add page" hint.
@MainActor
final class TurnOverlay: UIView {
    private let picture = UIImageView()
    private let hint = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    private let icon = UIImageView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        picture.contentMode = .scaleToFill
        addSubview(picture)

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
        addSubview(hint)
        clear()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("TurnOverlay is created in code") }

    func clear() {
        picture.isHidden = true
        picture.image = nil
        hint.isHidden = true
    }

    /// Shows plain paper until `setPicture` delivers the real thing.
    func showPage(paper: UIColor) {
        hint.isHidden = true
        picture.image = nil
        picture.backgroundColor = paper
        picture.alpha = 1
        picture.isHidden = false
    }

    func setPicture(_ image: UIImage) { picture.image = image }

    func placePage(_ frame: CGRect) { picture.frame = frame }

    func fadePageIn(completion: @escaping @MainActor () -> Void) {
        picture.alpha = 0
        UIView.animate(withDuration: 0.2, animations: { self.picture.alpha = 1 },
                       completion: { _ in completion() })
    }

    /// `progress` reaches 1 when letting go adds a page.
    func showHint(progress: CGFloat, axis: PageTurnAxis, visible: CGSize) {
        let ready = progress >= 1
        picture.isHidden = true
        hint.isHidden = false
        hint.alpha = min(1, max(0, progress * 1.5))
        icon.image = UIImage(systemName: ready ? "checkmark.circle.fill" : "plus.circle")
        label.text = ready ? "Release to add page" : "Pull to add page"
        let size = hint.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let center = axis == .horizontal
            ? CGPoint(x: visible.width - size.width / 2 - 16, y: visible.height / 2)
            : CGPoint(x: visible.width / 2, y: visible.height - size.height / 2 - 16)
        hint.bounds.size = size
        hint.center = center
    }
}
