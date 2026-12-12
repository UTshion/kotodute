import Foundation
import SwiftData
import UIKit

/// The app's side of keyboard dictation.
///
/// Stays alive in the background (`KeepAlive`), keeps the model loaded, answers keyboard
/// pings, streams partial results while the keyboard records (F7), and turns finished
/// recordings into post-processed text (F4) that is saved to history (F3).
@MainActor
@Observable
final class DictationService {
    enum Activity: Equatable {
        case idle
        case loadingModel
        case listening
        case transcribing
    }

    let models = ModelStore()
    let keepAlive = KeepAlive()

    private(set) var activity: Activity = .idle
    private(set) var modelLoaded = false
    private(set) var modelLoadSeconds: Double?
    private(set) var lastError: String?
    private(set) var lastResultText: String?

    @ObservationIgnored private let engine = TranscriptionEngine()
    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var observers: [DarwinObserver] = []
    @ObservationIgnored private var notificationTokens: [NSObjectProtocol] = []
    @ObservationIgnored private var partialTask: Task<Void, Never>?
    @ObservationIgnored private var partialSessionID: String?
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var finishing: Set<String> = []
    @ObservationIgnored private var finished: [String] = []
    @ObservationIgnored private var started = false

    /// Minimum audio for a recognition attempt: 0.3 s.
    private let minimumSamples = DictationChannel.sampleRate * 3 / 10

    var currentModel: ModelVariant { DictationSettings.model }

    func start(container: ModelContainer) {
        guard !started else { return }
        started = true
        self.container = container
        SystemLog.source = .app
        SystemLog.info("app", "アプリを起動しました（\(processMemoryMegabytes()) MB）")
        keepAlive.start()
        observers = [
            DarwinObserver(DictationChannel.Notification.session) { [weak self] in self?.checkSession() },
            DarwinObserver(DictationChannel.Notification.ping) { [weak self] in self?.answerPing() },
        ]
        let center = NotificationCenter.default
        notificationTokens.append(center.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleMemoryWarning() }
        })
        notificationTokens.append(center.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.keepAlive.verify()
                self?.checkSession()
            }
        })
        writeStatus()
        Task {
            // Trim before loading so a cache that grew past its limit is rebuilt once, not kept.
            let (freed, items) = await Task.detached { (StorageAudit.trim(), StorageAudit.measure()) }.value
            if freed > 0 {
                SystemLog.notice("storage", "\(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file)) を解放しました")
            }
            SystemLog.info("storage", StorageAudit.summary(items))
            await models.prepare()
            // Development hook: `-downloadModel` fetches the selected model without the UI.
            if CommandLine.arguments.contains("-downloadModel"), !models.isReady(currentModel) {
                await models.download(currentModel)
            }
            writeStatus()
            await preload()
            checkSession()
        }
        startWatchdog()
    }

    // MARK: Model

    /// Loads the selected model ahead of the first request so dictation starts fast.
    func preload() async {
        let variant = currentModel
        guard models.isReady(variant) else {
            modelLoaded = false
            writeStatus()
            return
        }
        if modelLoaded, await engine.isLoaded { return }
        activity = activity == .idle ? .loadingModel : activity
        writeStatus()
        let started = Date()
        let writtenBefore = DiskMonitor.processBytesWritten()
        let cacheBefore = await Task.detached { StorageAudit.neuralEngineCacheBytes() }.value
        do {
            try await engine.load(variant)
            modelLoaded = true
            modelLoadSeconds = Date().timeIntervalSince(started)
            lastError = nil
            let cacheAfter = await Task.detached { StorageAudit.neuralEngineCacheBytes() }.value
            let written = Int64(DiskMonitor.processBytesWritten() - writtenBefore)
            SystemLog.info("engine", String(
                format: "%@ を読み込みました（%.1f 秒, %d MB, 書き込み %@, Core ML キャッシュ %@ → %@）",
                variant.title, modelLoadSeconds ?? 0, processMemoryMegabytes(), DiskMonitor.megabytes(written),
                DiskMonitor.megabytes(cacheBefore), DiskMonitor.megabytes(cacheAfter)))
        } catch {
            modelLoaded = false
            lastError = "モデルを読み込めません"
            SystemLog.error("engine", "モデルの読み込みに失敗", error: error)
        }
        if activity == .loadingModel { activity = .idle }
        writeStatus()
    }

    /// Switches the model (F6) and reloads it.
    func select(_ variant: ModelVariant) {
        guard variant != DictationSettings.model else { return }
        DictationSettings.model = variant
        SystemLog.notice("engine", "モデルを \(variant.title) に切り替えました")
        Task {
            await engine.unload()
            modelLoaded = false
            writeStatus()
            await preload()
        }
    }

    func modelDidChangeOnDisk() {
        Task {
            if !models.isReady(currentModel) {
                await engine.unload()
                modelLoaded = false
            }
            writeStatus()
            await preload()
        }
    }

    private func handleMemoryWarning() {
        let memory = processMemoryMegabytes()
        SystemLog.error("app", "メモリ警告を受けました（\(memory) MB）")
        // Keep the model while a recording is active; otherwise drop it to avoid termination.
        guard activity == .idle, UIApplication.shared.applicationState == .background else { return }
        Task {
            await engine.unload()
            modelLoaded = false
            writeStatus()
            SystemLog.notice("engine", "メモリ警告のためモデルを解放しました")
        }
    }

    // MARK: Status

    private func answerPing() {
        keepAlive.verify()
        writeStatus()
        DarwinNotifier.post(DictationChannel.Notification.pong)
    }

    func writeStatus() {
        let state: DictationChannel.ModelState
        if !models.isReady(currentModel) {
            if case .checking = models.state(currentModel) {
                state = .loading
            } else {
                state = .missing
            }
        } else if modelLoaded {
            state = .ready
        } else if lastError != nil {
            state = .failed
        } else {
            state = .loading
        }
        DictationChannel.writeAppStatus(.init(
            updatedAt: Date(),
            modelState: state,
            model: currentModel,
            keepAliveActive: keepAlive.isActive,
            detail: lastError
        ))
    }

    // MARK: Sessions

    /// Reads the session file and reacts to its phase. Called on notifications and by the watchdog.
    func checkSession() {
        guard let session = DictationChannel.readSession() else { return }
        switch session.phase {
        case .recording:
            if isAbandoned(session) {
                SystemLog.notice("session", "録音中のまま更新が止まったため、残りの音声を認識します")
                finalize(session)
            } else if partialSessionID != session.id, DictationSettings.livePreview {
                startPartials(for: session)
            } else if activity == .idle {
                activity = .listening
            }
        case .finished:
            finalize(session)
        case .cancelled:
            stopPartials()
            if activity == .listening { activity = .idle }
            DictationChannel.deleteAudio(session.id)
        }
    }

    /// A keyboard that was killed mid-recording leaves a session that never finishes.
    private func isAbandoned(_ session: DictationChannel.Session) -> Bool {
        Date().timeIntervalSince(session.updatedAt) > 15
    }

    private func startWatchdog() {
        watchdog = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard let self else { return }
                self.keepAlive.verify()
                self.checkSession()
                DictationChannel.purge(olderThan: 600, keeping: DictationChannel.readSession()?.id)
                tick += 1
                if tick % 20 == 0 { self.sampleDisk() }
            }
        }
    }

    // MARK: Disk usage

    @ObservationIgnored private var lastDiskSample = DiskMonitor.sample()

    /// Once a minute: what this process wrote, and how fast the device's free space is falling.
    /// Routine samples are debug entries; a device losing more than 1 MB/s is a notice.
    private func sampleDisk() {
        let previous = lastDiskSample
        let current = DiskMonitor.sample()
        lastDiskSample = current
        let seconds = max(1, current.date.timeIntervalSince(previous.date))
        let written = Int64(current.processBytesWritten) - Int64(previous.processBytesWritten)
        let freed = current.freeBytes - previous.freeBytes
        let message = String(
            format: "%.0f 秒間: アプリの書き込み %@、端末の空き %@（%@/秒）、空き %@",
            seconds, DiskMonitor.megabytes(written), DiskMonitor.megabytes(freed),
            DiskMonitor.megabytes(Int64(Double(freed) / seconds)), DiskMonitor.megabytes(current.freeBytes))
        if Double(-freed) / seconds > 1_000_000 || Double(written) / seconds > 1_000_000 {
            SystemLog.notice("disk", message)
        } else {
            SystemLog.debug("disk", message)
        }
    }

    // MARK: Partial results (F7)

    private func startPartials(for session: DictationChannel.Session) {
        guard !finished.contains(session.id) else { return }
        activity = .listening
        partialTask?.cancel()
        partialSessionID = session.id
        partialTask = Task { [weak self] in
            var lastCount = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(700))
                guard let self, !Task.isCancelled else { return }
                guard let current = DictationChannel.readSession(), current.id == session.id,
                      current.phase == .recording else { return }
                let count = DictationChannel.audioSampleCount(session.id)
                // Wait for at least half a second of new audio before recognising again.
                guard count >= DictationChannel.sampleRate, count - lastCount >= DictationChannel.sampleRate / 2 else { continue }
                lastCount = count
                await self.emitPartial(for: session)
            }
        }
    }

    private func emitPartial(for session: DictationChannel.Session) async {
        guard modelLoaded else { return }
        var audio = DictationChannel.readAudio(session.id)
        // Only the last 30 s are re-read for the preview; the final pass reads everything.
        let window = DictationChannel.sampleRate * 30
        let truncated = audio.count > window
        if truncated {
            audio = Array(audio.suffix(window))
        }
        do {
            let output = try await engine.transcribe(
                audio, variant: currentModel, language: session.language, clean: DictationSettings.cleanTranscript)
            guard DictationChannel.readSession()?.phase == .recording else { return }
            let text = TextPostProcessor.fromSettings().process(output.text)
            DictationChannel.writePartial(.init(
                id: session.id,
                text: truncated ? "…" + text : text,
                audioSeconds: Double(audio.count) / Double(DictationChannel.sampleRate)
            ))
            DarwinNotifier.post(DictationChannel.Notification.partial)
        } catch {
            SystemLog.debug("session", "途中結果の認識に失敗: \(SystemLog.describe(error))")
        }
    }

    private func stopPartials() {
        partialTask?.cancel()
        partialTask = nil
        partialSessionID = nil
    }

    // MARK: Final result

    private func finalize(_ session: DictationChannel.Session) {
        guard !finishing.contains(session.id), !finished.contains(session.id) else { return }
        finishing.insert(session.id)
        let pending = partialTask
        stopPartials()
        activity = .transcribing
        Task {
            // Let an in-flight partial finish so two passes don't compete for the engine.
            await pending?.value
            await transcribeFinal(session)
            finishing.remove(session.id)
            finished.append(session.id)
            if finished.count > 20 { finished.removeFirst() }
            activity = .idle
            writeStatus()
        }
    }

    private func transcribeFinal(_ session: DictationChannel.Session) async {
        let audio = DictationChannel.readAudio(session.id)
        let audioSeconds = Double(audio.count) / Double(DictationChannel.sampleRate)
        let variant = currentModel
        func fail(_ message: String, _ processing: Double = 0) {
            lastError = message
            DictationChannel.writeResult(.init(
                id: session.id, text: "", error: message, audioSeconds: audioSeconds,
                processingSeconds: processing, createdAt: Date()))
            DarwinNotifier.post(DictationChannel.Notification.result)
        }
        guard audio.count >= minimumSamples else {
            fail("音が短すぎます。もう一度話してください。")
            DictationChannel.deleteAudio(session.id)
            return
        }
        guard models.isReady(variant) else {
            fail("モデルがありません。アプリでモデルを取得してください。")
            SystemLog.error("session", "モデルが未取得のまま認識を依頼されました")
            return
        }
        do {
            let output = try await engine.transcribe(
                audio, variant: variant, language: session.language, clean: DictationSettings.cleanTranscript)
            modelLoaded = true
            let text = TextPostProcessor.fromSettings().process(output.text)
            DictationChannel.writeResult(.init(
                id: session.id, text: text, error: nil, audioSeconds: audioSeconds,
                processingSeconds: output.seconds, createdAt: Date()))
            DarwinNotifier.post(DictationChannel.Notification.result)
            DictationChannel.deleteAudio(session.id)
            lastError = nil
            lastResultText = text
            SystemLog.info("session", String(
                format: "認識しました（音声 %.1f 秒, 処理 %.2f 秒, %d 文字, %d MB）",
                audioSeconds, output.seconds, text.count, processMemoryMegabytes()))
            if !text.isEmpty {
                saveHistory(session: session, text: text, raw: output.text,
                            audioSeconds: audioSeconds, processing: output.seconds, variant: variant)
            }
        } catch {
            fail("認識に失敗しました。もう一度お試しください。")
            SystemLog.error("session", "認識に失敗（音声 \(String(format: "%.1f", audioSeconds)) 秒）", error: error)
        }
    }

    private func saveHistory(
        session: DictationChannel.Session, text: String, raw: String,
        audioSeconds: Double, processing: Double, variant: ModelVariant
    ) {
        guard let context = container?.mainContext else { return }
        let id = session.id
        let existing = try? context.fetch(FetchDescriptor<TranscriptRecord>(predicate: #Predicate { $0.sessionID == id }))
        guard existing?.isEmpty ?? true else { return }
        context.insert(TranscriptRecord(
            sessionID: session.id, text: text, rawText: raw, audioSeconds: audioSeconds,
            processingSeconds: processing, language: session.language, model: variant))
        do {
            try context.save()
        } catch {
            SystemLog.error("history", "履歴を保存できません", error: error)
        }
    }
}
