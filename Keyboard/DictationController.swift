import UIKit

/// Keyboard-side dictation: records with `WebAudioCapture`, streams samples to the app group,
/// and has the Transcription Audio Unit extension (hosted out of process) recognise them while
/// and after recording. The containing app plays no part, so it never has to be running.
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
        /// The recognition extension could not be started or stopped answering for good.
        case engineUnavailable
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
    private let engine = TranscriptionAUClient()
    private var writer: SharedAudioWriter?
    private var session: DictationChannel.Session?
    private var vad = VoiceActivityDetector(silenceSeconds: 2)
    private var discard = false
    private var waitTask: Task<Void, Never>?
    private var observers: [DarwinObserver] = []
    private let maxSeconds: Double = 300
    private var capturedSamples = 0
    /// Read once per recording instead of from the shared defaults for every audio chunk.
    private var autoStop = true
    /// A microphone that fails to start is retried once before the user hears about it.
    private var retriedMicrophone = false

    var hasFullAccess: () -> Bool = { false }

    init() {
        capture.onStarted = { [weak self] in self?.captureStarted() }
        capture.onAudio = { [weak self] data, rms in self?.received(data, rms: rms) }
        capture.onEnded = { [weak self] reason in self?.captureEnded(reason) }
        observers = [
            DarwinObserver(DictationChannel.Notification.partial) { [weak self] in self?.readPartial() },
            DarwinObserver(DictationChannel.Notification.result) { [weak self] in self?.readResult() },
        ]
    }

    func attach(to view: UIView) {
        capture.attach(to: view)
    }

    var isBusy: Bool { state != .idle }

    // MARK: Recognition extension

    /// Starts the extension and its model load while the keyboard is shown, so the first
    /// dictation doesn't wait for it. Cheap when both are already up.
    func warmUp() {
        guard hasFullAccess() else { return }
        // The model needs ~600 MB. On a device with little memory (3 GB or less) loading it as
        // soon as the keyboard appears gets processes killed, typing included, so there the
        // load waits for the first dictation.
        guard ProcessInfo.processInfo.physicalMemory >= 4 * 1_024 * 1_024 * 1_024 else { return }
        Task { _ = await prepareEngine() }
    }

    /// Asks the extension to load the selected model; a second try starts a fresh process.
    private func prepareEngine() async -> TranscriptionAUClient.Reply? {
        if let reply = await engine.send(.load) { return reply }
        return await engine.send(.load)
    }

    // MARK: Start / stop

    func start() {
        retriedMicrophone = false
        begin()
    }

    private func begin() {
        guard state == .idle else { return }
        guard hasFullAccess() else {
            onFailure(.fullAccessOff)
            return
        }
        state = .connecting
        Task {
            guard let reply = await prepareEngine() else {
                state = .idle
                onFailure(.engineUnavailable)
                return
            }
            if reply.modelState == .missing {
                state = .idle
                onFailure(.modelMissing)
                return
            }
            // Recording starts while a first-time load may still run; the extension catches up.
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
        autoStop = DictationSettings.autoStop
        DictationChannel.writeSession(session)
        Task { _ = await engine.send(.begin, session: session) }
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
            if let session { cancelInEngine(session.id) }
            session = nil
            state = .idle
        case .idle:
            break
        }
    }

    /// Called when the keyboard disappears: a recording is finished so it isn't lost.
    func finishIfNeeded() {
        if state == .recording || state == .connecting {
            stop()
        }
    }

    // MARK: Capture callbacks

    private func captureStarted() {
        state = .recording
        SystemLog.info("dictation", L("録音を開始しました"))
    }

    private func received(_ data: Data, rms: Float) {
        guard state == .recording else { return }
        let samples = pcmFloats(data)
        writer?.append(samples)
        capturedSamples += samples.count
        onLevel(rms)
        let duration = Double(samples.count) / Double(DictationChannel.sampleRate)
        if autoStop {
            switch vad.process(rms: rms, duration: duration) {
            case .endOfSpeech:
                SystemLog.info("dictation", L("話し終わりを検出して自動で停止しました"))
                capture.stop()
            case .noSpeech:
                SystemLog.info("dictation", L("音声が検出されないため取り消しました"))
                discard = true
                capture.stop()
                onFailure(.noSpeech)
            case .none:
                break
            }
        }
        if Double(capturedSamples) / Double(DictationChannel.sampleRate) >= maxSeconds {
            onNotice(L("5分に達したので録音を止めました"))
            capture.stop()
        }
    }

    private func captureEnded(_ reason: String) {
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
        let hasSpeech = capturedSamples >= DictationChannel.sampleRate * 3 / 10
        if reason != "stopped" {
            if hasSpeech {
                // What was said before the interruption is still worth recognising.
                SystemLog.notice("dictation", L("録音が中断されたため、それまでの音声を認識します: \(reason)"))
            } else if !retriedMicrophone, !Self.isPermissionFailure(reason) {
                retriedMicrophone = true
                cancelSession()
                SystemLog.notice("dictation", L("録音を開始できなかったため、もう一度試します: \(reason)"))
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(300))
                    self?.begin()
                }
                return
            } else {
                cancelSession()
                SystemLog.error("dictation", L("録音が中断されました: \(reason)"))
                onFailure(.microphone(reason))
                return
            }
        }
        guard hasSpeech else {
            cancelSession()
            onFailure(.tooShort)
            return
        }
        session.phase = .finished
        session.updatedAt = Date()
        self.session = session
        DictationChannel.writeSession(session)
        state = .waiting(sessionID: session.id)
        SystemLog.info("dictation", L("録音を終了しました（\(decimal(Double(capturedSamples) / Double(DictationChannel.sampleRate), 1)) 秒）"))
        waitForResult(session)
    }

    static func isPermissionFailure(_ reason: String) -> Bool {
        reason.contains("NotAllowed") || reason.contains("Permission") || reason.contains("Overconstrained")
    }

    private func cancelSession() {
        if var session {
            session.phase = .cancelled
            session.updatedAt = Date()
            DictationChannel.writeSession(session)
            cancelInEngine(session.id)
        }
        session = nil
        state = .idle
    }

    private func cancelInEngine(_ id: String) {
        DictationChannel.deleteAudio(id)
        Task { _ = await engine.send(.cancel, [TranscriptionAUContract.Key.sessionID: id]) }
    }

    // MARK: Results

    /// Asks the extension for the final text and waits for it. If the extension stops
    /// answering, a fresh one recognises the saved recording again from the shared file, so a
    /// crash costs a few seconds instead of what was said.
    private func waitForResult(_ session: DictationChannel.Session) {
        waitTask?.cancel()
        let id = session.id
        waitTask = Task { [weak self] in
            guard let self else { return }
            var restarts = 0
            if await self.engine.send(.finish, session: session) == nil {
                restarts += 1
                SystemLog.notice("dictation", L("音声認識 AU を起動し直して認識します"))
                _ = await self.engine.send(.finish, session: session)
            }
            let started = Date()
            var lastCheck = Date()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, self.state == .waiting(sessionID: id) else { return }
                if self.readResult() { return }
                if Date().timeIntervalSince(lastCheck) > 3 {
                    lastCheck = Date()
                    if await self.engine.send(.status) == nil {
                        guard restarts < Self.allowedRestarts else {
                            SystemLog.error("dictation", L("音声認識 AU が応答しなくなりました"))
                            self.state = .idle
                            self.onFailure(.engineUnavailable)
                            return
                        }
                        restarts += 1
                        SystemLog.notice("dictation", L("音声認識 AU が止まったため、起動し直して認識します（\(restarts)/\(Self.allowedRestarts)）"))
                        _ = await self.engine.send(.finish, session: session)
                    }
                }
                // Generous: a first load after an install compiles the model (20–35 s).
                if Date().timeIntervalSince(started) > 180 {
                    SystemLog.error("dictation", L("認識結果が 180 秒以内に届きませんでした"))
                    self.state = .idle
                    self.onFailure(.timeout)
                    return
                }
            }
        }
    }

    private static let allowedRestarts = 2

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
            switch RecognitionFailure(rawValue: error) {
            case .tooShort: onFailure(.tooShort)
            case .modelMissing: onFailure(.modelMissing)
            case .modelLoad: onFailure(.recognition(L("モデルを読み込めませんでした。もう一度お試しください。")))
            case .recognition, nil: onFailure(.recognition(L("認識に失敗しました。もう一度お試しください。")))
            }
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
