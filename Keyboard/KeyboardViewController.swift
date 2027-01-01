import AudioToolbox
import KanaKanjiConversion
import UIKit

/// Japanese kana 10-key keyboard with on-device dictation.
///
/// Typing mirrors the system Kana keyboard: toggle input, flicks, ゛゜小, underlined composing
/// text confirmed with 確定, and 次候補 cycling through kana-kanji conversions (`KanaKanjiEngine`)
/// and hiragana / katakana candidates.
/// Dictation records here and is recognised by the containing app (see `DictationChannel`).
final class KeyboardViewController: UIInputViewController {
    private let candidateBar = CandidateBarView()
    private let keyboardView = KeyboardView()
    private let recordingPanel = RecordingPanelView()
    private let dictation = DictationController()
    private var heightConstraint: NSLayoutConstraint?
    private var keyHaptic: UIImpactFeedbackGenerator?
    private var playsKeySounds = false
    private static let soundQueue = DispatchQueue(label: "kotodute.key-sound", qos: .userInteractive)
    private let outcomeHaptic = UINotificationFeedbackGenerator()

    // Typing state
    private var mode: KeyboardMode = .kana
    private var lastKeyboardType: UIKeyboardType?
    private var composing = ""
    private var composingIsMarked = false
    /// What each candidate puts in the document (a first-clause conversion plus the rest of the
    /// reading), with the bar's label and the conversion it came from (nil for kana variants).
    private var candidates: [String] = []
    private var candidateLabels: [String] = []
    private var conversions: [KanaKanjiEngine.Conversion?] = []
    private var selectedCandidate: Int?
    /// The reading the candidates belong to. While a conversion runs in the background the bar
    /// keeps showing the previous candidates, so this can lag behind `composing`.
    private var candidatesReading: String?
    /// False while the candidates are only kana forms shown until the converter answers.
    private var candidatesAreConverted = false
    private var conversionTask: Task<Void, Never>?
    /// Conversion timing and composing resets, logged with the touch timing when the keyboard
    /// closes so lag can be traced without logging on every key.
    private var conversionStats = ConversionStats()
    private var kanaKanji: KanaKanjiEngine?
    /// Typing settings, read when the keyboard appears rather than from the shared defaults on
    /// every key press (they can only change in the app, while the keyboard is hidden).
    private var usesMarkedText = true
    private var flickOnly = false
    private var toggle: (keyID: String, cycle: [String], index: Int)?
    /// When a character key was last tapped: tapping the same key again after a pause starts a
    /// new character instead of cycling (にの rather than ね), like the system keyboard.
    private var lastTapTime = Date.distantPast
    private static let toggleTimeout: TimeInterval = 1.0
    private var lastOwnEdit = Date.distantPast
    private var showingKaomoji = false

    private static let kaomoji = [
        "(^_^)", "(^o^)", "(*^^*)", "(^^;", "(T_T)", "(>_<)", "(・ω・)", "(´・ω・`)",
        "(￣▽￣)", "(≧▽≦)", "＼(^o^)／", "m(_ _)m", "(^_-)-☆", "( ´ ▽ ` )", "orz", "(・∀・)",
    ]

    // Dictation state
    private var lastDictation: (text: String, sessionID: String)?
    private var livePartial = ""
    private var messageTask: Task<Void, Never>?

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        SystemLog.source = .keyboard
        hasDictationKey = true
        view.backgroundColor = .clear
        SystemLog.info("keyboard", L("キーボードを読み込みました（\(processMemoryMegabytes()) MB）"))

        let root = UIView()
        root.translatesAutoresizingMaskIntoConstraints = false
        root.backgroundColor = .clear
        view.addSubview(root)

        [candidateBar, keyboardView, recordingPanel].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview($0)
        }
        recordingPanel.isHidden = true

        let height = root.heightAnchor.constraint(equalToConstant: totalHeight())
        height.priority = UILayoutPriority(999)
        heightConstraint = height
        let barHeight = candidateBar.heightAnchor.constraint(equalToConstant: metrics.candidateBarHeight)
        barHeightConstraint = barHeight
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            root.topAnchor.constraint(equalTo: view.topAnchor),
            root.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            height,
            candidateBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            candidateBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            candidateBar.topAnchor.constraint(equalTo: root.topAnchor),
            barHeight,
            keyboardView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            keyboardView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            keyboardView.topAnchor.constraint(equalTo: candidateBar.bottomAnchor),
            keyboardView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            recordingPanel.leadingAnchor.constraint(equalTo: keyboardView.leadingAnchor),
            recordingPanel.trailingAnchor.constraint(equalTo: keyboardView.trailingAnchor),
            recordingPanel.topAnchor.constraint(equalTo: keyboardView.topAnchor),
            recordingPanel.bottomAnchor.constraint(equalTo: keyboardView.bottomAnchor),
        ])
        root.bringSubviewToFront(keyboardView)
        root.bringSubviewToFront(recordingPanel)

        keyboardView.onEvent = { [weak self] event in self?.handle(event) }
        keyboardView.onKeyDown = { [weak self] sound in self?.keyDownFeedback(sound) }
        keyboardView.onGlobe = { [weak self] view, event in
            self?.handleInputModeList(from: view, with: event ?? UIEvent())
        }
        candidateBar.onCandidate = { [weak self] index in self?.chooseCandidate(index) }
        candidateBar.onAction = { [weak self] action in self?.perform(action) }
        candidateBar.onMicrophone = { [weak self] in self?.toggleDictation() }
        recordingPanel.onStop = { [weak self] in self?.dictation.stop() }
        recordingPanel.onCancel = { [weak self] in self?.dictation.cancel() }
        recordingPanel.onLanguage = { [weak self] in self?.cycleLanguage() }
        configureDictation()
        dictation.attach(to: root)
        applyTheme()
        applyTextTraits(force: true)
        NotificationCenter.default.addObserver(forName: .NSExtensionHostDidEnterBackground, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.logTypingDiagnostics() }
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitVerticalSizeClass.self]) { (controller: KeyboardViewController, _: UITraitCollection) in
            controller.applyTheme()
            controller.view.setNeedsLayout()
        }
    }

    private var barHeightConstraint: NSLayoutConstraint?

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        DictationChannel.writeKeyboardStatus(.init(updatedAt: Date(), hasFullAccess: hasFullAccess))
        // The app may have downloaded the conversion model since the engine was created.
        if kanaKanji?.usesNeuralModel == false, composing.isEmpty { kanaKanji = nil }
        usesMarkedText = DictationSettings.markedText
        flickOnly = DictationSettings.flickOnly
        // Sounds, like haptics, need full access in a keyboard extension.
        playsKeySounds = DictationSettings.keySounds && hasFullAccess
        if DictationSettings.keyHaptics, hasFullAccess {
            keyHaptic = UIImpactFeedbackGenerator(style: .light)
            keyHaptic?.prepare()
        } else {
            keyHaptic = nil
        }
        applyTextTraits(force: true)
        showIdleBar()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        stopDelayingKeyTouches()
        dictation.warmUp()
    }

    /// The system's screen-edge gesture recognizers (home indicator, edge swipes) sit on the
    /// keyboard's window and hold back touches near the bottom edge until they rule out a swipe,
    /// which makes the bottom row feel late. Keys should see touches at once, as on the system
    /// keyboard; the gestures themselves still work.
    private func stopDelayingKeyTouches() {
        var current: UIView? = view
        while let view = current {
            for recognizer in view.gestureRecognizers ?? [] where recognizer.delaysTouchesBegan {
                recognizer.delaysTouchesBegan = false
            }
            current = view.superview
        }
        for recognizer in view.window?.gestureRecognizers ?? [] where recognizer.delaysTouchesBegan {
            recognizer.delaysTouchesBegan = false
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        logTypingDiagnostics()
        commitComposing()
        dictation.finishIfNeeded()
        // Lets storage growth be traced to the keyboard process (WebKit capture runs elsewhere).
        SystemLog.info("disk", L("キーボードの書き込み累計 \(DiskMonitor.megabytes(Int64(DiskMonitor.processBytesWritten())))"))
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        heightConstraint?.constant = totalHeight()
        barHeightConstraint?.constant = metrics.candidateBarHeight
    }

    private var metrics: KeyboardTheme.Metrics {
        KeyboardTheme.Metrics.make(for: traitCollection, width: view.bounds.width)
    }

    private func totalHeight() -> CGFloat {
        metrics.candidateBarHeight + metrics.keyAreaHeight
    }

    private var appliedAppearance: UIKeyboardAppearance?

    private func applyTheme() {
        let appearance = textDocumentProxy.keyboardAppearance ?? .default
        appliedAppearance = appearance
        let theme = KeyboardTheme(traitCollection, appearance: appearance)
        keyboardView.keyboardAppearance = appearance
        candidateBar.apply(theme: theme)
        recordingPanel.apply(theme: theme)
    }

    /// Text changes arrive for every edit; only a new keyboard appearance needs restyling
    /// (applying the theme rebuilds the candidate bar).
    private func applyThemeIfAppearanceChanged() {
        guard (textDocumentProxy.keyboardAppearance ?? .default) != appliedAppearance else { return }
        applyTheme()
    }

    // MARK: Host text changes

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        applyTextTraits(force: false)
        applyThemeIfAppearanceChanged()
        hostChangedTextIfNotOurs()
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        hostChangedTextIfNotOurs()
    }

    /// The host commits marked text itself when the user taps elsewhere; forget our composing
    /// state then, but not for callbacks caused by our own edits.
    private func hostChangedTextIfNotOurs() {
        let sinceOwnEdit = Date().timeIntervalSince(lastOwnEdit)
        guard sinceOwnEdit > 0.4 else { return }
        if !composing.isEmpty {
            conversionStats.composingResets += 1
            if sinceOwnEdit < 2 { conversionStats.composingResetsSoonAfterEdit += 1 }
            composing = ""
            conversionTask?.cancel()
            conversionTask = nil
            clearCandidates()
            kanaKanji?.reset()
            refreshComposingUI()
        }
        toggle = nil
    }

    private func applyTextTraits(force: Bool) {
        let type = textDocumentProxy.keyboardType ?? .default
        // Like the system keyboard, URL and e-mail fields open on letters and numeric fields on
        // numbers; returning to an ordinary field goes back to kana.
        func preferredMode(_ type: UIKeyboardType?) -> KeyboardMode? {
            switch type {
            case .URL, .emailAddress: .alphabet
            case .numberPad, .phonePad, .decimalPad, .asciiCapableNumberPad, .numbersAndPunctuation: .number
            default: nil
            }
        }
        if force || type != lastKeyboardType {
            let previous = preferredMode(lastKeyboardType)
            lastKeyboardType = type
            if let preferred = preferredMode(type) {
                mode = preferred
            } else if previous != nil {
                mode = .kana
            }
        }
        keyboardView.configure(mode: mode, showsGlobe: needsInputModeSwitchKey)
        candidateBar.showsMicrophone = needsInputModeSwitchKey
        refreshComposingUI()
    }

    // MARK: Key events

    /// The system keyboard's sounds, played directly: `playInputClick` has only the one click
    /// for every key (and only sounds when the root input view adopts UIInputViewAudioFeedback).
    /// Played from a background queue: the call talks to the audio server and can take a few
    /// milliseconds, which the touch handling shouldn't wait for.
    private func keyDownFeedback(_ sound: KeySound) {
        if playsKeySounds {
            let id = sound.systemSoundID
            Self.soundQueue.async { AudioServicesPlaySystemSound(id) }
        }
        keyHaptic?.impactOccurred()
        keyHaptic?.prepare()
    }

    private func handle(_ event: KeyEvent) {
        if case .tap = event {} else if case .undo = event {} else { toggle = nil }
        let wasShowingKaomoji = showingKaomoji
        showingKaomoji = false
        switch event {
        case .tap(let keyID, let cycle):
            tapCharacter(keyID: keyID, cycle: cycle)
        case .flick(let text):
            type(text)
        case .modifier:
            if mode == .alphabet || !composing.isEmpty {
                applyModifier()
            } else if !wasShowingKaomoji {
                // ^_^ opens the face list in the candidate bar, as on the system keyboard.
                showingKaomoji = true
                setBar(.candidates(Self.kaomoji, selected: nil))
            } else {
                showIdleBar()
            }
        case .advance:
            if toggle != nil {
                toggle = nil
            } else if !composing.isEmpty {
                commitComposing()
            } else {
                edit { textDocumentProxy.adjustTextPosition(byCharacterOffset: 1) }
            }
        case .undo:
            undoKey()
        case .mode:
            commitComposing()
            mode = mode.next
            keyboardView.configure(mode: mode, showsGlobe: needsInputModeSwitchKey)
        case .microphone:
            toggleDictation()
        case .delete:
            deleteBackward()
        case .space:
            if !composing.isEmpty {
                nextCandidate()
            } else {
                type(" ", composable: false)
            }
        case .returnKey:
            if !composing.isEmpty {
                commitComposing(keepingRemainder: true)
            } else {
                edit { textDocumentProxy.insertText("\n") }
            }
        case .trackpadBegan:
            commitComposing()
        case .trackpadMoved(let offset):
            edit { textDocumentProxy.adjustTextPosition(byCharacterOffset: offset) }
        case .trackpadEnded:
            break
        }
        if case .undo = event {} else if !showingKaomoji {
            if wasShowingKaomoji, case .candidates = currentBarContent { showIdleBar() }
            clearTransientMessage()
        }
        // Written in batches: the keyboard often goes away without `viewWillDisappear` (the host
        // app is backgrounded), so waiting for that loses the numbers.
        if keyboardView.touchStats.touches >= 150 { logTypingDiagnostics() }
    }

    private func tapCharacter(keyID: String, cycle: [String]) {
        let now = Date()
        defer { lastTapTime = now }
        if !flickOnly, let current = toggle, current.keyID == keyID, cycle.count > 1,
           now.timeIntervalSince(lastTapTime) < Self.toggleTimeout {
            let next = (current.index + 1) % cycle.count
            replaceLastCharacter(with: cycle[next])
            toggle = (keyID, cycle, next)
        } else {
            type(cycle[0])
            toggle = (keyID, cycle, 0)
        }
    }

    private func undoKey() {
        if let current = toggle {
            // ↺ steps the toggle backwards, as on the system keyboard.
            let previous = (current.index - 1 + current.cycle.count) % current.cycle.count
            replaceLastCharacter(with: current.cycle[previous])
            toggle = (current.keyID, current.cycle, previous)
        } else if lastDictation != nil {
            undoDictation()
        } else if !composing.isEmpty {
            deleteBackward()
        }
    }

    // MARK: Composing

    private var composesInCurrentMode: Bool { mode == .kana }

    private func type(_ text: String, composable: Bool = true) {
        guard !text.isEmpty else { return }
        if composable, composesInCurrentMode {
            composing += text
            composingIsMarked = usesMarkedText
            selectedCandidate = nil
            if composingIsMarked {
                setMarked(composing)
            } else {
                edit { textDocumentProxy.insertText(text) }
            }
            updateCandidates()
        } else {
            commitComposing()
            edit { textDocumentProxy.insertText(text) }
        }
    }

    private func replaceLastCharacter(with text: String) {
        if !composing.isEmpty {
            composing.removeLast()
            composing += text
            selectedCandidate = nil
            if composingIsMarked {
                setMarked(composing)
            } else {
                edit {
                    textDocumentProxy.deleteBackward()
                    textDocumentProxy.insertText(text)
                }
            }
            updateCandidates()
        } else {
            edit {
                textDocumentProxy.deleteBackward()
                textDocumentProxy.insertText(text)
            }
        }
    }

    private func applyModifier() {
        let last: String?
        if !composing.isEmpty {
            last = composing.last.map(String.init)
        } else {
            last = textDocumentProxy.documentContextBeforeInput?.last.map(String.init)
        }
        guard let last, let modified = KanaTables.modified(last) else { return }
        replaceLastCharacter(with: modified)
    }

    private func deleteBackward() {
        clearUndo()
        guard !composing.isEmpty else {
            edit { textDocumentProxy.deleteBackward() }
            return
        }
        let shown = displayedComposing
        composing.removeLast()
        selectedCandidate = nil
        if composingIsMarked {
            if composing.isEmpty {
                setMarked("")
                edit { textDocumentProxy.unmarkText() }
            } else {
                setMarked(composing)
            }
        } else {
            edit {
                for _ in shown { textDocumentProxy.deleteBackward() }
                textDocumentProxy.insertText(composing)
            }
        }
        updateCandidates()
    }

    private var displayedComposing: String {
        if let selectedCandidate, candidates.indices.contains(selectedCandidate) {
            return candidates[selectedCandidate]
        }
        return composing
    }

    /// Starts converting the new reading in the background. Until the result arrives the bar
    /// keeps the previous candidates (or, at first, the reading's kana forms) so typing never
    /// waits for the converter.
    private func updateCandidates() {
        selectedCandidate = nil
        conversionTask?.cancel()
        conversionTask = nil
        guard !composing.isEmpty else {
            clearCandidates()
            refreshComposingUI()
            return
        }
        let reading = composing
        if candidates.isEmpty {
            // Cheap forms only; the half-width one comes with the conversion.
            setCandidates([], forms: [reading, KanaTables.katakana(reading)], for: reading, converted: false)
        }
        refreshComposingUI()
        let engine = kanaKanjiEngine()
        let context = textBeforeComposing()
        // Two passes. The dictionary pass is incremental and cheap, so it runs on every key and
        // the bar keeps up with typing. Zenzai rebuilds everything and keeps the performance
        // cores busy, slowing the host app showing each new character, so it only runs once
        // typing pauses (次候補 runs it at once instead; see `ensureConvertedCandidates`). A key
        // arriving meanwhile cancels the wait.
        conversionTask = Task { [weak self] in
            let started = ContinuousClock.now
            guard let quick = await engine.conversions(for: reading, leftContext: context, pass: .dictionary) else { return }
            self?.conversionStats.record(dictionary: ContinuousClock.now - started)
            let forms = await Self.candidateForms(of: reading)
            let final = !engine.usesNeuralModel
            guard self?.showConversion(quick, forms: forms, for: reading, final: final) == true, !final else { return }
            try? await Task.sleep(for: Self.neuralIdleDelay)
            guard !Task.isCancelled else { return }
            let neuralStarted = ContinuousClock.now
            guard let best = await engine.conversions(for: reading, leftContext: context, pass: .neural) else { return }
            self?.conversionStats.record(neural: ContinuousClock.now - neuralStarted)
            self?.showConversion(best, forms: forms, for: reading, final: true)
        }
    }

    /// Shows a conversion result if it still belongs to what is being typed (and the user
    /// hasn't started picking a candidate). Returns whether it was shown.
    @discardableResult
    private func showConversion(_ results: [KanaKanjiEngine.Conversion], forms: [String], for reading: String,
                                final: Bool) -> Bool {
        guard !Task.isCancelled, composing == reading, selectedCandidate == nil else { return false }
        if final { conversionTask = nil }
        setCandidates(results, forms: forms, for: reading, converted: final)
        refreshComposingUI()
        return true
    }

    /// How long typing must pause before Zenzai runs. Longer than the gaps between keys in
    /// steady flicking, so the inference rarely overlaps typing.
    private static let neuralIdleDelay: Duration = .milliseconds(300)

    private func logTypingDiagnostics() {
        let touches = keyboardView.touchStats
        guard touches.touches > 0 else { return }
        SystemLog.info("typing", "\(touches.summary)／\(conversionStats.summary)")
        keyboardView.resetTouchStats()
        conversionStats = ConversionStats()
    }

    @concurrent
    private nonisolated static func candidateForms(of reading: String) async -> [String] {
        KanaTables.candidateForms(of: reading)
    }

    /// Makes sure the candidates are the converter's for the current reading, waiting for them
    /// if needed. Used when the user acts on a candidate (次候補, tapping one).
    private func ensureConvertedCandidates() {
        guard !composing.isEmpty, !(candidatesAreConverted && candidatesReading == composing) else { return }
        conversionTask?.cancel()
        conversionTask = nil
        let result = kanaKanjiEngine().conversionsNow(for: composing, leftContext: textBeforeComposing())
        setCandidates(result, forms: KanaTables.candidateForms(of: composing), for: composing, converted: true)
    }

    /// Fills the candidate list: the converter's results in its order (best first, as the system
    /// keyboard lists them), then any kana forms of the reading it didn't already offer.
    private func setCandidates(_ results: [KanaKanjiEngine.Conversion], forms: [String], for reading: String,
                               converted: Bool) {
        clearCandidates()
        var seen = Set<String>()
        func add(_ label: String, shows text: String, from conversion: KanaKanjiEngine.Conversion?) {
            guard !text.isEmpty, seen.insert(text).inserted else { return }
            candidates.append(text)
            candidateLabels.append(label)
            conversions.append(conversion)
        }
        for conversion in results {
            add(conversion.text, shows: conversion.text + conversion.remainder, from: conversion)
        }
        for kana in forms {
            add(kana, shows: kana, from: nil)
        }
        candidatesReading = reading
        candidatesAreConverted = converted
    }

    private func clearCandidates() {
        candidates = []
        candidateLabels = []
        conversions = []
        selectedCandidate = nil
        candidatesReading = nil
        candidatesAreConverted = false
    }

    /// Created on first use, so a keyboard that only dictates never reads the dictionary.
    /// The app group (learning data and the neural model) is only readable with full access.
    private func kanaKanjiEngine() -> KanaKanjiEngine {
        if let kanaKanji { return kanaKanji }
        let learning = hasFullAccess ? AppGroup.url("Library/KanaKanji", isDirectory: true) : nil
        let model = hasFullAccess && ConversionModel.isSupported ? ConversionModel.installedURL : nil
        let engine = KanaKanjiEngine(learningDirectory: learning, neuralModel: model)
        kanaKanji = engine
        SystemLog.info("keyboard", L("かな漢字変換を準備しました（\(model == nil ? L("辞書のみ") : "Zenzai"), \(processMemoryMegabytes()) MB）"))
        return engine
    }

    /// Text before the composing part, which Zenzai reads as context.
    private func textBeforeComposing() -> String? {
        guard var text = textDocumentProxy.documentContextBeforeInput else { return nil }
        let shown = displayedComposing
        if text.hasSuffix(shown) { text.removeLast(shown.count) }
        return text
    }

    /// 次候補: the first press selects the best conversion, later presses move along the list.
    private func nextCandidate() {
        ensureConvertedCandidates()
        guard !candidates.isEmpty else { return }
        let before = displayedComposing
        selectedCandidate = selectedCandidate.map { ($0 + 1) % candidates.count } ?? 0
        show(candidate: displayedComposing, replacing: before)
        refreshComposingUI()
    }

    private func chooseCandidate(_ index: Int) {
        if showingKaomoji {
            showingKaomoji = false
            if Self.kaomoji.indices.contains(index) {
                type(Self.kaomoji[index], composable: false)
            }
            showIdleBar()
            return
        }
        guard candidates.indices.contains(index) else { return }
        let before = displayedComposing
        var index = index
        if candidatesReading != composing {
            // The tap landed on candidates of an earlier reading: take the same text from the
            // current reading's candidates, or just show those if it isn't among them.
            let tapped = candidates[index]
            ensureConvertedCandidates()
            guard let current = candidates.firstIndex(of: tapped) else {
                refreshComposingUI()
                return
            }
            index = current
        }
        selectedCandidate = index
        show(candidate: displayedComposing, replacing: before)
        commitComposing(keepingRemainder: true)
    }

    private func show(candidate: String, replacing before: String) {
        if composingIsMarked {
            setMarked(candidate)
        } else {
            edit {
                for _ in before { textDocumentProxy.deleteBackward() }
                textDocumentProxy.insertText(candidate)
            }
        }
    }

    /// Confirms the composing text as shown. With `keepingRemainder`, a conversion of only the
    /// first clause confirms that clause and leaves the rest of the reading to convert next,
    /// as the system keyboard does.
    private func commitComposing(keepingRemainder: Bool = false) {
        guard !composing.isEmpty else { return }
        let conversion = selectedCandidate.flatMap { conversions.indices.contains($0) ? conversions[$0] : nil }
        if keepingRemainder, let conversion, !conversion.remainder.isEmpty {
            if composingIsMarked {
                setMarked(conversion.text)
                edit { textDocumentProxy.unmarkText() }
            }
            kanaKanji?.commit(conversion)
            composing = conversion.remainder
            toggle = nil
            // Unmarked, the document already ends with the remainder.
            if composingIsMarked { setMarked(composing) }
            updateCandidates()
            return
        }
        if composingIsMarked {
            setMarked(displayedComposing)
            edit { textDocumentProxy.unmarkText() }
        }
        if let conversion { kanaKanji?.commit(conversion) }
        kanaKanji?.reset()
        conversionTask?.cancel()
        conversionTask = nil
        composing = ""
        clearCandidates()
        toggle = nil
        refreshComposingUI()
    }

    private func setMarked(_ text: String) {
        edit {
            textDocumentProxy.setMarkedText(text, selectedRange: NSRange(location: (text as NSString).length, length: 0))
        }
    }

    /// Wraps our own proxy edits so the resulting host callbacks aren't mistaken for user edits.
    private func edit(_ body: () -> Void) {
        lastOwnEdit = Date()
        body()
        lastOwnEdit = Date()
    }

    private func refreshComposingUI() {
        keyboardView.isComposing = !composing.isEmpty
        if composing.isEmpty {
            keyboardView.spaceTitle = L("空白")
            keyboardView.returnTitle = returnKeyTitle()
            keyboardView.returnIsAccent = returnKeyIsAccent()
            if case .candidates = currentBarContent, !showingKaomoji { showIdleBar() }
        } else {
            keyboardView.spaceTitle = L("次候補")
            keyboardView.returnTitle = L("確定")
            keyboardView.returnIsAccent = false
            setBar(.candidates(candidateLabels, selected: selectedCandidate))
        }
    }

    private func returnKeyTitle() -> String {
        switch textDocumentProxy.returnKeyType ?? .default {
        case .go: L("開く")
        case .google, .search, .yahoo: L("検索")
        case .join: L("参加")
        case .next: L("次へ")
        case .route: L("経路")
        case .send: L("送信")
        case .done: L("完了")
        case .emergencyCall: L("緊急")
        case .continue: L("続ける")
        default: L("改行")
        }
    }

    private func returnKeyIsAccent() -> Bool {
        let type = textDocumentProxy.returnKeyType ?? .default
        return type != .default && type != .next && type != .continue
    }

    // MARK: Candidate bar

    private var currentBarContent: CandidateBarView.Content = .empty

    private func setBar(_ content: CandidateBarView.Content) {
        currentBarContent = content
        candidateBar.render(content)
    }

    private func showIdleBar() {
        guard composing.isEmpty, !dictation.isBusy else { return }
        if !hasFullAccess {
            setBar(.message(L("音声入力にはフルアクセスが必要です"), tone: .warning, action: .openApp, actionTitle: L("設定方法")))
            return
        }
        if let pending = DictationChannel.unclaimedResults(maxAge: 300).first {
            setBar(.message(L("前回の音声入力：\(pending.text)"), tone: .normal, action: .insertPending, actionTitle: L("挿入")))
            return
        }
        if let lastDictation, currentBarContent == .undo(preview: lastDictation.text) {
            return
        }
        setBar(.empty)
    }

    private func showMessage(_ text: String, tone: CandidateBarView.Tone, action: CandidateBarView.Action? = nil,
                             actionTitle: String? = nil, duration: TimeInterval = 5) {
        messageTask?.cancel()
        setBar(.message(text, tone: tone, action: action, actionTitle: actionTitle))
        messageTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard let self, !Task.isCancelled else { return }
            if case .message = self.currentBarContent { self.showIdleBar() }
        }
    }

    private func clearTransientMessage() {
        if case .message(_, let tone, let action, _) = currentBarContent, action != .openApp || tone == .normal {
            messageTask?.cancel()
            if composing.isEmpty { setBar(.empty) }
        }
        if case .undo = currentBarContent, composing.isEmpty {
            setBar(.empty)
        }
    }

    private func perform(_ action: CandidateBarView.Action) {
        switch action {
        case .undoDictation:
            undoDictation()
        case .insertPending:
            guard let pending = DictationChannel.unclaimedResults(maxAge: 300).first else {
                showIdleBar()
                return
            }
            DictationChannel.deleteResult(pending.id)
            insertDictation(pending.text, sessionID: pending.id)
        case .openApp:
            openContainingApp()
        case .dismissMessage:
            showIdleBar()
        }
    }

    // MARK: Dictation

    private func configureDictation() {
        dictation.hasFullAccess = { [weak self] in self?.hasFullAccess ?? false }
        dictation.onStateChange = { [weak self] state in self?.dictationStateChanged(state) }
        dictation.onLevel = { [weak self] level in self?.recordingPanel.push(level: level) }
        dictation.onPartial = { [weak self] text in
            guard let self else { return }
            self.livePartial = text
            if case .waiting = self.dictation.state {
                self.setBar(.live(text, isFinal: true))
            } else {
                self.setBar(.live(text, isFinal: false))
            }
        }
        dictation.onResult = { [weak self] text, id in self?.insertDictation(text, sessionID: id) }
        dictation.onFailure = { [weak self] failure in self?.dictationFailed(failure) }
        dictation.onNotice = { [weak self] text in self?.recordingPanel.setHint(text) }
    }

    private func toggleDictation() {
        switch dictation.state {
        case .idle:
            commitComposing()
            clearUndo()
            dictation.start()
        case .connecting, .recording:
            dictation.stop()
        case .waiting:
            break
        }
    }

    private func dictationStateChanged(_ state: DictationController.State) {
        switch state {
        case .idle:
            recordingPanel.stopClock()
            setRecordingPanelVisible(false)
            livePartial = ""
            if case .live = currentBarContent { showIdleBar() }
        case .connecting:
            livePartial = ""
            recordingPanel.setLanguage(DictationSettings.language)
            recordingPanel.setHint(DictationSettings.autoStop ? L("話し終えると自動で止まります") : L("話し終えたら停止を押します"))
            recordingPanel.setPhase(.connecting)
            setRecordingPanelVisible(true)
            setBar(.live("", isFinal: false))
        case .recording:
            outcomeHaptic.prepare()
            recordingPanel.setPhase(.recording)
        case .waiting:
            recordingPanel.setPhase(.finishing)
            setBar(.live(livePartial, isFinal: true))
        }
    }

    private func setRecordingPanelVisible(_ visible: Bool) {
        guard recordingPanel.isHidden == visible else { return }
        if visible {
            recordingPanel.alpha = 0
            recordingPanel.isHidden = false
        }
        UIView.animate(withDuration: 0.18, animations: {
            self.recordingPanel.alpha = visible ? 1 : 0
            self.keyboardView.alpha = visible ? 0 : 1
        }, completion: { _ in
            if !visible { self.recordingPanel.isHidden = true }
        })
    }

    private func insertDictation(_ text: String, sessionID: String) {
        guard !text.isEmpty else {
            showMessage(L("文字にできる音声がありませんでした"), tone: .normal)
            return
        }
        commitComposing()
        edit { textDocumentProxy.insertText(text) }
        lastDictation = (text, sessionID)
        outcomeHaptic.notificationOccurred(.success)
        messageTask?.cancel()
        setBar(.undo(preview: text))
        SystemLog.info("dictation", L("\(text.count) 文字を挿入しました"))
    }

    /// Removes the last dictated text if it is still right before the cursor (F2).
    private func undoDictation() {
        guard let last = lastDictation else { return }
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let probe = String(last.text.suffix(min(last.text.count, 24)))
        guard before.hasSuffix(probe) else {
            showMessage(L("カーソルが移動したため取り消せません"), tone: .warning)
            lastDictation = nil
            return
        }
        edit {
            for _ in last.text { textDocumentProxy.deleteBackward() }
        }
        lastDictation = nil
        showMessage(L("音声入力を取り消しました"), tone: .normal, duration: 2.5)
        SystemLog.info("dictation", L("音声入力を取り消しました"))
    }

    private func clearUndo() {
        lastDictation = nil
        if case .undo = currentBarContent { setBar(.empty) }
    }

    private func dictationFailed(_ failure: DictationController.Failure) {
        // A missing model is fetched by the app: open it instead of reporting the failure.
        if failure == .modelMissing {
            outcomeHaptic.notificationOccurred(.warning)
            showMessage(L("音声モデルを取得するためアプリを開きます"), tone: .normal, duration: 8)
            SystemLog.notice("dictation", L("モデルがないため、アプリを開いて取得します"))
            openContainingApp(AppGroup.downloadModelURL)
            return
        }
        outcomeHaptic.notificationOccurred(.error)
        switch failure {
        case .fullAccessOff:
            showMessage(L("設定でフルアクセスをオンにしてください"), tone: .warning, action: .openApp, actionTitle: L("設定方法"), duration: 8)
        case .engineUnavailable:
            showMessage(L("音声認識を開始できませんでした。もう一度お試しください"), tone: .error)
        case .modelMissing:
            showMessage(L("音声モデルがまだありません"), tone: .warning, action: .openApp, actionTitle: L("アプリを開く"), duration: 12)
        case .microphone(let reason):
            let text = DictationController.isPermissionFailure(reason)
                ? L("マイクを開始できません。マイクの許可を確認してください")
                : L("マイクが止まりました。もう一度お試しください")
            showMessage(text, tone: .error)
        case .tooShort:
            showMessage(L("音が短すぎます。もう一度話してください"), tone: .normal)
        case .noSpeech:
            showMessage(L("音声が聞き取れませんでした"), tone: .normal)
        case .recognition(let message):
            showMessage(message, tone: .error)
        case .timeout:
            showMessage(L("認識が終わりませんでした。もう一度お試しください"), tone: .error)
        }
    }

    private func cycleLanguage() {
        let all = DictationLanguage.allCases
        let current = DictationSettings.language
        let next = all[(all.firstIndex(of: current).map { $0 + 1 } ?? 0) % all.count]
        DictationSettings.language = next
        recordingPanel.setLanguage(next)
        SystemLog.info("dictation", L("言語を \(next.title) に切り替えました（次回の録音から）"))
    }

    // MARK: Opening the app

    /// Opens the containing app from the keyboard. The keyboard's window scene can open URLs;
    /// the result tells whether the app really opened, so a failure is reported instead of
    /// leaving the user waiting.
    private func openContainingApp(_ target: URL = AppGroup.openAppURL) {
        // The scene expects `UIScene.OpenExternalURLOptions`; calling it through the responder
        // chain with a dictionary crashed the keyboard (iOS 26+ puts the scene in the chain).
        guard let scene = view.window?.windowScene else {
            openContainingAppFailed(L("キーボードのシーンが見つかりません"))
            return
        }
        scene.open(target, options: nil) { [weak self] success in
            Task { @MainActor in
                if success {
                    SystemLog.info("dictation", L("キーボードからアプリを開きました"))
                } else {
                    self?.openContainingAppFailed(L("iOS がアプリを開きませんでした"))
                }
            }
        }
    }

    private func openContainingAppFailed(_ reason: String) {
        SystemLog.error("dictation", L("アプリを開けませんでした: \(reason)"))
        outcomeHaptic.notificationOccurred(.error)
        showMessage(L("ホーム画面から「音声入力」アプリを開いてください"), tone: .warning, duration: 8)
    }
}

/// Conversion timing (from request to result, queueing included) and how often the composing
/// text was dropped because the host seemed to change the text itself.
private struct ConversionStats {
    private var dictionaryCount = 0
    private var dictionaryTotal: Duration = .zero
    private var dictionaryMax: Duration = .zero
    private var neuralCount = 0
    private var neuralTotal: Duration = .zero
    private var neuralMax: Duration = .zero
    var composingResets = 0
    /// Resets within 2 s of our own edit: likely a late host callback rather than the user.
    var composingResetsSoonAfterEdit = 0

    mutating func record(dictionary duration: Duration) {
        dictionaryCount += 1
        dictionaryTotal += duration
        dictionaryMax = max(dictionaryMax, duration)
    }

    mutating func record(neural duration: Duration) {
        neuralCount += 1
        neuralTotal += duration
        neuralMax = max(neuralMax, duration)
    }

    var summary: String {
        func ms(_ duration: Duration) -> Int {
            Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)
        }
        func average(_ total: Duration, _ count: Int) -> Int { count == 0 ? 0 : ms(total / count) }
        return L("辞書変換 \(dictionaryCount) 回（平均 \(average(dictionaryTotal, dictionaryCount)) ms、最大 \(ms(dictionaryMax)) ms）、Zenzai \(neuralCount) 回（平均 \(average(neuralTotal, neuralCount)) ms、最大 \(ms(neuralMax)) ms）、入力中の文字のリセット \(composingResets) 回（うち編集直後 \(composingResetsSoonAfterEdit) 回）")
    }
}
