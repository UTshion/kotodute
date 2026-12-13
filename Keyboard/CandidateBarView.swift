import UIKit

/// The strip above the keys. Like the system keyboard it shows candidates while composing;
/// otherwise it carries dictation status, the live transcript and one-tap actions.
final class CandidateBarView: UIView {
    enum Tone {
        case normal, warning, error
    }

    enum Action: Equatable {
        case undoDictation
        case insertPending
        case openApp
        case dismissMessage
    }

    enum Content: Equatable {
        case empty
        case candidates([String], selected: Int?)
        case message(String, tone: Tone, action: Action?, actionTitle: String?)
        case undo(preview: String)
        case live(String, isFinal: Bool)
    }

    var onCandidate: (Int) -> Void = { _ in }
    var onAction: (Action) -> Void = { _ in }
    var onMicrophone: () -> Void = {}

    /// A microphone button for devices that show a globe key instead.
    var showsMicrophone = false { didSet { setNeedsLayout() } }

    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private let statusLabel = UILabel()
    private let actionButton = UIButton(type: .system)
    private let microphoneButton = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var theme = KeyboardTheme(UITraitCollection.current)
    private var content: Content = .empty
    private var action: Action?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = true
        // iOS 26 blurs content under a scroll view's edges; in a 45 pt strip the top and bottom
        // effects meet and blur every candidate into the backdrop.
        for effect in [scroll.topEdgeEffect, scroll.bottomEdgeEffect, scroll.leftEdgeEffect, scroll.rightEdgeEffect] {
            effect.isHidden = true
        }
        stack.axis = .horizontal
        stack.spacing = 2
        stack.alignment = .fill
        scroll.addSubview(stack)
        addSubview(scroll)

        statusLabel.font = .systemFont(ofSize: 15)
        statusLabel.lineBreakMode = .byTruncatingHead
        statusLabel.isAccessibilityElement = true
        statusLabel.accessibilityIdentifier = "keyboardStatus"
        addSubview(statusLabel)

        actionButton.layer.cornerRadius = 14
        actionButton.addAction(UIAction { [weak self] _ in
            guard let self, let action = self.action else { return }
            self.onAction(action)
        }, for: .touchUpInside)
        addSubview(actionButton)

        microphoneButton.setImage(UIImage(systemName: "mic"), for: .normal)
        microphoneButton.accessibilityLabel = "音声入力"
        microphoneButton.accessibilityIdentifier = "voiceKey"
        microphoneButton.addAction(UIAction { [weak self] _ in self?.onMicrophone() }, for: .touchUpInside)
        addSubview(microphoneButton)

        spinner.hidesWhenStopped = true
        addSubview(spinner)
        render(.empty)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        render(content)
    }

    func render(_ content: Content) {
        self.content = content
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        action = nil
        actionButton.isHidden = true
        statusLabel.isHidden = true
        scroll.isHidden = true
        spinner.stopAnimating()
        statusLabel.textColor = theme.label
        microphoneButton.tintColor = theme.label

        switch content {
        case .empty:
            statusLabel.text = ""
        case .candidates(let words, let selected):
            scroll.isHidden = false
            for (index, word) in words.enumerated() {
                stack.addArrangedSubview(candidateButton(word, index: index, selected: index == selected))
            }
            statusLabel.text = ""
            if selected == nil { scroll.contentOffset = .zero }
        case .message(let text, let tone, let action, let title):
            statusLabel.isHidden = false
            statusLabel.text = text
            statusLabel.lineBreakMode = .byTruncatingTail
            switch tone {
            case .normal: statusLabel.textColor = theme.secondaryLabel
            case .warning: statusLabel.textColor = .systemOrange
            case .error: statusLabel.textColor = .systemRed
            }
            if let action, let title {
                showAction(action, title: title)
            }
        case .undo(let preview):
            statusLabel.isHidden = false
            statusLabel.text = "入力しました：\(preview)"
            statusLabel.lineBreakMode = .byTruncatingHead
            statusLabel.textColor = theme.secondaryLabel
            showAction(.undoDictation, title: "取り消す")
        case .live(let text, let isFinal):
            statusLabel.isHidden = false
            statusLabel.text = text.isEmpty ? (isFinal ? "認識中…" : "聞き取っています…") : text
            statusLabel.lineBreakMode = .byTruncatingHead
            statusLabel.textColor = text.isEmpty ? theme.secondaryLabel : theme.label
            if isFinal { spinner.startAnimating() }
        }
        statusLabel.accessibilityLabel = statusLabel.text
        setNeedsLayout()
    }

    private func showAction(_ action: Action, title: String) {
        self.action = action
        actionButton.isHidden = false
        let isAccent = action == .openApp || action == .insertPending
        var configuration = UIButton.Configuration.plain()
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12)
        configuration.attributedTitle = AttributedString(title, attributes: AttributeContainer([
            .font: UIFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: isAccent ? UIColor.white : theme.label,
        ]))
        actionButton.configuration = configuration
        actionButton.accessibilityLabel = title
        actionButton.backgroundColor = isAccent ? theme.accent : theme.candidateSelected
    }

    private func candidateButton(_ word: String, index: Int, selected: Bool) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)
        // One line at full width; the bar scrolls instead of squeezing long candidates.
        configuration.titleLineBreakMode = .byClipping
        configuration.attributedTitle = AttributedString(word, attributes: AttributeContainer([
            .font: UIFont.systemFont(ofSize: 19),
            .foregroundColor: theme.candidateText,
        ]))
        let button = UIButton(configuration: configuration)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.backgroundColor = selected ? theme.candidateSelected : .clear
        button.layer.cornerRadius = 8
        button.accessibilityLabel = word
        button.accessibilityIdentifier = "candidate-\(index)"
        button.addAction(UIAction { [weak self] _ in self?.onCandidate(index) }, for: .touchUpInside)
        return button
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset: CGFloat = 8
        var trailing = bounds.width - inset
        microphoneButton.isHidden = !showsMicrophone
        if showsMicrophone {
            microphoneButton.frame = CGRect(x: trailing - 36, y: 0, width: 36, height: bounds.height)
            trailing -= 40
        }
        if !actionButton.isHidden {
            let size = actionButton.sizeThatFits(CGSize(width: 200, height: bounds.height))
            let height = min(30, bounds.height - 8)
            actionButton.frame = CGRect(x: trailing - size.width, y: (bounds.height - height) / 2, width: size.width, height: height)
            trailing = actionButton.frame.minX - 8
        }
        if spinner.isAnimating {
            spinner.center = CGPoint(x: inset + 10, y: bounds.midY)
            statusLabel.frame = CGRect(x: inset + 26, y: 0, width: max(0, trailing - inset - 26), height: bounds.height)
        } else {
            statusLabel.frame = CGRect(x: inset + 4, y: 0, width: max(0, trailing - inset - 4), height: bounds.height)
        }
        scroll.frame = CGRect(x: 4, y: 3, width: trailing - 4, height: bounds.height - 6)
        let size = stack.systemLayoutSizeFitting(
            CGSize(width: UIView.layoutFittingCompressedSize.width, height: scroll.bounds.height),
            withHorizontalFittingPriority: .fittingSizeLevel, verticalFittingPriority: .required)
        stack.frame = CGRect(x: 0, y: 0, width: max(size.width, 0), height: scroll.bounds.height)
        scroll.contentSize = stack.frame.size
    }
}
