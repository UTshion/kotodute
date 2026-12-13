import AudioToolbox
import Foundation

/// Answers the keyboard's messages. Messages arrive on a background thread and must be answered
/// synchronously, so the work is handed to `AUDictation` and its outcome is reported by `status`.
nonisolated final class TranscriptionAUMessageChannel: NSObject, AUMessageChannel, @unchecked Sendable {
    private typealias Key = TranscriptionAUContract.Key

    var callHostBlock: CallHostBlock?

    private let dictation = AUDictation()
    private var status: AUStatus { dictation.status }

    func callAudioUnit(_ message: [AnyHashable: Any]) -> [AnyHashable: Any] {
        guard let raw = message[Key.command] as? String,
              let command = TranscriptionAUContract.Command(rawValue: raw) else { return [:] }
        let dictation = dictation
        switch command {
        case .status:
            break
        case .load:
            // Answered right away, so the keyboard knows a model is missing before it records,
            // and a poll right after `load` never reads a stale `unloaded`.
            let variant = DictationSettings.model
            if !AUDictation.filesPresent(variant) {
                // Deleted in the app while loaded here: let go of it too.
                if status.currentModelState == .loaded { Task { @MainActor in await dictation.release() } }
                status.setModel(.missing, variant)
                return status.reply()
            } else if status.currentModelState != .loaded {
                status.setModel(.loading, variant)
            }
            Task { @MainActor in await dictation.prepare() }
        case .begin, .finish:
            guard let data = message[Key.session] as? Data,
                  let session = try? JSONDecoder().decode(DictationChannel.Session.self, from: data) else { return [:] }
            Task { @MainActor in
                if command == .begin { dictation.begin(session) } else { dictation.finish(session) }
            }
        case .cancel:
            guard let id = message[Key.sessionID] as? String else { return [:] }
            Task { @MainActor in dictation.cancel(id) }
        }
        return status.reply()
    }
}
