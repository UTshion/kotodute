import Foundation
import SwiftData
import UIKit

/// The app's side of dictation. Recognition runs in the Audio Unit extension the keyboard
/// hosts, so the app never has to run for dictation: it fetches and verifies the models, and
/// moves finished dictations from the extension's inbox into the history and totals (F3).
@MainActor
@Observable
final class DictationService {
    let models = ModelStore()
    /// While the keyboard's conversion model is on its way (about 74 MB, once).
    private(set) var isFetchingConversionModel = false

    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var observers: [DarwinObserver] = []
    @ObservationIgnored private var notificationTokens: [NSObjectProtocol] = []
    @ObservationIgnored private var diskTask: Task<Void, Never>?
    @ObservationIgnored private var started = false
    /// Set by the keyboard's download link until the models were checked.
    @ObservationIgnored private var downloadRequested = false
    @ObservationIgnored private var modelsPrepared = false

    var currentModel: ModelVariant { DictationSettings.model }

    func start(container: ModelContainer) {
        guard !started else { return }
        started = true
        self.container = container
        UsageLedger.backfillIfNeeded(in: container.mainContext)
        UsageLedger.recomputeTypingIfNeeded(in: container.mainContext)
        SystemLog.source = .app
        SystemLog.info("app", "アプリを起動しました（\(processMemoryMegabytes()) MB）")
        importHistory()
        observers = [
            DarwinObserver(HistoryInbox.notification) { [weak self] in self?.importHistory() },
        ]
        notificationTokens.append(NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.importHistory() }
        })
        Task {
            let (freed, items) = await Task.detached { (StorageAudit.trim(), StorageAudit.measure()) }.value
            if freed > 0 {
                SystemLog.notice("storage", "\(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file)) を解放しました")
            }
            SystemLog.info("storage", StorageAudit.summary(items))
            await models.prepare()
            modelsPrepared = true
            if downloadRequested {
                await downloadRequestedModel()
            }
            isFetchingConversionModel = ConversionModelStore.needsInstall
            await ConversionModelStore.ensureInstalled()
            isFetchingConversionModel = false
        }
        diskTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                self?.sampleDisk()
            }
        }
    }

    // MARK: Model

    /// The keyboard found no model: fetch the selected one instead of asking the user to.
    func requestModelDownload() {
        downloadRequested = true
        // Before the launch check finishes, `start` picks the request up.
        guard modelsPrepared else { return }
        Task { await downloadRequestedModel() }
    }

    private func downloadRequestedModel() async {
        downloadRequested = false
        let variant = currentModel
        guard !models.isReady(variant), !models.isDownloading else { return }
        SystemLog.notice("model", "モデルがないため \(variant.title) を自動で取得します")
        await models.download(variant)
    }

    /// Switches the model (F6); the extension loads it the next time the keyboard appears.
    func select(_ variant: ModelVariant) {
        guard variant != DictationSettings.model else { return }
        DictationSettings.model = variant
        SystemLog.notice("engine", "モデルを \(variant.title) に切り替えました")
    }

    // MARK: History

    /// Moves the extension's finished dictations into the history and the totals.
    func importHistory() {
        guard let context = container?.mainContext else { return }
        let pending = HistoryInbox.pending()
        guard !pending.isEmpty else { return }
        for (entry, _) in pending {
            let id = entry.sessionID
            let existing = (try? context.fetchCount(FetchDescriptor<TranscriptRecord>(predicate: #Predicate { $0.sessionID == id }))) ?? 0
            guard existing == 0 else { continue }
            context.insert(TranscriptRecord(
                sessionID: entry.sessionID, text: entry.text, rawText: entry.rawText,
                audioSeconds: entry.audioSeconds, processingSeconds: entry.processingSeconds,
                language: entry.language, model: entry.model))
            // Totals live apart from the history so deleting history leaves them as they were.
            UsageLedger.record(.init(date: entry.startedAt, text: entry.text, language: entry.language,
                                     audioSeconds: entry.audioSeconds, waitSeconds: entry.processingSeconds), in: context)
        }
        do {
            try context.save()
            // Only once stored: a failed save leaves the entries for the next try.
            pending.forEach { try? FileManager.default.removeItem(at: $0.file) }
            SystemLog.info("history", "音声入力 \(pending.count) 件を履歴に追加しました")
        } catch {
            SystemLog.error("history", "履歴を保存できません", error: error)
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
        // Only unusual write rates are recorded; a line every minute would itself add writes.
        if Double(-freed) / seconds > 1_000_000 || Double(written) / seconds > 1_000_000 {
            SystemLog.notice("disk", message)
        }
    }
}
