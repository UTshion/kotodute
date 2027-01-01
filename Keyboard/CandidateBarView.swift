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

    private let scroll = CandidateScrollView()
    /// Candidate cells, reused across renders so typing doesn't rebuild the bar's views.
    private var cells: [CandidateCell] = []
    private var visibleCellCount = 0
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
        scroll.showsVerticalScrollIndicator = false
        scroll.alwaysBounceHorizontal = true
        scroll.alwaysBounceVertical = false
        // Touches reach the candidates at once instead of after UIScrollView's 150 ms wait to see
        // whether a drag starts; a drag that starts on a candidate still scrolls (see the class).
        scroll.delaysContentTouches = false
        scroll.canCancelContentTouches = true
        // iOS 26 blurs content under a scroll view's edges; in a 45 pt strip the top and bottom
        // effects meet and blur every candidate into the backdrop.
        for effect in [scroll.topEdgeEffect, scroll.bottomEdgeEffect, scroll.leftEdgeEffect, scroll.rightEdgeEffect] {
            effect.isHidden = true
        }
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
        microphoneButton.accessibilityLabel = L("音声入力")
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
        render(content, force: true)
    }

    /// Shows `content`. Rendering the same content again does nothing, so the host's frequent
    /// text callbacks don't disturb a scroll or a touch in progress.
    func render(_ content: Content, force: Bool = false) {
        let previous = self.content
        guard force || content != previous else { return }
        self.content = content
        action = nil
        actionButton.isHidden = true
        statusLabel.isHidden = true
        scroll.isHidden = true
        spinner.stopAnimating()
        statusLabel.textColor = theme.label
        microphoneButton.tintColor = theme.label

        if case .candidates = content {} else { hideCandidates() }

        switch content {
        case .empty:
            statusLabel.text = ""
        case .candidates(let words, let selected):
            scroll.isHidden = false
            statusLabel.text = ""
            if case .candidates(let previousWords, _) = previous, previousWords == words, !force {
                // Only the selection moved (次候補): restyle and keep it in view.
                for (index, cell) in cells.prefix(visibleCellCount).enumerated() {
                    cell.isSelectedCandidate = index == selected
                }
                scrollToSelected(selected)
                return
            }
            showCandidates(words, selected: selected)
            scroll.contentOffset = .zero
            scrollToSelected(selected)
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
            statusLabel.text = L("入力しました：\(preview)")
            statusLabel.lineBreakMode = .byTruncatingHead
            statusLabel.textColor = theme.secondaryLabel
            showAction(.undoDictation, title: L("取り消す"))
        case .live(let text, let isFinal):
            statusLabel.isHidden = false
            statusLabel.text = text.isEmpty ? (isFinal ? L("認識中…") : L("聞き取っています…")) : text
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

    // MARK: Candidates

    private func showCandidates(_ words: [String], selected: Int?) {
        while cells.count < words.count {
            let cell = CandidateCell()
            cell.addAction(UIAction { [weak self, weak cell] _ in
                guard let self, let cell else { return }
                self.onCandidate(cell.index)
            }, for: .touchUpInside)
            scroll.addSubview(cell)
            cells.append(cell)
        }
        for (index, cell) in cells.enumerated() {
            if index < words.count {
                cell.configure(word: words[index], index: index, theme: theme)
                cell.isSelectedCandidate = index == selected
                cell.isHidden = false
            } else {
                cell.isHidden = true
            }
        }
        visibleCellCount = words.count
        layoutCandidates()
    }

    private func hideCandidates() {
        for cell in cells.prefix(visibleCellCount) { cell.isHidden = true }
        visibleCellCount = 0
        scroll.contentSize = .zero
    }

    private func layoutCandidates() {
        let height = scroll.bounds.height
        var x: CGFloat = 0
        for cell in cells.prefix(visibleCellCount) {
            let width = cell.preferredWidth
            cell.frame = CGRect(x: x, y: 0, width: width, height: height)
            x += width + 2
        }
        scroll.contentSize = CGSize(width: max(x - 2, 0), height: height)
    }

    /// Scrolls just enough to show the selected candidate, as the system bar does while cycling.
    private func scrollToSelected(_ selected: Int?) {
        guard let selected, selected < visibleCellCount else { return }
        let frame = cells[selected].frame.insetBy(dx: -8, dy: 0)
        scroll.scrollRectToVisible(frame, animated: true)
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
        let scrollFrame = CGRect(x: 4, y: 3, width: max(trailing - 4, 0), height: max(bounds.height - 6, 0))
        if scroll.frame != scrollFrame {
            scroll.frame = scrollFrame
            layoutCandidates()
        }
    }
}

/// Lets a drag that starts on a candidate scroll the bar. With `delaysContentTouches` off the
/// candidate gets the touch first, and UIScrollView by default won't take it from a control.
private final class CandidateScrollView: UIScrollView {
    override func touchesShouldCancel(in view: UIView) -> Bool { true }
}

/// One candidate: a label on a highlightable control. Lighter than a configured UIButton and
/// reused between renders.
private final class CandidateCell: UIControl {
    private static let font = UIFont.systemFont(ofSize: 19)
    private static let horizontalInset: CGFloat = 14
    /// Text widths by candidate: the bar re-renders up to twice per key press (dictionary, then
    /// Zenzai) with mostly the same words, so each is measured once.
    private static var widths: [String: CGFloat] = [:]

    private static func width(of word: String) -> CGFloat {
        if let known = widths[word] { return known }
        if widths.count > 4_000 { widths.removeAll(keepingCapacity: true) }
        let width = ceil((word as NSString).size(withAttributes: [.font: font]).width)
        widths[word] = width
        return width
    }

    private let label = UILabel()
    private var theme = KeyboardTheme(UITraitCollection.current)
    private(set) var index = 0
    private(set) var preferredWidth: CGFloat = 0

    var isSelectedCandidate = false { didSet { if oldValue != isSelectedCandidate { updateBackground() } } }

    override var isHighlighted: Bool { didSet { if oldValue != isHighlighted { updateBackground() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 8
        label.font = Self.font
        label.textAlignment = .center
        // One line at full width; the bar scrolls instead of squeezing long candidates.
        label.lineBreakMode = .byClipping
        addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(word: String, index: Int, theme: KeyboardTheme) {
        self.index = index
        self.theme = theme
        label.text = word
        label.textColor = theme.candidateText
        accessibilityLabel = word
        accessibilityIdentifier = "candidate-\(index)"
        preferredWidth = Self.width(of: word) + Self.horizontalInset * 2
        updateBackground()
        setNeedsLayout()
    }

    private func updateBackground() {
        backgroundColor = isSelectedCandidate || isHighlighted ? theme.candidateSelected : .clear
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.insetBy(dx: Self.horizontalInset, dy: 0)
    }
}
