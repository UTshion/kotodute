import UIKit

/// Keyboard-side dictation: records with `WebAudioCapture`, streams samples to the app group,
/// asks the app to recognise them, and reports partial and final text.
@MainActor
final class DictationController {
    enum State: Equatable {
        case idle
        case connecting
        case recording
        case waiting(sessionID: String)
    }

    enum Failure: Equatable {
        case fullAccessOff
        case appNotRunning
        case modelMissing
        case microphone(String)
        case tooShort
        case noSpeech
        case recognition(String)
        case timeout
    }

    var onStateChange: (State) -> Void = { _ in }
    var onLevel: (Float) -> Void = { _ in }
    var onPartial: (String) -> Void = { _ in }
    var onResult: (_ text: String, _ sessionID: String) -> Void = { _, _ in }
    var onFailure: (Failure) -> Void = { _ in }
    var onNotice: (String) -> Void = { _ in }

    private(set) var state: State = .idle {
        didSet { if oldValue != state { onStateChange(state) } }
    }

    private let capture = WebAudioCapture()
    private var writer: SharedAudioWriter?
    private var session: DictationChannel.Session?
    private var vad = VoiceActivityDetector(silenceSeconds: 2)
    private var discard = false
    private var touchTimer: Timer?
    private var waitTask: Task<Void, Never>?
    private var observers: [DarwinObserver] = []
    private var pongWaiters: [CheckedContinuation<Bool, Never>] = []
    private let maxSeconds: Double = 300
    private var capturedSamples = 0

    var hasFullAccess: () -> Bool = { false }

    init() {
        capture.onStarted = { [weak self] in self?.captureStarted() }
        capture.onAudio = { [weak self] data, rms in self?.received(data, rms: rms) }
        capture.onEnded = { [weak self] reason in self?.captureEnded(reason) }
        observers = [
            DarwinObserver(DictationChannel.Notification.pong) { [weak self] in self?.receivedPong() },
            DarwinObserver(DictationChannel.Notification.partial) { [weak self] in self?.readPartial() },
            DarwinObserver(DictationChannel.Notification.result) { [weak self] in self?.readResult() },
        ]
    }

    func attach(to view: UIView) {
        capture.attach(to: view)
    }

    var isBusy: Bool { state != .idle }

    // MARK: App liveness

    /// Pings the app; true if it answers within `timeout`.
    func pingApp(timeout: Duration = .milliseconds(900)) async -> Bool {
        await withCheckedContinuation { continuation in
            pongWaiters.append(continuation)
            DarwinNotifier.post(DictationChannel.Notification.ping)
            Task { @MainActor in
                try? await Task.sleep(for: timeout)
                self.resolvePongWaiters(false)
            }
        }
    }

    private func receivedPong() {
        resolvePongWaiters(true)
    }

    private func resolvePongWaiters(_ value: Bool) {
        let waiters = pongWaiters
        pongWaiters.removeAll()
        waiters.forEach { $0.resume(returning: value) }
    }

    // MARK: Start / stop

    func start() {
        guard state == .idle else { return }
        guard hasFullAccess() else {
            onFailure(.fullAccessOff)
            return
        }
        state = .connecting
        Task {
            // The app must be running to recognise; check before opening the microphone.
            guard await pingApp() else {
                state = .idle
                SystemLog.notice("dictation", "アプリが応答しないため録音を始めませんでした")
                onFailure(.appNotRunning)
                return
            }
            if DictationChannel.readAppStatus()?.modelState == .missing {
                state = .idle
                onFailure(.modelMissing)
                return
            }
            guard state == .connecting else { return }
            beginSession()
        }
    }

    private func beginSession() {
        let id = UUID().uuidString
        let now = Date()
        let session = DictationChannel.Session(
            id: id, phase: .recording, startedAt: now, updatedAt: now, language: DictationSettings.language)
        self.session = session
        writer = SharedAudioWriter(sessionID: id)
        capturedSamples = 0
        discard = false
        vad = VoiceActivityDetector(silenceSeconds: DictationSettings.autoStopSilence)
        DictationChannel.writeSession(session)
        DarwinNotifier.post(DictationChannel.Notification.session)
        capture.start()
    }

    func stop() {
        switch state {
        case .connecting where !capture.isCapturing:
            capture.cancelQueuedStart()
            cancelSession()
        case .recording, .connecting:
            capture.stop()
        default:
            break
        }
    }

    func cancel() {
        switch state {
        case .recording, .connecting:
            discard = true
            if capture.isCapturing {
                capture.stop()
            } else {
                capture.cancelQueuedStart()
                cancelSession()
            }
        case .waiting:
            waitTask?.cancel()
            waitTask = nil
            state = .idle
        case .idle:
            break
        }
    }

    /// Called when the keyboard disappears: a recording is handed to the app so it isn't lost.
    func finishIfNeeded() {
        if state == .recording || state == .connecting {
            stop()
        }
    }

    // MARK: Capture callbacks

    private func captureStarted() {
        state = .recording
        touchTimer?.invalidate()
        // Keeps `updatedAt` fresh so the app can tell a live session from an abandoned one.
        touchTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, var session = self.session, session.phase == .recording else { return }
                session.updatedAt = Date()
                self.session = session
                DictationChannel.writeSession(session)
            }
        }
        SystemLog.info("dictation", "録音を開始しました")
    }

    private func received(_ data: Data, rms: Float) {
        guard state == .recording else { return }
        let samples = pcmFloats(data)
        writer?.append(samples)
        capturedSamples += samples.count
        onLevel(rms)
        let duration = Double(samples.count) / Double(DictationChannel.sampleRate)
        if DictationSettings.autoStop {
            switch vad.process(rms: rms, duration: duration) {
            case .endOfSpeech:
                SystemLog.info("dictation", "話し終わりを検出して自動で停止しました")
                capture.stop()
            case .noSpeech:
                SystemLog.info("dictation", "音声が検出されないため取り消しました")
                discard = true
                capture.stop()
                onFailure(.noSpeech)
            case .none:
                break
            }
        }
        if Double(capturedSamples) / Double(DictationChannel.sampleRate) >= maxSeconds {
            onNotice("5分に達したので録音を止めました")
            capture.stop()
        }
    }

    private func captureEnded(_ reason: String) {
        touchTimer?.invalidate()
        touchTimer = nil
        writer?.close()
        writer = nil
        guard var session else {
            state = .idle
            return
        }
        if discard {
            discard = false
            cancelSession()
            return
        }
        guard reason == "stopped" else {
            cancelSession()
            SystemLog.error("dictation", "録音が中断されました: \(reason)")
            onFailure(.microphone(reason))
            return
        }
        guard capturedSamples >= DictationChannel.sampleRate * 3 / 10 else {
            cancelSession()
            onFailure(.tooShort)
            return
        }
        session.phase = .finished
        session.updatedAt = Date()
        self.session = session
        DictationChannel.writeSession(session)
        DarwinNotifier.post(DictationChannel.Notification.session)
        state = .waiting(sessionID: session.id)
        SystemLog.info("dictation", String(format: "録音を終了しました（%.1f 秒）", Double(capturedSamples) / Double(DictationChannel.sampleRate)))
        waitForResult(session.id)
    }

    private func cancelSession() {
        if var session {
            session.phase = .cancelled
            session.updatedAt = Date()
            DictationChannel.writeSession(session)
            DictationChannel.deleteAudio(session.id)
            DarwinNotifier.post(DictationChannel.Notification.session)
        }
        session = nil
        state = .idle
    }

    // MARK: Results

    private func waitForResult(_ id: String) {
        waitTask?.cancel()
        waitTask = Task { [weak self] in
            let started = Date()
            var lastPing = Date()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, !Task.isCancelled, self.state == .waiting(sessionID: id) else { return }
                if self.readResult() { return }
                // Long recordings take a while; keep waiting as long as the app answers.
                if Date().timeIntervalSince(lastPing) > 5 {
                    lastPing = Date()
                    if await !self.pingApp(timeout: .seconds(2)) {
                        SystemLog.error("dictation", "認識の待機中にアプリが応答しなくなりました")
                        self.state = .idle
                        self.onFailure(.appNotRunning)
                        return
                    }
                }
                if Date().timeIntervalSince(started) > 180 {
                    SystemLog.error("dictation", "認識結果が 180 秒以内に届きませんでした")
                    self.state = .idle
                    self.onFailure(.timeout)
                    return
                }
            }
        }
    }

    private func readPartial() {
        guard state == .recording || state == .connecting || isWaiting,
              let id = session?.id, let partial = DictationChannel.readPartial(id) else { return }
        onPartial(partial.text)
    }

    private var isWaiting: Bool {
        if case .waiting = state { true } else { false }
    }

    /// Returns true when the result for the current session was consumed.
    @discardableResult
    private func readResult() -> Bool {
        guard case .waiting(let id) = state, let result = DictationChannel.readResult(id) else { return false }
        DictationChannel.deleteResult(id)
        waitTask?.cancel()
        waitTask = nil
        session = nil
        state = .idle
        if let error = result.error {
            onFailure(error.contains("短すぎ") ? .tooShort : (error.contains("モデル") ? .modelMissing : .recognition(error)))
        } else {
            onResult(result.text, id)
        }
        return true
    }
}

/// 16-bit little-endian PCM to Float samples.
private func pcmFloats(_ data: Data) -> [Float] {
    data.withUnsafeBytes { raw in
        raw.bindMemory(to: Int16.self).map { Float($0) / 32768 }
    }
}
