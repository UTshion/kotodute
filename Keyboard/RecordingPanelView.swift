import UIKit

/// Covers the keys while recording: live waveform, elapsed time, stop and cancel.
final class RecordingPanelView: UIView {
    enum Phase: Equatable {
        case connecting
        case recording
        case finishing
    }

    var onStop: () -> Void = {}
    var onCancel: () -> Void = {}
    var onLanguage: () -> Void = {}

    private let waveform = WaveformView()
    private let timeLabel = UILabel()
    /// Next to the label while nothing else moves: a first load compiles the model for 20 s or
    /// more, and a still panel looks stuck.
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let hintLabel = UILabel()
    private let stopButton = UIButton(type: .custom)
    private let stopGlyph = UIView()
    private let cancelButton = UIButton(type: .system)
    private let languageButton = UIButton(type: .system)
    private var theme = KeyboardTheme(UITraitCollection.current)
    private var startedAt: Date?
    private var clock: Timer?
    private(set) var phase: Phase = .connecting

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        timeLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)
        timeLabel.textAlignment = .center
        timeLabel.accessibilityIdentifier = "recordingTime"

        spinner.hidesWhenStopped = true
        // The label already says what is going on.
        spinner.isAccessibilityElement = false

        hintLabel.font = .systemFont(ofSize: 13)
        hintLabel.textAlignment = .center
        hintLabel.numberOfLines = 1
        hintLabel.adjustsFontSizeToFitWidth = true
        hintLabel.minimumScaleFactor = 0.8

        stopButton.accessibilityLabel = L("停止")
        stopButton.accessibilityIdentifier = "stopRecording"
        stopButton.addAction(UIAction { [weak self] _ in self?.onStop() }, for: .touchUpInside)
        stopGlyph.isUserInteractionEnabled = false
        stopGlyph.backgroundColor = .white
        stopGlyph.layer.cornerRadius = 4
        stopButton.addSubview(stopGlyph)

        cancelButton.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)), for: .normal)
        cancelButton.accessibilityLabel = L("取り消し")
        cancelButton.accessibilityIdentifier = "cancelRecording"
        cancelButton.layer.cornerRadius = 24
        cancelButton.addAction(UIAction { [weak self] _ in self?.onCancel() }, for: .touchUpInside)

        languageButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        languageButton.layer.cornerRadius = 24
        languageButton.accessibilityIdentifier = "recordingLanguage"
        languageButton.addAction(UIAction { [weak self] _ in self?.onLanguage() }, for: .touchUpInside)

        [waveform, timeLabel, spinner, hintLabel, stopButton, cancelButton, languageButton].forEach(addSubview)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        timeLabel.textColor = theme.label
        spinner.color = theme.secondaryLabel
        hintLabel.textColor = theme.secondaryLabel
        cancelButton.backgroundColor = theme.functionKey
        cancelButton.tintColor = theme.label
        languageButton.backgroundColor = theme.functionKey
        languageButton.setTitleColor(theme.label, for: .normal)
        waveform.color = theme.label
        updatePhaseAppearance()
    }

    func setLanguage(_ language: DictationLanguage) {
        languageButton.setTitle(language.shortTitle, for: .normal)
        languageButton.accessibilityLabel = L("言語 \(language.title)")
    }

    func setHint(_ text: String) {
        hintLabel.text = text
    }

    func setPhase(_ phase: Phase) {
        self.phase = phase
        switch phase {
        case .connecting:
            startedAt = nil
            waveform.reset()
            timeLabel.text = L("準備中…")
        case .recording:
            if startedAt == nil {
                startedAt = Date()
                clock?.invalidate()
                clock = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.tick() }
                }
                tick()
            }
        case .finishing:
            clock?.invalidate()
            clock = nil
            timeLabel.text = L("文字にしています…")
        }
        if phase != .recording, !UIAccessibility.isReduceMotionEnabled {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }
        setNeedsLayout()
        updatePhaseAppearance()
    }

    func push(level: Float) {
        waveform.push(level)
    }

    func stopClock() {
        clock?.invalidate()
        clock = nil
        startedAt = nil
        spinner.stopAnimating()
    }

    private func tick() {
        guard let startedAt else { return }
        let seconds = Int(Date().timeIntervalSince(startedAt))
        timeLabel.text = String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func updatePhaseAppearance() {
        let active = phase == .recording
        stopButton.backgroundColor = active ? theme.recording : theme.recording.withAlphaComponent(0.4)
        stopButton.isEnabled = phase != .finishing
        cancelButton.isEnabled = phase != .finishing
        waveform.alpha = active ? 1 : 0.35
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        let height = bounds.height
        let stopSize: CGFloat = min(72, height * 0.36)
        let controlsY = height - stopSize / 2 - 18
        stopButton.frame = CGRect(x: width / 2 - stopSize / 2, y: controlsY - stopSize / 2, width: stopSize, height: stopSize)
        stopButton.layer.cornerRadius = stopSize / 2
        stopGlyph.frame = CGRect(x: stopSize / 2 - 11, y: stopSize / 2 - 11, width: 22, height: 22)
        cancelButton.frame = CGRect(x: width / 2 - stopSize / 2 - 30 - 48, y: controlsY - 24, width: 48, height: 48)
        let languageWidth: CGFloat = 72
        languageButton.frame = CGRect(x: width / 2 + stopSize / 2 + 30, y: controlsY - 24, width: languageWidth, height: 48)
        timeLabel.frame = CGRect(x: 0, y: 10, width: width, height: 20)
        spinner.center = CGPoint(x: width / 2 - timeLabel.intrinsicContentSize.width / 2 - 18, y: timeLabel.frame.midY)
        waveform.frame = CGRect(x: 24, y: 34, width: width - 48, height: max(30, stopButton.frame.minY - 34 - 26))
        hintLabel.frame = CGRect(x: 16, y: waveform.frame.maxY + 2, width: width - 32, height: 20)
    }
}

/// Scrolling level bars.
private final class WaveformView: UIView {
    var color: UIColor = .label { didSet { setNeedsDisplay() } }
    private var levels: [CGFloat] = []
    private let capacity = 48

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reset() {
        levels.removeAll()
        setNeedsDisplay()
    }

    /// `rms` of the latest chunk; mapped to 0...1 on a -55...-10 dBFS scale.
    func push(_ rms: Float) {
        let db = 20 * log10(max(rms, 1e-6))
        let normalized = CGFloat(min(max((db + 55) / 45, 0), 1))
        let smoothed = levels.last.map { $0 * 0.35 + normalized * 0.65 } ?? normalized
        levels.append(smoothed)
        if levels.count > capacity { levels.removeFirst(levels.count - capacity) }
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let barWidth: CGFloat = 3
        let spacing = (bounds.width - barWidth * CGFloat(capacity)) / CGFloat(capacity - 1)
        context.setFillColor(color.cgColor)
        let padded = Array(repeating: CGFloat(0), count: capacity - levels.count) + levels
        for (index, level) in padded.enumerated() {
            let height = max(3, level * bounds.height)
            let x = CGFloat(index) * (barWidth + spacing)
            let bar = CGRect(x: x, y: bounds.midY - height / 2, width: barWidth, height: height)
            context.addPath(UIBezierPath(roundedRect: bar, cornerRadius: barWidth / 2).cgPath)
        }
        context.fillPath()
    }
}
