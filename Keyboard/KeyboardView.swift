import UIKit

/// Events the key grid sends to the controller.
enum KeyEvent {
    /// A character key was tapped without flicking (eligible for toggle input).
    case tap(keyID: String, cycle: [String])
    /// A character key was flicked (or tapped with toggling unavailable).
    case flick(String)
    case modifier
    case advance
    case undo
    case mode
    case microphone
    case delete(repeating: Bool)
    case space
    case returnKey
    case trackpadBegan
    case trackpadMoved(Int)
    case trackpadEnded
}

/// Which of the system keyboard's key sounds a key plays.
enum KeySound {
    case character, delete, modifier

    /// The system keyboard's own sounds: key press click, delete, and modifier keys.
    var systemSoundID: UInt32 {
        switch self {
        case .character: 1104
        case .delete: 1155
        case .modifier: 1156
        }
    }
}

/// The 5×4 kana 10-key grid, laid out and touch-tracked by hand to match the system keyboard:
/// press highlights, a flick guide after holding, a balloon in the flick direction, delete
/// repeat, and the space-bar trackpad.
final class KeyboardView: UIView {
    var onEvent: (KeyEvent) -> Void = { _ in }
    /// A key went down (or delete repeated): play its sound and haptic.
    var onKeyDown: (KeySound) -> Void = { _ in }
    var onGlobe: (UIView, UIEvent?) -> Void = { _, _ in }

    private(set) var mode: KeyboardMode = .kana
    private var showsGlobe = false
    private var keyViews: [KeyView] = []
    private var theme = KeyboardTheme(UITraitCollection.current)
    private var trackers: [ObjectIdentifier: TouchTracker] = [:]
    private let flickGuide = FlickGuideView()
    private let balloon = FlickBalloonView()
    private var trackpadActive = false
    /// Touch timing for the typing diagnostics logged when the keyboard closes.
    private(set) var touchStats = TouchStats()

    /// Labels that depend on the text field and composing state.
    var spaceTitle = L("空白") { didSet { if oldValue != spaceTitle { refreshLabels() } } }
    var returnTitle = L("改行") { didSet { if oldValue != returnTitle { refreshLabels() } } }
    var returnIsAccent = false { didSet { if oldValue != returnIsAccent { refreshLabels() } } }
    /// While composing, the key left of わ is ゛゜小; otherwise it is 顔文字 (^_^).
    var isComposing = false { didSet { if oldValue != isComposing { refreshLabels() } } }
    var keyboardAppearance: UIKeyboardAppearance = .default {
        didSet { if oldValue != keyboardAppearance { restyle() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        clipsToBounds = false
        backgroundColor = .clear
        flickGuide.isHidden = true
        balloon.isHidden = true
        rebuild()
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitVerticalSizeClass.self]) { (view: KeyboardView, _: UITraitCollection) in
            view.restyle()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func resetTouchStats() { touchStats = TouchStats() }

    func configure(mode: KeyboardMode, showsGlobe: Bool) {
        guard mode != self.mode || showsGlobe != self.showsGlobe || keyViews.isEmpty else { return }
        self.mode = mode
        self.showsGlobe = showsGlobe
        rebuild()
    }

    // MARK: Building

    private func rebuild() {
        cancelAllTouches()
        keyViews.forEach { $0.removeFromSuperview() }
        keyViews = KeyboardLayout.keys(for: mode, showsGlobe: showsGlobe).map { KeyView(spec: $0) }
        keyViews.forEach(addSubview)
        addSubview(flickGuide)
        addSubview(balloon)
        restyle()
        setNeedsLayout()
    }

    private func restyle() {
        theme = KeyboardTheme(traitCollection, appearance: keyboardAppearance)
        let metrics = KeyboardTheme.Metrics.make(for: traitCollection, width: bounds.width)
        for key in keyViews {
            key.apply(theme: theme, metrics: metrics, mode: mode)
        }
        flickGuide.apply(theme: theme, metrics: metrics)
        balloon.apply(theme: theme, metrics: metrics)
        refreshLabels()
    }

    private func refreshLabels() {
        for key in keyViews {
            switch key.spec.kind {
            case .space:
                key.setTitle(spaceTitle)
            case .returnKey:
                key.setTitle(returnTitle)
                key.isAccent = returnIsAccent
            case .mode:
                key.setTitle(mode.modeKeyTitle)
            case .modifier:
                key.setModifier(mode: mode, composing: isComposing)
            default:
                break
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let metrics = KeyboardTheme.Metrics.make(for: traitCollection, width: bounds.width)
        let cellWidth = (bounds.width - metrics.sideInset * 2) / 5
        let cellHeight = (bounds.height - metrics.topInset - metrics.bottomInset) / 4
        for key in keyViews {
            let spec = key.spec
            let cell = CGRect(
                x: metrics.sideInset + CGFloat(spec.column) * cellWidth,
                y: metrics.topInset + CGFloat(spec.row) * cellHeight,
                width: cellWidth,
                height: cellHeight * CGFloat(spec.rowSpan)
            )
            key.touchFrame = cell
            key.frame = cell.insetBy(dx: metrics.horizontalGap / 2, dy: metrics.verticalGap / 2)
        }
    }

    // MARK: Hit testing

    /// Nearest key to a point, so touches in the gaps still land on a key like the system keyboard.
    private func key(at point: CGPoint) -> KeyView? {
        if let direct = keyViews.first(where: { $0.touchFrame.contains(point) }) { return direct }
        return keyViews.min { distance($0.touchFrame, point) < distance($1.touchFrame, point) }
    }

    private func distance(_ rect: CGRect, _ point: CGPoint) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return hypot(dx, dy)
    }

    // MARK: Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            touchStats.record(latencyOf: touch)
            // Rolling over to a new key commits the keys still held, as the system keyboard does.
            // Their latest position may not have been delivered as a move yet, so read it from
            // the touch itself: a flick under way then still counts as that flick.
            for (id, tracker) in trackers where tracker.key.spec.isCharacter {
                let current = tracker.touch?.location(in: self) ?? tracker.lastPoint
                move(tracker, to: current)
                finish(tracker, at: current, cancelled: false)
                trackers[id] = nil
            }
            let point = touch.location(in: self)
            guard let key = key(at: point) else { continue }
            let tracker = TouchTracker(key: key, start: point)
            tracker.touch = touch
            trackers[ObjectIdentifier(touch)] = tracker
            begin(tracker, event: event)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let tracker = trackers[ObjectIdentifier(touch)] else { continue }
            move(tracker, to: touch.location(in: self))
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            touchStats.record(latencyOf: touch)
            guard let tracker = trackers.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            if case .globe = tracker.key.spec.kind {
                // Key views don't take touches, so this view is the one that received them;
                // the system looks the touch up by view to tell a tap from a long press.
                onGlobe(self, event)
            }
            let point = touch.location(in: self)
            if tracker.key.spec.isCharacter {
                // A quick flick can lift before any move reaches us; the direction must come
                // from where the finger left, or the flick turns into a tap (and, after a tap on
                // the same key, into a toggle that replaces the previous character).
                move(tracker, to: point)
            }
            finish(tracker, at: point, cancelled: false)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let tracker = trackers.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            if case .globe = tracker.key.spec.kind {
                onGlobe(self, event)
            }
            if tracker.key.spec.isCharacter { touchStats.cancelledCharacters += 1 }
            finish(tracker, at: tracker.lastPoint, cancelled: true)
        }
    }

    private func cancelAllTouches() {
        for tracker in trackers.values {
            tracker.timer?.invalidate()
            tracker.key.isPressed = false
        }
        trackers.removeAll()
        hideFlickUI()
        if trackpadActive { endTrackpad() }
    }

    private func begin(_ tracker: TouchTracker, event: UIEvent?) {
        let key = tracker.key
        key.isPressed = true
        onKeyDown(key.spec.sound)
        switch key.spec.kind {
        case .character:
            // Holding still shows the guide with every direction.
            tracker.timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self, weak tracker] _ in
                MainActor.assumeIsolated {
                    guard let self, let tracker, tracker.direction == nil else { return }
                    self.showGuide(for: tracker)
                }
            }
        case .delete:
            onEvent(.delete(repeating: false))
            tracker.timer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self, weak tracker] _ in
                MainActor.assumeIsolated {
                    guard let self, let tracker else { return }
                    self.startDeleteRepeat(tracker)
                }
            }
        case .space:
            tracker.timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self, weak tracker] _ in
                MainActor.assumeIsolated {
                    guard let self, let tracker, !tracker.movedOff else { return }
                    tracker.isTrackpad = true
                    self.beginTrackpad()
                }
            }
        case .globe:
            onGlobe(self, event)
        default:
            break
        }
    }

    private func move(_ tracker: TouchTracker, to point: CGPoint) {
        tracker.lastPoint = point
        let key = tracker.key
        switch key.spec.kind {
        case .character(_, _, let flicks, _):
            let direction = FlickDirection(delta: CGPoint(x: point.x - tracker.start.x, y: point.y - tracker.start.y))
            let available = direction.map { flicks.indices.contains($0.index) && !flicks[$0.index].isEmpty } ?? true
            let resolved = available ? direction : nil
            guard resolved != tracker.direction || tracker.direction == nil else { return }
            tracker.direction = resolved
            if let resolved {
                tracker.timer?.invalidate()
                flickGuide.isHidden = true
                showBalloon(flicks[resolved.index], from: key, direction: resolved)
            } else {
                balloon.isHidden = true
                if tracker.guideShown { showGuide(for: tracker) }
            }
        case .space where tracker.isTrackpad:
            let steps = Int((point.x - tracker.trackpadAnchor) / 9)
            if steps != 0 {
                tracker.trackpadAnchor += CGFloat(steps) * 9
                onEvent(.trackpadMoved(steps))
            }
        default:
            let inside = key.frame.insetBy(dx: -20, dy: -20).contains(point)
            tracker.movedOff = !inside
            key.isPressed = inside
            if case .space = key.spec.kind, !inside { tracker.timer?.invalidate() }
        }
    }

    private func finish(_ tracker: TouchTracker, at point: CGPoint, cancelled: Bool) {
        tracker.timer?.invalidate()
        tracker.repeatTimer?.invalidate()
        let key = tracker.key
        key.isPressed = false
        defer { hideFlickUI() }
        if tracker.isTrackpad {
            endTrackpad()
            return
        }
        guard !cancelled else { return }
        switch key.spec.kind {
        case .character(let id, _, let flicks, let cycle):
            touchStats.recordCharacter(flicked: tracker.direction != nil,
                                       distance: hypot(point.x - tracker.start.x, point.y - tracker.start.y))
            if let direction = tracker.direction {
                onEvent(.flick(flicks[direction.index]))
            } else {
                onEvent(.tap(keyID: id, cycle: cycle))
            }
        case .delete, .globe:
            break
        default:
            guard !tracker.movedOff else { return }
            switch key.spec.kind {
            case .modifier: onEvent(.modifier)
            case .advance: onEvent(.advance)
            case .undo: onEvent(.undo)
            case .mode: onEvent(.mode)
            case .microphone: onEvent(.microphone)
            case .space: onEvent(.space)
            case .returnKey: onEvent(.returnKey)
            default: break
            }
        }
    }

    // MARK: Delete repeat

    private func startDeleteRepeat(_ tracker: TouchTracker) {
        tracker.repeatStarted = Date()
        onKeyDown(.delete)
        onEvent(.delete(repeating: true))
        scheduleDeleteRepeat(tracker, after: 0.1)
    }

    private func scheduleDeleteRepeat(_ tracker: TouchTracker, after interval: TimeInterval) {
        tracker.repeatTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self, weak tracker] _ in
            MainActor.assumeIsolated {
                guard let self, let tracker, self.trackers.values.contains(where: { $0 === tracker }) else { return }
                self.onKeyDown(.delete)
                self.onEvent(.delete(repeating: true))
                // Speeds up after holding, like the system keyboard.
                let held = Date().timeIntervalSince(tracker.repeatStarted ?? Date())
                self.scheduleDeleteRepeat(tracker, after: held > 1.5 ? 0.05 : 0.1)
            }
        }
    }

    // MARK: Trackpad

    private func beginTrackpad() {
        trackpadActive = true
        if let tracker = trackers.values.first(where: { $0.isTrackpad }) {
            tracker.trackpadAnchor = tracker.lastPoint.x
        }
        UIView.animate(withDuration: 0.15) {
            self.keyViews.forEach { $0.setTrackpadMode(true) }
        }
        onEvent(.trackpadBegan)
    }

    private func endTrackpad() {
        trackpadActive = false
        UIView.animate(withDuration: 0.15) {
            self.keyViews.forEach { $0.setTrackpadMode(false) }
        }
        onEvent(.trackpadEnded)
    }

    // MARK: Flick UI

    private func showGuide(for tracker: TouchTracker) {
        guard case .character(_, _, let flicks, _) = tracker.key.spec.kind else { return }
        tracker.guideShown = true
        flickGuide.show(flicks: flicks, around: tracker.key.frame, mode: mode)
        bringSubviewToFront(flickGuide)
    }

    private func showBalloon(_ text: String, from key: KeyView, direction: FlickDirection) {
        balloon.show(text, from: key.frame, direction: direction, mode: mode)
        bringSubviewToFront(balloon)
    }

    private func hideFlickUI() {
        flickGuide.isHidden = true
        balloon.isHidden = true
    }
}

// MARK: - Touch tracking

private final class TouchTracker {
    let key: KeyView
    weak var touch: UITouch?
    let start: CGPoint
    var lastPoint: CGPoint
    var direction: FlickDirection?
    var guideShown = false
    var movedOff = false
    var isTrackpad = false
    var trackpadAnchor: CGFloat = 0
    var timer: Timer?
    var repeatTimer: Timer?
    var repeatStarted: Date?

    init(key: KeyView, start: CGPoint) {
        self.key = key
        self.start = start
        self.lastPoint = start
    }
}

/// How late touches reach the keyboard, and how many key presses the system cancelled.
struct TouchStats {
    var touches = 0
    var maxLatency: TimeInterval = 0
    var lateOver50ms = 0
    var lateOver100ms = 0
    var cancelledCharacters = 0
    var taps = 0
    var flicks = 0
    /// Taps that moved almost far enough to be flicks: a sign the flick threshold is too high.
    var nearFlickTaps = 0

    /// Time from the touch happening to this code seeing it (both on the system uptime clock).
    mutating func record(latencyOf touch: UITouch) {
        let latency = ProcessInfo.processInfo.systemUptime - touch.timestamp
        touches += 1
        maxLatency = max(maxLatency, latency)
        if latency > 0.05 { lateOver50ms += 1 }
        if latency > 0.1 { lateOver100ms += 1 }
    }

    mutating func recordCharacter(flicked: Bool, distance: CGFloat) {
        if flicked {
            flicks += 1
        } else {
            taps += 1
            if distance >= 10 { nearFlickTaps += 1 }
        }
    }

    var summary: String {
        L("タッチ \(touches) 回（最大遅延 \(decimal(maxLatency * 1000, 0)) ms、50 ms 超 \(lateOver50ms) 回、100 ms 超 \(lateOver100ms) 回）、文字キー タップ \(taps) 回（10 pt 以上動いたもの \(nearFlickTaps) 回）・フリック \(flicks) 回、取り消された文字キー \(cancelledCharacters) 回")
    }
}

enum FlickDirection: Equatable {
    case left, up, right, down

    /// Index into a key's `flicks` array (0 is the center).
    var index: Int {
        switch self {
        case .left: 1
        case .up: 2
        case .right: 3
        case .down: 4
        }
    }

    init?(delta: CGPoint) {
        let threshold: CGFloat = 18
        guard hypot(delta.x, delta.y) >= threshold else { return nil }
        if abs(delta.x) > abs(delta.y) {
            self = delta.x < 0 ? .left : .right
        } else {
            self = delta.y < 0 ? .up : .down
        }
    }
}

// MARK: - Key view

final class KeyView: UIView {
    let spec: KeySpec
    /// The key's share of the grid, gaps included; touches anywhere in it hit this key.
    var touchFrame: CGRect = .zero
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let iconView = UIImageView()
    private var theme = KeyboardTheme(UITraitCollection.current)
    private var trackpadMode = false

    var isPressed = false { didSet { if oldValue != isPressed { updateColors() } } }
    var isAccent = false { didSet { if oldValue != isAccent { updateColors() } } }

    init(spec: KeySpec) {
        self.spec = spec
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowRadius = 0
        layer.shadowOpacity = 1
        titleLabel.textAlignment = .center
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.6
        subtitleLabel.textAlignment = .center
        subtitleLabel.font = .systemFont(ofSize: 9)
        iconView.contentMode = .center
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addSubview(iconView)
        configureContent()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func configureContent() {
        var symbol: String?
        switch spec.kind {
        case .character(_, let label, _, _):
            titleLabel.text = label
            accessibilityLabel = label == "、。?!" ? "、" : label
        case .modifier:
            titleLabel.text = "゛゜小"
            accessibilityLabel = L("濁点")
        case .advance:
            symbol = "arrow.right"
            accessibilityLabel = L("文字送り")
        case .undo:
            symbol = "arrow.uturn.backward"
            accessibilityLabel = L("取り消す")
        case .mode:
            accessibilityLabel = L("入力モード")
        case .microphone:
            symbol = "mic"
            accessibilityLabel = L("音声入力")
            accessibilityIdentifier = "voiceKey"
        case .globe:
            symbol = "globe"
            accessibilityLabel = L("次のキーボード")
        case .delete:
            symbol = "delete.left"
            accessibilityLabel = L("削除")
        case .space:
            accessibilityLabel = L("空白")
        case .returnKey:
            accessibilityIdentifier = "returnKey"
        }
        if let symbol {
            iconView.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .regular))
        }
    }

    func apply(theme: KeyboardTheme, metrics: KeyboardTheme.Metrics, mode: KeyboardMode) {
        self.theme = theme
        layer.cornerRadius = metrics.cornerRadius
        layer.shadowColor = theme.keyShadow.cgColor
        switch spec.kind {
        case .character(_, let label, _, _):
            let kana = mode == .kana && !label.contains("?")
            titleLabel.font = kana ? metrics.characterFont : metrics.alphabetFont
            if mode == .number, label.count == 1 {
                titleLabel.font = metrics.characterFont
                subtitleLabel.text = KeyboardLayout.subtitle(for: label, mode: mode)
            } else {
                subtitleLabel.text = nil
            }
        case .modifier:
            titleLabel.font = metrics.functionFont
        default:
            titleLabel.font = metrics.functionFont
        }
        updateColors()
        setNeedsLayout()
    }

    func setTitle(_ title: String) {
        titleLabel.text = title
        if case .returnKey = spec.kind { accessibilityLabel = title }
        if case .space = spec.kind { accessibilityLabel = title }
        if case .mode = spec.kind { accessibilityLabel = title }
        setNeedsLayout()
    }

    func setModifier(mode: KeyboardMode, composing: Bool) {
        if mode == .alphabet {
            titleLabel.text = "a/A"
            accessibilityLabel = L("大文字小文字")
        } else if composing {
            titleLabel.text = "゛゜小"
            accessibilityLabel = L("濁点")
        } else {
            titleLabel.text = "^_^"
            accessibilityLabel = L("顔文字")
        }
    }

    func setTrackpadMode(_ enabled: Bool) {
        trackpadMode = enabled
        titleLabel.alpha = enabled ? 0 : 1
        subtitleLabel.alpha = enabled ? 0 : 1
        iconView.alpha = enabled ? 0 : 1
        updateColors()
    }

    private func updateColors() {
        let foreground: UIColor
        if trackpadMode {
            backgroundColor = theme.functionKey.withAlphaComponent(0.6)
            foreground = theme.label
        } else if isAccent, !isPressed {
            backgroundColor = theme.accent
            foreground = .white
        } else {
            // Like the system keyboard, every key shares one gray; only the key being
            // touched or flicked lights up.
            backgroundColor = isPressed ? theme.keyPressed : theme.key
            foreground = theme.label
        }
        titleLabel.textColor = foreground
        subtitleLabel.textColor = theme.secondaryLabel
        iconView.tintColor = foreground
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
        iconView.frame = bounds
        if subtitleLabel.text != nil {
            titleLabel.frame = CGRect(x: 2, y: bounds.height * 0.08, width: bounds.width - 4, height: bounds.height * 0.6)
            subtitleLabel.frame = CGRect(x: 2, y: bounds.height * 0.62, width: bounds.width - 4, height: bounds.height * 0.3)
        } else {
            titleLabel.frame = bounds.insetBy(dx: 4, dy: 2)
            subtitleLabel.frame = .zero
        }
    }
}

// MARK: - Flick guide and balloon

/// One glass bubble with a character, as in the system keyboard's flick guide.
private final class GlassPetal: UIVisualEffectView {
    let label = UILabel()

    init(tint: UIColor?) {
        let glass = UIGlassEffect(style: .regular)
        glass.tintColor = tint
        super.init(effect: glass)
        isUserInteractionEnabled = false
        label.textAlignment = .center
        contentView.addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var tint: UIColor? {
        get { (effect as? UIGlassEffect)?.tintColor }
        set {
            let glass = UIGlassEffect(style: .regular)
            glass.tintColor = newValue
            effect = glass
        }
    }

    func place(_ frame: CGRect, cornerRadius: CGFloat) {
        self.frame = frame
        cornerConfiguration = .uniformCorners(radius: .fixed(cornerRadius))
        label.frame = contentView.bounds
    }
}

/// The cross of characters shown while a key is held: glass bubbles floating over the keys,
/// merged into one shape like the system keyboard's, with the held character tinted.
private final class FlickGuideView: UIVisualEffectView {
    private var petals: [GlassPetal] = []
    private var theme = KeyboardTheme(UITraitCollection.current)
    private var metrics: KeyboardTheme.Metrics?

    init() {
        let container = UIGlassContainerEffect()
        // Bubbles closer than this melt together, so the cross reads as one piece of glass.
        container.spacing = 10
        super.init(effect: container)
        isUserInteractionEnabled = false
        petals = (0..<5).map { _ in
            let petal = GlassPetal(tint: nil)
            contentView.addSubview(petal)
            return petal
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func apply(theme: KeyboardTheme, metrics: KeyboardTheme.Metrics) {
        self.theme = theme
        self.metrics = metrics
        petals[0].tint = theme.accent
    }

    func show(flicks: [String], around key: CGRect, mode: KeyboardMode) {
        guard let metrics, let host = superview else { return }
        frame = host.bounds.insetBy(dx: 0, dy: -key.height)
        let local = key.offsetBy(dx: 0, dy: key.height)
        let size = CGSize(width: key.width * 0.96, height: key.height * 0.96)
        let offsets: [CGPoint] = [
            .zero,
            CGPoint(x: -key.width, y: 0),
            CGPoint(x: 0, y: -key.height),
            CGPoint(x: key.width, y: 0),
            CGPoint(x: 0, y: key.height),
        ]
        for (index, petal) in petals.enumerated() {
            let text = index < flicks.count ? flicks[index] : ""
            petal.isHidden = text.isEmpty
            petal.label.text = text
            petal.label.font = mode == .kana ? metrics.characterFont : metrics.alphabetFont
            petal.label.textColor = index == 0 ? .white : theme.label
            let center = CGPoint(x: local.midX + offsets[index].x, y: local.midY + offsets[index].y)
            petal.place(CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                               width: size.width, height: size.height),
                        cornerRadius: metrics.cornerRadius + 2)
        }
        isHidden = false
    }
}

/// The enlarged character shown in the flick direction: a tinted glass bubble over the keys.
private final class FlickBalloonView: UIView {
    private let petal = GlassPetal(tint: nil)
    private var theme = KeyboardTheme(UITraitCollection.current)
    private var metrics: KeyboardTheme.Metrics?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        addSubview(petal)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func apply(theme: KeyboardTheme, metrics: KeyboardTheme.Metrics) {
        self.theme = theme
        self.metrics = metrics
        petal.tint = theme.accent
    }

    func show(_ text: String, from key: CGRect, direction: FlickDirection, mode: KeyboardMode) {
        guard let metrics else { return }
        let size = CGSize(width: key.width * 1.1, height: key.height * 1.1)
        var center = CGPoint(x: key.midX, y: key.midY)
        switch direction {
        case .left: center.x -= key.width * 0.85
        case .right: center.x += key.width * 0.85
        case .up: center.y -= key.height * 0.9
        case .down: center.y += key.height * 0.9
        }
        frame = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
        petal.place(bounds, cornerRadius: metrics.cornerRadius + 3)
        petal.label.text = text
        petal.label.textColor = .white
        petal.label.font = .systemFont(ofSize: (mode == .kana ? metrics.characterFont.pointSize : metrics.alphabetFont.pointSize) + 8,
                                       weight: .medium)
        isHidden = false
    }
}
