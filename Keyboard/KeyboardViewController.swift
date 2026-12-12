import UIKit

final class KeyboardViewController: UIInputViewController {
    private let statusLabel = UILabel()
    private let phaseLabel = UILabel()
    private var keyboardHeight: NSLayoutConstraint?
    private let keys = FlickKeyboardView()
    private let capture = WebAudioCapture()
    private let keyHaptic = UIImpactFeedbackGenerator(style: .light)
    private let recordHaptic = UIImpactFeedbackGenerator(style: .medium)
    private let outcomeHaptic = UINotificationFeedbackGenerator()
    private var samples: [Float] = []
    private var frameCount = 0
    private var maxRms: Float = 0
    private var statusLine = "準備中"
    private var failureText: String?
    private var discardRecording = false
    private let maxCaptureSamples = 16_000 * 90

    @objc var enableInputClicksWhenVisible: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        hasDictationKey = true
        keyHaptic.prepare()
        recordHaptic.prepare()
        outcomeHaptic.prepare()

        let keyboard = ClickableInputView()
        keyboard.translatesAutoresizingMaskIntoConstraints = false
        keyboard.backgroundColor = KeyboardChrome.canvas(traitCollection)
        view.backgroundColor = KeyboardChrome.canvas(traitCollection)
        view.addSubview(keyboard)

        statusLabel.font = .preferredFont(forTextStyle: .caption1)
        statusLabel.numberOfLines = 1
        statusLabel.isAccessibilityElement = true
        statusLabel.accessibilityIdentifier = "keyboardStatus"
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        keyboard.addSubview(statusLabel)
        phaseLabel.isAccessibilityElement = true
        phaseLabel.accessibilityIdentifier = "keyboardPhase"
        phaseLabel.font = .systemFont(ofSize: 1)
        phaseLabel.textColor = .clear
        phaseLabel.frame = CGRect(x: 0, y: 0, width: 4, height: 4)
        keyboard.addSubview(phaseLabel)

        keys.translatesAutoresizingMaskIntoConstraints = false
        keys.onInsert = { [weak self] text in
            self?.keyHaptic.impactOccurred()
            UIDevice.current.playInputClick()
            self?.textDocumentProxy.insertText(text)
        }
        keys.onDelete = { [weak self] in
            self?.keyHaptic.impactOccurred()
            UIDevice.current.playInputClick()
            self?.textDocumentProxy.deleteBackward()
        }
        keys.onDakuten = { [weak self] in
            self?.keyHaptic.impactOccurred()
            UIDevice.current.playInputClick()
            self?.toggleDakuten()
        }
        keys.onRecord = { [weak self] in self?.toggleRecording() }
        keys.onCancel = { [weak self] in self?.cancelRecording() }
        keys.onMove = { [weak self] offset in
            self?.keyHaptic.impactOccurred()
            UIDevice.current.playInputClick()
            self?.textDocumentProxy.adjustTextPosition(byCharacterOffset: offset)
        }
        keys.onNextKeyboard = { [weak self] button in
            self?.handleInputModeList(from: button, with: UIEvent())
        }
        keyboard.addSubview(keys)

        let height = keyboard.heightAnchor.constraint(equalToConstant: 346)
        height.priority = UILayoutPriority(999)
        keyboardHeight = height
        NSLayoutConstraint.activate([
            keyboard.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            keyboard.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            keyboard.topAnchor.constraint(equalTo: view.topAnchor),
            keyboard.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            height,
            statusLabel.leadingAnchor.constraint(equalTo: keyboard.leadingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(equalTo: keyboard.trailingAnchor, constant: -12),
            statusLabel.topAnchor.constraint(equalTo: keyboard.topAnchor, constant: 4),
            keys.leadingAnchor.constraint(equalTo: keyboard.leadingAnchor),
            keys.trailingAnchor.constraint(equalTo: keyboard.trailingAnchor),
            keys.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 4),
            keys.bottomAnchor.constraint(equalTo: keyboard.bottomAnchor, constant: -4),
        ])

        capture.onReady = { [weak self] in
            guard let self else { return }
            let vocab = self.modelDirectory()?.appendingPathComponent("vocab.json")
            let ready = vocab.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            self.statusLine = ready ? "準備完了" : "モデルがありません"
            self.refreshStatus()
        }
        capture.onStarted = { [weak self] in
            self?.recordHaptic.impactOccurred()
            UIDevice.current.playInputClick()
            self?.statusLine = "録音中"
            self?.failureText = nil
            self?.refreshStatus()
        }
        capture.onAudio = { [weak self] data, rms in
            guard let self else { return }
            self.samples.append(contentsOf: pcmFloats(data))
            if self.samples.count > self.maxCaptureSamples {
                self.samples.removeSubrange(self.maxCaptureSamples..<self.samples.count)
                if self.failureText == nil {
                    self.failureText = "90秒を超えた分は捨てました"
                    self.refreshStatus()
                }
            }
            self.frameCount += data.count / 2
            if rms > self.maxRms {
                self.maxRms = rms
            }
        }
        capture.onEnded = { [weak self] reason in
            guard let self else { return }
            let audio = self.samples
            if self.discardRecording {
                self.discardRecording = false
                self.deletePendingAudio()
                self.outcomeHaptic.notificationOccurred(.warning)
                self.statusLine = "取り消しました"
                self.refreshStatus()
            } else if reason == "stopped", audio.count > 1600 {
                self.statusLine = "認識中"
                self.failureText = nil
                self.refreshStatus()
                KeyboardTrace.reset()
                self.note("停止 \(audio.count)")
                self.writePendingAudio(audio)
                Task { await self.transcribeOwned(audio) }
            } else {
                self.outcomeHaptic.notificationOccurred(.error)
                self.statusLine = "停止"
                self.failureText = captureFailureText(reason)
                self.refreshStatus()
            }
        }
        capture.attach(to: keyboard)
        applyInputTraits()
        updateKeyboardHeight()
        refreshStatus()
        Task { await resumePendingIfAbandoned() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !hasFullAccess {
            statusLine = "フルアクセスがオフです"
            failureText = "設定でこのキーボードのフルアクセスをオンにしてください。"
            refreshStatus()
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        let canvas = KeyboardChrome.canvas(traitCollection)
        view.backgroundColor = canvas
        view.subviews.first?.backgroundColor = canvas
        updateKeyboardHeight()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        statusLabel.textColor = textDocumentProxy.keyboardAppearance == .dark ? .white : .label
        applyInputTraits()
    }

    private func captureFailureText(_ reason: String) -> String {
        if !hasFullAccess {
            return "フルアクセスがオフです。設定でオンにしてください。"
        }
        if reason.contains("Overconstrained") || reason.contains("NotAllowed") || reason.contains("Permission") {
            return "マイクを開始できません。フルアクセスとマイクの許可を確認してください。"
        }
        if reason.contains("web content process terminated") {
            return "マイクの処理が止まりました。もう一度録音できます。"
        }
        if reason == "stopped" {
            return "音が短すぎます。もう一度話してください。"
        }
        return reason
    }

    private func applyInputTraits() {
        keys.returnTitle = returnKeyTitle(textDocumentProxy.returnKeyType ?? .default)
        keys.apply(surface: inputSurface(for: textDocumentProxy.keyboardType ?? .default), showsGlobe: needsInputModeSwitchKey)
    }

    private func inputSurface(for type: UIKeyboardType) -> FlickKeyboardView.InputSurface {
        switch type {
        case .emailAddress: .email
        case .URL: .url
        case .webSearch: .webSearch
        case .phonePad: .phone
        case .decimalPad: .decimal
        case .numberPad, .asciiCapableNumberPad: .numbers
        default: .general
        }
    }

    private func updateKeyboardHeight() {
        keyboardHeight?.constant = traitCollection.verticalSizeClass == .compact ? 260 : 346
    }

    private func returnKeyTitle(_ type: UIReturnKeyType) -> String {
        switch type {
        case .go: "開く"
        case .google, .search, .yahoo: "検索"
        case .join: "参加"
        case .next: "進む"
        case .route: "経路"
        case .send: "送信"
        case .done: "完了"
        case .emergencyCall: "緊急"
        case .continue: "続ける"
        default: "改行"
        }
    }

    private func toggleDakuten() {
        guard let before = textDocumentProxy.documentContextBeforeInput, let last = before.last else { return }
        guard let next = dakuten[String(last)] else { return }
        textDocumentProxy.deleteBackward()
        textDocumentProxy.insertText(next)
    }

    @objc private func cancelRecording() {
        guard capture.isCapturing else {
            capture.cancelQueuedStart()
            return
        }
        discardRecording = true
        deletePendingAudio()
        capture.stop()
    }

    @objc private func toggleRecording() {
        if capture.isCapturing {
            capture.stop()
        } else {
            frameCount = 0
            maxRms = 0
            samples.removeAll(keepingCapacity: true)
            failureText = nil
            capture.start()
        }
        refreshStatus()
    }

    private func note(_ message: String) {
        let text = "\(message) \(appMemoryMegabytes())MB"
        phaseLabel.text = text
        phaseLabel.accessibilityLabel = text
        KeyboardTrace.append(text)
    }

    private func refreshStatus() {
        var lines = [statusLine]
        if let failureText {
            lines.append(failureText)
        }
        statusLabel.text = lines.joined(separator: "\n")
        keys.recordTitle = capture.isCapturing ? "停止" : "録音"
    }

    private func transcribeOwned(_ audio: [Float]) async {
        let heartbeat = Task {
            while !Task.isCancelled {
                self.touchPendingBusy()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        let finished = await transcribe(audio)
        heartbeat.cancel()
        if finished {
            deletePendingAudio()
        }
        clearPendingBusy()
    }

    private func resumePendingIfAbandoned() async {
        let requestPending = groupFile("transcript.request").map {
            FileManager.default.fileExists(atPath: $0.path)
        } ?? false
        if !requestPending {
            if let text = takeTranscriptionResult(), !text.isEmpty {
                textDocumentProxy.insertText(text)
                note("挿入済み")
                refreshStatus()
                return
            }
            if pendingAudioExists(), !pendingBusyIsFresh() {
                _ = beginTranscriptionRequest()
            } else {
                return
            }
        }
        for _ in 0..<40 {
            if let text = takeTranscriptionResult() {
                if !text.isEmpty {
                    textDocumentProxy.insertText(text)
                }
                note(text.isEmpty ? "空" : "挿入済み")
                refreshStatus()
                return
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private func transcribe(_ audio: [Float]) async -> Bool {
        guard let directory = modelDirectory() else {
            statusLine = "共有フォルダがありません"
            refreshStatus()
            return false
        }
        let vocab = directory.appendingPathComponent("vocab.json")
        guard FileManager.default.fileExists(atPath: vocab.path) else {
            statusLine = "モデルがありません"
            refreshStatus()
            return false
        }
        capture.releaseForInference()
        note("解放")
        try? await Task.sleep(for: .seconds(1))
        guard beginTranscriptionRequest() else {
            note("依頼できない")
            statusLine = "共有フォルダがありません"
            refreshStatus()
            return false
        }
        note("依頼")
        let requested = Date()
        while Date().timeIntervalSince(requested) < 90 {
            if let reason = takeTranscriptionError() {
                outcomeHaptic.notificationOccurred(.error)
                statusLine = "認識に失敗"
                failureText = reason
                note("失敗 \(String(reason.prefix(80)))")
                refreshStatus()
                return false
            }
            if let text = takeTranscriptionResult() {
                let seconds = Date().timeIntervalSince(requested)
                note(text.isEmpty ? "空" : "文字\(text.count)")
                let line = (text.isEmpty ? "空" : text) + String(format: "  %.1f秒 %dMB", seconds, memoryMegabytes())
                statusLine = line
                failureText = audio.count >= maxCaptureSamples ? "90秒を超えた分は捨てました" : nil
                if !text.isEmpty {
                    textDocumentProxy.insertText(text)
                    try? await Task.sleep(for: .milliseconds(200))
                    let tail = String(text.suffix(12))
                    let before = textDocumentProxy.documentContextBeforeInput ?? ""
                    let confirmed = before.contains(tail)
                    statusLine = line + (confirmed ? "\n挿入済み" : "\n挿入を確認できない")
                    note(confirmed ? "挿入済み" : "未確認")
                    outcomeHaptic.notificationOccurred(confirmed ? .success : .error)
                }
                refreshStatus()
                return true
            }
            try? await Task.sleep(for: .milliseconds(400))
        }
        note("応答なし")
        statusLine = "アプリが応答しません"
        failureText = "音声入力を開いたままにしてください。"
        refreshStatus()
        return false
    }

    private func pendingAudioExists() -> Bool {
        guard let url = pendingAudioURL() else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private func pendingBusyIsFresh() -> Bool {
        guard let url = pendingBusyURL(),
              let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else {
            return false
        }
        return Date().timeIntervalSince(modified) < 6
    }

    private func groupFile(_ name: String) -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: RecordingDiagnostic.groupID)?
            .appendingPathComponent(name)
    }

    private func beginTranscriptionRequest() -> Bool {
        guard let request = groupFile("transcript.request") else { return false }
        if let result = groupFile("transcript.result") {
            try? FileManager.default.removeItem(at: result)
        }
        if let error = groupFile("transcript.error") {
            try? FileManager.default.removeItem(at: error)
        }
        do {
            try Data([1]).write(to: request, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func takeTranscriptionResult() -> String? {
        guard let url = groupFile("transcript.result"),
              FileManager.default.fileExists(atPath: url.path),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        try? FileManager.default.removeItem(at: url)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func takeTranscriptionError() -> String? {
        guard let url = groupFile("transcript.error"),
              FileManager.default.fileExists(atPath: url.path),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        try? FileManager.default.removeItem(at: url)
        return text
    }

    private func pendingAudioURL() -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: RecordingDiagnostic.groupID)?
            .appendingPathComponent("pending-recording.bin")
    }

    private func pendingBusyURL() -> URL? {
        pendingAudioURL()?.deletingLastPathComponent().appendingPathComponent("pending-recording.busy")
    }

    private func touchPendingBusy() {
        guard let url = pendingBusyURL() else { return }
        try? Data().write(to: url)
    }

    private func clearPendingBusy() {
        guard let url = pendingBusyURL() else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private func writePendingAudio(_ audio: [Float]) {
        guard let url = pendingAudioURL() else { return }
        let data = audio.withUnsafeBytes { Data($0) }
        try? data.write(to: url, options: .atomic)
    }

    private func deletePendingAudio() {
        guard let url = pendingAudioURL() else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private func modelDirectory() -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: RecordingDiagnostic.groupID)?
            .appendingPathComponent("Models/q8", isDirectory: true)
    }
}

private final class ClickableInputView: UIView, UIInputViewAudioFeedback {
    @objc var enableInputClicksWhenVisible: Bool { true }
}

private func memoryMegabytes() -> Int {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    guard result == KERN_SUCCESS else { return -1 }
    return Int(info.phys_footprint) / (1024 * 1024)
}

private let dakuten: [String: String] = {
    let hiragana = [
        "か": "が", "が": "か", "き": "ぎ", "ぎ": "き", "く": "ぐ", "ぐ": "く", "け": "げ", "げ": "け", "こ": "ご", "ご": "こ",
        "さ": "ざ", "ざ": "さ", "し": "じ", "じ": "し", "す": "ず", "ず": "す", "せ": "ぜ", "ぜ": "せ", "そ": "ぞ", "ぞ": "そ",
        "た": "だ", "だ": "た", "ち": "ぢ", "ぢ": "ち", "て": "で", "で": "て", "と": "ど", "ど": "と",
        "は": "ば", "ば": "ぱ", "ぱ": "は",
        "ひ": "び", "び": "ぴ", "ぴ": "ひ",
        "ふ": "ぶ", "ぶ": "ぷ", "ぷ": "ふ",
        "へ": "べ", "べ": "ぺ", "ぺ": "へ",
        "ほ": "ぼ", "ぼ": "ぽ", "ぽ": "ほ",
        "や": "ゃ", "ゃ": "や", "ゆ": "ゅ", "ゅ": "ゆ", "よ": "ょ", "ょ": "よ",
        "つ": "づ", "づ": "っ", "っ": "つ",
        "あ": "ぁ", "ぁ": "あ", "い": "ぃ", "ぃ": "い", "う": "ぅ", "ぅ": "う", "え": "ぇ", "ぇ": "え", "お": "ぉ", "ぉ": "お",
    ]
    var map = hiragana
    for (key, value) in hiragana {
        map[katakanaScalar(key)] = katakanaScalar(value)
    }
    return map
}()

private func katakanaScalar(_ text: String) -> String {
    text.unicodeScalars.reduce(into: "") { result, scalar in
        let value = scalar.value
        if (0x3041...0x3096).contains(value), let converted = Unicode.Scalar(value + 0x60) {
            result.unicodeScalars.append(converted)
        } else {
            result.unicodeScalars.append(scalar)
        }
    }
}

private func pcmFloats(_ data: Data) -> [Float] {
    var output: [Float] = []
    output.reserveCapacity(data.count / 2)
    data.withUnsafeBytes { raw in
        for sample in raw.bindMemory(to: Int16.self) {
            output.append(Float(sample) / 32768)
        }
    }
    return output
}
