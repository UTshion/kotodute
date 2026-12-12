import UIKit

enum KeyboardChrome {
    static func canvas(_ trait: UITraitCollection) -> UIColor {
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.18, green: 0.18, blue: 0.19, alpha: 1)
            : UIColor(red: 0.82, green: 0.84, blue: 0.86, alpha: 1)
    }

    static func character(_ trait: UITraitCollection) -> UIColor {
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.40, green: 0.40, blue: 0.42, alpha: 1)
            : .white
    }

    static func function(_ trait: UITraitCollection) -> UIColor {
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.27, green: 0.27, blue: 0.29, alpha: 1)
            : UIColor(red: 0.67, green: 0.70, blue: 0.75, alpha: 1)
    }

    static func label(_ trait: UITraitCollection) -> UIColor {
        trait.userInterfaceStyle == .dark ? .white : .black
    }
}

final class FlickKeyboardView: UIView {
    var onInsert: (String) -> Void = { _ in }
    var onDelete: () -> Void = {}
    var onDakuten: () -> Void = {}
    var onRecord: () -> Void = {}
    var onCancel: () -> Void = {}
    var onMove: (Int) -> Void = { _ in }
    var onNextKeyboard: (UIButton) -> Void = { _ in }
    var recordTitle: String = "録音" {
        didSet {
            recordButton.setTitle(recordTitle, for: .normal)
            if (oldValue == "録音") != (recordTitle == "録音") {
                rebuild()
            }
        }
    }
    var returnTitle: String = "改行" {
        didSet { returnButton?.setTitle(returnTitle, for: .normal) }
    }

    enum InputSurface: Equatable {
        case general, email, url, webSearch, phone, decimal, numbers
    }

    private var inputSurface = InputSurface.general
    private var showsGlobe = true

    func apply(surface: InputSurface, showsGlobe: Bool) {
        let surfaceChanged = inputSurface != surface
        let globeChanged = self.showsGlobe != showsGlobe
        guard surfaceChanged || globeChanged else { return }
        inputSurface = surface
        self.showsGlobe = showsGlobe
        if surfaceChanged {
            switch surface {
            case .phone, .decimal, .numbers:
                board = .numbers
            case .url, .email:
                board = .letters
            case .general, .webSearch:
                board = .hiragana
            }
            shifted = false
        }
        rebuild()
    }

    private let recordButton = UIButton(type: .system)
    private let previewLabel = UILabel()
    private weak var returnButton: UIButton?
    private var board = Board.hiragana
    private var shifted = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        recordButton.addAction(UIAction { [weak self] _ in
            self?.onRecord()
        }, for: .touchUpInside)
        configurePreview()
        rebuild()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        recordButton.addAction(UIAction { [weak self] _ in
            self?.onRecord()
        }, for: .touchUpInside)
        configurePreview()
        rebuild()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            rebuild()
        }
    }

    func rebuild() {
        subviews.filter { $0 !== previewLabel }.forEach { $0.removeFromSuperview() }
        backgroundColor = KeyboardChrome.canvas(traitCollection)
        let column = UIStackView()
        column.axis = .vertical
        column.spacing = 8
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            column.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])

        let grid = UIStackView()
        grid.axis = .vertical
        grid.spacing = 8
        grid.distribution = .fillEqually
        for row in gridRows {
            grid.addArrangedSubview(line(for: row))
        }
        grid.setContentHuggingPriority(.defaultLow, for: .vertical)
        column.addArrangedSubview(grid)

        let bottom = bottomBar()
        bottom.heightAnchor.constraint(equalToConstant: 46).isActive = true
        bottom.setContentHuggingPriority(.required, for: .vertical)
        column.addArrangedSubview(bottom)
        bringSubviewToFront(previewLabel)
    }

    private func configurePreview() {
        previewLabel.font = .systemFont(ofSize: 32, weight: .regular)
        previewLabel.textAlignment = .center
        previewLabel.isHidden = true
        previewLabel.isAccessibilityElement = false
        previewLabel.isUserInteractionEnabled = false
        previewLabel.layer.cornerRadius = 8
        previewLabel.clipsToBounds = true
        addSubview(previewLabel)
    }

    private func showPreview(_ text: String, above key: UIView) {
        previewLabel.text = text
        previewLabel.textColor = KeyboardChrome.label(traitCollection)
        previewLabel.backgroundColor = KeyboardChrome.character(traitCollection)
        previewLabel.isHidden = false
        let size = CGSize(width: 52, height: 48)
        let origin = key.convert(CGPoint(x: key.bounds.midX, y: 0), to: self)
        previewLabel.bounds = CGRect(origin: .zero, size: size)
        previewLabel.center = CGPoint(x: origin.x, y: origin.y - 30)
    }

    private func hidePreview() {
        previewLabel.isHidden = true
    }

    private func line(for row: RowSpec) -> UIStackView {
        let line = UIStackView()
        line.axis = .horizontal
        line.spacing = 6
        line.distribution = row.inset ? .fill : .fillEqually
        let keys = row.items.map { control(for: $0) }
        if row.inset {
            let leading = UIView()
            let trailing = UIView()
            line.addArrangedSubview(leading)
            keys.forEach { line.addArrangedSubview($0) }
            line.addArrangedSubview(trailing)
            if let first = keys.first {
                leading.widthAnchor.constraint(equalTo: first.widthAnchor, multiplier: 0.5).isActive = true
                trailing.widthAnchor.constraint(equalTo: leading.widthAnchor).isActive = true
            }
        } else {
            keys.forEach { line.addArrangedSubview($0) }
        }
        if row.inset {
            for pair in zip(keys, keys.dropFirst()) {
                pair.1.widthAnchor.constraint(equalTo: pair.0.widthAnchor).isActive = true
            }
        }
        return line
    }

    private func bottomBar() -> UIStackView {
        let bar = UIStackView()
        bar.axis = .horizontal
        bar.spacing = 6
        bar.distribution = .fill
        for item in bottomItems {
            let view = control(for: item)
            bar.addArrangedSubview(view)
            if case .action(_, .space) = item {
                view.setContentHuggingPriority(.defaultLow, for: .horizontal)
                view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            } else {
                view.setContentHuggingPriority(.required, for: .horizontal)
                view.setContentCompressionResistancePriority(.required, for: .horizontal)
            }
        }
        return bar
    }

    private func control(for item: KeyItem) -> UIView {
        switch item {
        case .flick(let title, let chars):
            let shown = board == .letters && shifted ? title.uppercased() : title
            let values = chars.map { board == .letters && shifted ? $0.uppercased() : $0 }
            let key = FlickKey(
                title: shown,
                characters: values,
                font: .systemFont(ofSize: shown.count > 1 ? 13 : (board == .letters || board == .numbers || board == .symbols ? 20 : 25), weight: .regular),
                fill: KeyboardChrome.character(traitCollection),
                foreground: KeyboardChrome.label(traitCollection)
            )
            if shown.hasPrefix("、") {
                key.accessibilityLabel = "、"
            }
            key.onPreview = { [weak self, weak key] text in
                guard let self, let key else { return }
                self.showPreview(text, above: key)
            }
            key.onPreviewEnd = { [weak self] in self?.hidePreview() }
            key.onSelect = { [weak self] text in self?.onInsert(text) }
            return key
        case .action(let title, let action):
            if action == .record {
                style(recordButton, title: recordTitle, face: .function, access: recordTitle)
                let symbol = UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)
                recordButton.setImage(
                    recordTitle == "録音" ? UIImage(systemName: "mic", withConfiguration: symbol) : nil,
                    for: .normal
                )
                if recordTitle == "録音" {
                    recordButton.setTitleColor(.clear, for: .normal)
                }
                recordButton.backgroundColor = .clear
                recordButton.contentEdgeInsets = UIEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
                return recordButton
            }
            let button = UIButton(type: .system)
            let shown = action == .newline ? returnTitle : title
            let access = accessLabel(action, fallback: shown)
            style(button, title: shown, face: face(for: action), access: access)
            if action == .shift, shifted {
                button.backgroundColor = KeyboardChrome.character(traitCollection)
            }
            if action == .next {
                let symbol = UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)
                button.setImage(UIImage(systemName: "globe", withConfiguration: symbol), for: .normal)
                button.setTitle(nil, for: .normal)
                button.accessibilityLabel = "次へ"
                button.backgroundColor = .clear
                button.addTarget(self, action: #selector(forwardNext(_:)), for: .allTouchEvents)
            }
            button.addAction(UIAction { [weak self] _ in
                self?.perform(action)
            }, for: .touchUpInside)
            if action == .newline {
                returnButton = button
            }
            return button
        }
    }

    private func style(_ button: UIButton, title: String, face: KeyFace, access: String) {
        button.setTitle(title, for: .normal)
        button.setTitleColor(KeyboardChrome.label(traitCollection), for: .normal)
        button.tintColor = KeyboardChrome.label(traitCollection)
        button.titleLabel?.font = .systemFont(ofSize: 16, weight: .regular)
        button.backgroundColor = face == .character
            ? KeyboardChrome.character(traitCollection)
            : KeyboardChrome.function(traitCollection)
        button.layer.cornerRadius = 5
        button.contentEdgeInsets = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        button.accessibilityLabel = access
    }

    private func accessLabel(_ action: KeyAction, fallback: String) -> String {
        switch action {
        case .delete: "削除"
        case .shift: shifted ? "小" : "大"
        case .cancel: "取り消し"
        case .board:
            if fallback.contains("123") { "123" }
            else if fallback.contains("#") { "記号" }
            else { fallback }
        default: fallback
        }
    }

    private func face(for action: KeyAction) -> KeyFace {
        action == .space ? .character : .function
    }

    private func perform(_ action: KeyAction) {
        switch action {
        case .delete: onDelete()
        case .dakuten: onDakuten()
        case .space: onInsert(" ")
        case .newline: onInsert("\n")
        case .insert(let text): onInsert(text)
        case .board(let next):
            board = next
            shifted = false
            rebuild()
        case .shift:
            shifted.toggle()
            rebuild()
        case .record: onRecord()
        case .cancel: onCancel()
        case .next: break
        }
    }

    @objc private func forwardNext(_ sender: UIButton) {
        onNextKeyboard(sender)
    }

    private var gridRows: [RowSpec] {
        switch board {
        case .hiragana:
            kanaGrid(katakana: false)
        case .katakana:
            kanaGrid(katakana: true)
        case .letters:
            [
                RowSpec(items: characters("qwertyuiop")),
                RowSpec(items: characters("asdfghjkl"), inset: true),
                RowSpec(items: [.action("⇧", .shift)] + characters("zxcvbnm") + [.action("⌫", .delete)]),
            ]
        case .numbers:
            numberRows
        case .symbols:
            [
                RowSpec(items: characters("-/:")),
                RowSpec(items: characters(";()")),
                RowSpec(items: characters("@?!")),
                RowSpec(items: characters("、。#") + [.action("⌫", .delete)]),
            ]
        }
    }

    private var bottomItems: [KeyItem] {
        var items: [KeyItem] = []
        switch board {
        case .hiragana:
            items += [.action("ABC", .board(.letters)), .action("カナ", .board(.katakana))]
        case .katakana:
            items += [.action("あ", .board(.hiragana)), .action("ABC", .board(.letters))]
        case .letters:
            items += [.action("☆123", .board(.numbers)), .action("あいう", .board(.hiragana))]
        case .numbers:
            items += [.action("あいう", .board(.hiragana)), .action("記号", .board(.symbols))]
        case .symbols:
            items += [.action("あいう", .board(.hiragana)), .action("123", .board(.numbers))]
        }
        if showsGlobe {
            items.append(.action("", .next))
        }
        items.append(.action(recordTitle, .record))
        if recordTitle != "録音" {
            items.append(.action("取り消し", .cancel))
        }
        if board == .letters {
            items.append(contentsOf: letterTail)
        } else {
            items.append(.action("空白", .space))
        }
        items.append(.action(returnTitle, .newline))
        return items
    }

    private var letterTail: [KeyItem] {
        switch inputSurface {
        case .url:
            [.flick(".", ["."]), .flick("/", ["/"]), .action(".com", .insert(".com"))]
        case .email:
            [.action("空白", .space), .flick("@", ["@"]), .flick(".", ["."])]
        case .webSearch:
            [.action("空白", .space), .flick(".", ["."])]
        default:
            [.action("空白", .space)]
        }
    }

    private var numberRows: [RowSpec] {
        let last: [KeyItem]
        switch inputSurface {
        case .phone:
            last = characters("*0#") + [.action("⌫", .delete)]
        case .numbers:
            last = [.flick("0", ["0"]), .action("⌫", .delete)]
        default:
            last = characters(".") + characters("0") + [.action("⌫", .delete)]
        }
        return [
            RowSpec(items: characters("123")),
            RowSpec(items: characters("456")),
            RowSpec(items: characters("789")),
            RowSpec(items: last),
        ]
    }

    private func kanaGrid(katakana: Bool) -> [RowSpec] {
        hiraganaGrid.map { row in
            RowSpec(items: row.items.map { item in
                guard katakana else { return item }
                switch item {
                case .flick(let title, let chars):
                    return .flick(toKatakana(title), chars.map(toKatakana))
                default:
                    return item
                }
            })
        }
    }
}

private enum Board {
    case hiragana, katakana, letters, numbers, symbols
}

private enum KeyFace {
    case character, function
}

private enum KeyAction: Equatable {
    case delete, dakuten, space, newline, shift, record, cancel, next
    case insert(String)
    case board(Board)
}

private enum KeyItem {
    case flick(String, [String])
    case action(String, KeyAction)
}

private struct RowSpec {
    var items: [KeyItem]
    var inset = false
}

private let hiraganaGrid: [RowSpec] = [
    RowSpec(items: [
        .flick("あ", ["あ", "い", "う", "え", "お"]),
        .flick("か", ["か", "き", "く", "け", "こ"]),
        .flick("さ", ["さ", "し", "す", "せ", "そ"]),
    ]),
    RowSpec(items: [
        .flick("た", ["た", "ち", "つ", "て", "と"]),
        .flick("な", ["な", "に", "ぬ", "ね", "の"]),
        .flick("は", ["は", "ひ", "ふ", "へ", "ほ"]),
    ]),
    RowSpec(items: [
        .flick("ま", ["ま", "み", "む", "め", "も"]),
        .flick("や", ["や", "「", "ゆ", "」", "よ"]),
        .flick("ら", ["ら", "り", "る", "れ", "ろ"]),
    ]),
    RowSpec(items: [
        .action("゛゜", .dakuten),
        .flick("わ", ["わ", "を", "ん", "ー", "〜"]),
        .flick("、。?!", ["、", "。", "！", "？"]),
        .action("⌫", .delete),
    ]),
]

private func characters(_ text: String) -> [KeyItem] {
    text.map { .flick(String($0), [String($0)]) }
}

private func toKatakana(_ text: String) -> String {
    text.unicodeScalars.reduce(into: "") { result, scalar in
        let value = scalar.value
        if (0x3041...0x3096).contains(value), let converted = Unicode.Scalar(value + 0x60) {
            result.unicodeScalars.append(converted)
        } else {
            result.unicodeScalars.append(scalar)
        }
    }
}

private final class FlickKey: UIControl {
    var onSelect: (String) -> Void = { _ in }
    var onPreview: (String) -> Void = { _ in }
    var onPreviewEnd: () -> Void = {}
    private let characters: [String]
    private let label = UILabel()
    private let restingFill: UIColor
    private var origin: CGPoint = .zero

    init(title: String, characters: [String], font: UIFont, fill: UIColor, foreground: UIColor) {
        self.characters = characters
        restingFill = fill
        super.init(frame: .zero)
        label.text = title
        label.textColor = foreground
        label.textAlignment = .center
        label.font = font
        label.translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = title
        backgroundColor = fill
        layer.cornerRadius = 5
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        characters = []
        restingFill = .white
        super.init(coder: coder)
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        origin = touch.location(in: self)
        backgroundColor = KeyboardChrome.function(traitCollection)
        onPreview(choice(for: touch))
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        onPreview(choice(for: touch))
        return true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        backgroundColor = restingFill
        onPreviewEnd()
        guard let touch else { return }
        onSelect(choice(for: touch))
    }

    override func cancelTracking(with event: UIEvent?) {
        backgroundColor = restingFill
        onPreviewEnd()
    }

    private func choice(for touch: UITouch) -> String {
        let point = touch.location(in: self)
        let delta = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        let index = flickIndex(delta)
        return index < characters.count ? characters[index] : characters[0]
    }

    private func flickIndex(_ delta: CGPoint) -> Int {
        let threshold: CGFloat = 16
        if abs(delta.x) < threshold, abs(delta.y) < threshold { return 0 }
        if abs(delta.x) > abs(delta.y) {
            return delta.x < 0 ? 1 : min(3, characters.count - 1)
        }
        return delta.y < 0 ? min(2, characters.count - 1) : min(4, characters.count - 1)
    }
}
