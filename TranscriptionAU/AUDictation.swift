import Foundation

/// What the extension reports to the keyboard. Messages are answered synchronously on a
/// background thread while the work runs on the main actor, so the state lives behind a lock.
nonisolated final class AUStatus: @unchecked Sendable {
    private typealias Key = TranscriptionAUContract.Key
    private let lock = NSLock()
    private var modelState = TranscriptionAUContract.ModelState.unloaded
    private var model: ModelVariant?
    private var lastError: String?

    func setModel(_ state: TranscriptionAUContract.ModelState, _ variant: ModelVariant? = nil, error: String? = nil) {
        lock.withLock {
            modelState = state
            if let variant { model = variant }
            lastError = error
        }
    }

    var currentModelState: TranscriptionAUContract.ModelState { lock.withLock { modelState } }

    func reply() -> [AnyHashable: Any] {
        lock.withLock {
            var reply: [AnyHashable: Any] = [
                Key.memoryMB: processMemoryMegabytes(),
                Key.modelState: modelState.rawValue,
            ]
            if let model { reply[Key.model] = model.rawValue }
            if let lastError { reply[Key.error] = lastError }
            return reply
        }
    }
}

/// Recognises the keyboard's recordings inside the extension: follows the shared audio file
/// while recording (partial results, F7), recognises the rest when it ends, post-processes it
/// (F4), and hands the finished text to the keyboard and to the app's history (F3).
@MainActor
final class AUDictation {
    nonisolated let engine = TranscriptionEngine()
    nonisolated let status = AUStatus()

    private var preparing: (variant: ModelVariant, task: Task<Bool, Never>)?
    private var live: LiveTranscriber?
    private var liveTask: Task<Void, Never>?
    private var engineWork: Task<Void, Never>?
    private var finishing: Set<String> = []
    private var finished: [String] = []
    private var lastPartial = ""

    /// Minimum audio for a recognition attempt: 0.3 s.
    private let minimumSamples = DictationChannel.sampleRate * 3 / 10

    nonisolated init() {}

    // MARK: Model

    /// Loads the selected model unless it is loaded already; false if it can't be used.
    /// Concurrent calls share one load.
    @discardableResult
    func prepare() async -> Bool {
        let variant = DictationSettings.model
        if await engine.isLoaded(variant) { return true }
        if let preparing, preparing.variant == variant { return await preparing.task.value }
        let task = Task { await load(variant) }
        preparing = (variant, task)
        let ready = await task.value
        if preparing?.variant == variant { preparing = nil }
        return ready
    }

    private func load(_ variant: ModelVariant) async -> Bool {
        guard Self.filesPresent(variant) else {
            status.setModel(.missing, variant)
            SystemLog.notice("au", "\(variant.title) のファイルがありません")
            return false
        }
        status.setModel(.loading, variant)
        let started = Date()
        let writtenBefore = DiskMonitor.processBytesWritten()
        // A process killed for memory leaves no trace, so the last logged value shows how far it got.
        let sampler = Task.detached {
            while !Task.isCancelled && TranscriptionEngine.isLowMemoryDevice {
                SystemLog.info("au", "モデル読み込み中（\(processMemoryMegabytes()) MB）")
                try? await Task.sleep(for: .seconds(1))
            }
        }
        defer { sampler.cancel() }
        do {
            try await engine.load(variant)
            let seconds = Date().timeIntervalSince(started)
            let written = Double(DiskMonitor.processBytesWritten() - writtenBefore) / 1_048_576
            status.setModel(.loaded, variant)
            SystemLog.info("au", String(format: "%@ を読み込みました（%.1f 秒, %d MB, 書き込み %.1f MB）",
                                        variant.title, seconds, processMemoryMegabytes(), written))
            return true
        } catch {
            status.setModel(.failed, variant, error: SystemLog.describe(error))
            SystemLog.error("au", "モデルを読み込めません", error: error)
            return false
        }
    }

    /// A cheap check before loading: the app's checksum pass left its `.verified` marker and
    /// every file of the variant exists. (The catalog's sizes are only approximate for some.)
    nonisolated static func filesPresent(_ variant: ModelVariant) -> Bool {
        guard let directory = ModelCatalog.directory(for: variant) else { return false }
        let manager = FileManager.default
        return manager.fileExists(atPath: directory.appendingPathComponent(".verified").path)
            && ModelCatalog.files(for: variant).allSatisfy {
                manager.fileExists(atPath: directory.appendingPathComponent($0.path).path)
            }
    }

    /// Frees the model after its files were deleted; the caller already reported `missing`.
    func release() async {
        await engine.unload()
        SystemLog.info("au", "削除されたモデルを解放しました")
    }

    // MARK: Sessions

    func begin(_ session: DictationChannel.Session) {
        guard !finished.contains(session.id), !finishing.contains(session.id) else { return }
        DictationChannel.purge(olderThan: 600, keeping: session.id)
        if DictationSettings.livePreview {
            startLive(for: session)
        }
        Task { await prepare() }
    }

    func finish(_ session: DictationChannel.Session) {
        guard !finishing.contains(session.id), !finished.contains(session.id) else { return }
        let live = self.live?.session.id == session.id ? self.live : nil
        stopLive()
        finishing.insert(session.id)
        let started = Date()
        Task {
            // Waits for an in-flight live update, whose result the final pass builds on.
            await serially { await self.transcribeFinal(session, live: live, started: started) }
            finishing.remove(session.id)
            markFinished(session.id)
        }
    }

    func cancel(_ id: String) {
        if live?.session.id == id { stopLive() }
        DictationChannel.deleteAudio(id)
        markFinished(id)
    }

    private func markFinished(_ id: String) {
        finished.append(id)
        if finished.count > 20 { finished.removeFirst() }
    }

    // MARK: Recognition queue

    /// Runs recognition jobs one at a time. The jobs are unstructured tasks, so cancelling the
    /// live loop interrupts its sleep but never a recognition whose result is still useful.
    private func serially<T: Sendable>(_ job: @escaping @MainActor () async -> T) async -> T {
        let previous = engineWork
        let task = Task { @MainActor in
            await previous?.value
            return await job()
        }
        engineWork = Task { _ = await task.value }
        return await task.value
    }

    private func recognizer(for session: DictationChannel.Session) -> LiveTranscriber.Recognizer {
        let variant = DictationSettings.model
        let clean = DictationSettings.cleanTranscript
        let engine = engine
        return { audio in
            try await engine.transcribe(audio, variant: variant, language: session.language, clean: clean)
        }
    }

    // MARK: Partial results (F7)

    private func startLive(for session: DictationChannel.Session) {
        liveTask?.cancel()
        let live = LiveTranscriber(session: session, recognize: recognizer(for: session))
        self.live = live
        lastPartial = ""
        let variant = DictationSettings.model
        liveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(700))
                guard let self, !Task.isCancelled, self.live === live else { return }
                guard await self.engine.isLoaded(variant) else { continue }
                let text: String? = await self.serially {
                    do {
                        return try await live.step()
                    } catch {
                        SystemLog.debug("au", "途中結果の認識に失敗: \(SystemLog.describe(error))")
                        return nil
                    }
                }
                guard let text, !Task.isCancelled, self.live === live else { continue }
                self.publishPartial(text, for: live)
            }
        }
    }

    private func publishPartial(_ raw: String, for live: LiveTranscriber) {
        let text = TextPostProcessor.fromSettings().process(raw)
        guard text != lastPartial else { return }
        lastPartial = text
        DictationChannel.writePartial(.init(
            id: live.session.id,
            text: text,
            audioSeconds: Double(live.totalSamples) / Double(DictationChannel.sampleRate)
        ))
        DarwinNotifier.post(DictationChannel.Notification.partial)
    }

    private func stopLive() {
        liveTask?.cancel()
        liveTask = nil
        live = nil
    }

    // MARK: Final result

    private func transcribeFinal(_ session: DictationChannel.Session, live: LiveTranscriber?, started: Date) async {
        let transcriber = live ?? LiveTranscriber(session: session, recognize: recognizer(for: session))
        transcriber.readNewAudio()
        let audioSeconds = Double(transcriber.totalSamples) / Double(DictationChannel.sampleRate)
        let variant = DictationSettings.model
        func fail(_ message: String) {
            DictationChannel.writeResult(.init(
                id: session.id, text: "", error: message, audioSeconds: audioSeconds,
                processingSeconds: Date().timeIntervalSince(started), createdAt: Date()))
            DarwinNotifier.post(DictationChannel.Notification.result)
        }
        guard transcriber.totalSamples >= minimumSamples else {
            fail("音が短すぎます。もう一度話してください。")
            DictationChannel.deleteAudio(session.id)
            return
        }
        guard await prepare() else {
            if status.currentModelState == .missing {
                fail("モデルがありません。アプリでモデルを取得してください。")
            } else {
                fail("モデルを読み込めませんでした。もう一度お試しください。")
            }
            return
        }
        do {
            let output: LiveTranscriber.Final
            do {
                output = try await transcriber.finish()
            } catch {
                // A failed pass is usually a model in a bad state: reload it and start over
                // from the saved audio once before telling the user.
                SystemLog.notice("au", "認識に失敗したため、モデルを読み込み直して再試行します: \(SystemLog.describe(error))")
                await engine.unload()
                guard await prepare() else { throw error }
                let retry = LiveTranscriber(session: session, recognize: recognizer(for: session))
                retry.readNewAudio()
                output = try await retry.finish()
            }
            let processing = Date().timeIntervalSince(started)
            let text = TextPostProcessor.fromSettings().process(output.text)
            DictationChannel.writeResult(.init(
                id: session.id, text: text, error: nil, audioSeconds: audioSeconds,
                processingSeconds: processing, createdAt: Date()))
            DarwinNotifier.post(DictationChannel.Notification.result)
            DictationChannel.deleteAudio(session.id)
            SystemLog.info("au", String(
                format: "認識しました（音声 %.1f 秒, 処理 %.2f 秒, %d 文字, %d MB, 区間 %d, %@）",
                audioSeconds, processing, text.count, processMemoryMegabytes(), output.segments, output.tail))
            if !text.isEmpty {
                HistoryInbox.add(.init(
                    sessionID: session.id, text: text, rawText: output.text, audioSeconds: audioSeconds,
                    processingSeconds: processing, language: session.language, model: variant,
                    startedAt: session.startedAt))
            }
        } catch {
            fail("認識に失敗しました。もう一度お試しください。")
            SystemLog.error("au", "認識に失敗（音声 \(String(format: "%.1f", audioSeconds)) 秒）", error: error)
        }
    }
}
