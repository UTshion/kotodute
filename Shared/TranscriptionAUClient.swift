import AVFoundation
import AudioToolbox
import Foundation

/// Hosts the Transcription Audio Unit extension out of process and exchanges messages with it.
///
/// The extension's process lives as long as this host holds the unit. If it went away (iOS
/// ended it, or it crashed), a message gets no reply; the next message starts a fresh one.
nonisolated final class TranscriptionAUClient: @unchecked Sendable {
    typealias Command = TranscriptionAUContract.Command
    private typealias Key = TranscriptionAUContract.Key

    /// One reply from the extension. Property-list values only, so sharing it is safe.
    struct Reply: @unchecked Sendable {
        let values: [AnyHashable: Any]

        var modelState: TranscriptionAUContract.ModelState? {
            (values[Key.modelState] as? String).flatMap(TranscriptionAUContract.ModelState.init)
        }
        var error: String? { values[Key.error] as? String }
        var memoryMB: Int { values[Key.memoryMB] as? Int ?? -1 }
    }

    private let queue = DispatchQueue(label: "shion.localvoicekeyboard.au-client")
    private var audioUnit: AVAudioUnit?
    private var channel: (any AUMessageChannel)?

    /// Sends a message, starting the extension first if needed; nil when it didn't answer.
    func send(_ command: Command, _ payload: [AnyHashable: Any] = [:]) async -> Reply? {
        // Property-list values only, like the reply.
        let message = Reply(values: payload)
        return await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.sendOnQueue(command, message.values)) }
        }
    }

    /// Sends a recording session (`begin` or `finish`).
    func send(_ command: Command, session: DictationChannel.Session) async -> Reply? {
        guard let data = try? JSONEncoder().encode(session) else { return nil }
        return await send(command, [Key.session: data])
    }

    var isConnected: Bool { queue.sync { channel != nil } }

    private func sendOnQueue(_ command: Command, _ payload: [AnyHashable: Any]) -> Reply? {
        guard connect() else { return nil }
        var message = payload
        message[Key.command] = command.rawValue
        guard let reply = channel?.callAudioUnit?(message), !reply.isEmpty else {
            // No answer: the process is gone. Drop it so the next message starts a new one.
            SystemLog.notice("au-client", L("音声認識 AU が応答しません（\(command.rawValue)）"))
            channel = nil
            audioUnit = nil
            return nil
        }
        return Reply(values: reply)
    }

    private func connect() -> Bool {
        if channel != nil { return true }
        let description = TranscriptionAUContract.componentDescription
        // Right after an install the component can take a moment to register.
        let discoveryDeadline = Date().addingTimeInterval(3)
        while AVAudioUnitComponentManager.shared().components(matching: description).isEmpty {
            guard Date() < discoveryDeadline else {
                SystemLog.error("au-client", L("音声認識 AU が見つかりません（未登録、または権限がない）"))
                return false
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        let started = Date()
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var unit: AVAudioUnit?
        nonisolated(unsafe) var failure: Error?
        AVAudioUnit.instantiate(with: description, options: [.loadOutOfProcess]) { instantiated, error in
            unit = instantiated
            failure = error
            done.signal()
        }
        guard done.wait(timeout: .now() + 10) == .success, let unit else {
            SystemLog.error("au-client", L("音声認識 AU を起動できません: \(failure.map { SystemLog.describe($0) } ?? L("タイムアウト"))"))
            return false
        }
        audioUnit = unit
        channel = unit.auAudioUnit.messageChannel(for: TranscriptionAUContract.messageChannelName)
        SystemLog.info("au-client", L("音声認識 AU に接続しました（\(decimal(Date().timeIntervalSince(started), 2)) 秒）"))
        return true
    }
}
