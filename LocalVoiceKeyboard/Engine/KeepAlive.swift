import AVFAudio
import Foundation

/// Keeps the app running in the background with silent playback, so the keyboard can ask it
/// for transcriptions from any app. Restarts itself after interruptions (calls, Siri, other
/// audio apps), route changes and media-server resets.
@MainActor
@Observable
final class KeepAlive {
    private(set) var isActive = false
    private(set) var lastInterruption: Date?
    private(set) var restartCount = 0

    @ObservationIgnored private var engine = AVAudioEngine()
    @ObservationIgnored private var player = AVAudioPlayerNode()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var wanted = false
    @ObservationIgnored private var retryTask: Task<Void, Never>?

    func start() {
        wanted = true
        if observers.isEmpty {
            installObservers()
        }
        restart(reason: "起動")
    }

    func stop() {
        wanted = false
        player.stop()
        engine.stop()
        isActive = false
    }

    /// Re-checks the engine; called when the app returns to the foreground.
    func verify() {
        guard wanted, !isActive || !engine.isRunning else { return }
        restart(reason: "停止を検知")
    }

    /// Recording in the keyboard interrupts the silent player, and the matching "ended"
    /// notification does not always arrive. Retry until playback runs again so the app is not
    /// suspended while it should be transcribing.
    private func scheduleRetries() {
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            for attempt in 1...300 {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, self.wanted, !self.isActive else { return }
                self.restart(reason: "割り込み後の再試行 \(attempt)", quiet: attempt > 1)
            }
        }
    }

    private func restart(reason: String, quiet: Bool = false) {
        guard wanted else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            if !quiet {
                SystemLog.error("keepalive", "音声セッションを有効にできない（\(reason)）", error: error)
            }
            isActive = false
            return
        }
        player.stop()
        engine.stop()
        if engine.attachedNodes.contains(player) {
            engine.detach(player)
        }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100) else { return }
        buffer.frameLength = 44_100
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0
        do {
            try engine.start()
            player.scheduleBuffer(buffer, at: nil, options: .loops)
            player.play()
            isActive = true
            retryTask?.cancel()
            retryTask = nil
            restartCount += 1
            if reason == "起動" {
                SystemLog.info("keepalive", "待機再生を開始（\(reason)）")
            } else {
                SystemLog.notice("keepalive", "待機再生を再開（\(reason)）")
            }
        } catch {
            isActive = false
            if !quiet {
                SystemLog.error("keepalive", "待機再生を開始できない（\(reason)）", error: error)
            }
        }
    }

    private func installObservers() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: session, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let type = raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            MainActor.assumeIsolated {
                guard let self else { return }
                switch type {
                case .began:
                    self.isActive = false
                    self.lastInterruption = Date()
                    SystemLog.notice("keepalive", "音声の割り込みで待機再生が止まりました")
                    self.scheduleRetries()
                case .ended:
                    self.restart(reason: "割り込み終了")
                default:
                    break
                }
            }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                SystemLog.error("keepalive", "メディアサービスがリセットされました")
                self.engine = AVAudioEngine()
                self.player = AVAudioPlayerNode()
                self.restart(reason: "メディアサービスのリセット")
            }
        })
        observers.append(center.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.engine.isRunning else { return }
                self.restart(reason: "出力経路の変更")
            }
        })
    }
}
