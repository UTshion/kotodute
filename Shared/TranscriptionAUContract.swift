import AudioToolbox
import Foundation

/// The message contract between the keyboard and the Transcription Audio Unit extension it
/// hosts out of process, where recognition runs. The component codes repeat the ones in the
/// extension's Info.plist.
///
/// Audio travels through the shared container (`SharedAudioWriter`), partial and final text
/// come back as `DictationChannel` files with Darwin notifications; messages only steer.
nonisolated enum TranscriptionAUContract {
    static let messageChannelName = "shion.localvoicekeyboard.transcription-au"

    static var componentDescription: AudioComponentDescription {
        AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: fourCharacterCode("lvkt"),
            componentManufacturer: fourCharacterCode("LVKb"),
            componentFlags: 0,
            componentFlagsMask: 0
        )
    }

    enum Command: String {
        /// Answers with the extension's memory and model state.
        case status
        /// Starts loading the selected model (or switching to it); poll `status` for the outcome.
        case load
        /// A recording started: `session` holds the JSON `DictationChannel.Session`. The
        /// extension follows the shared audio file and publishes partial results.
        case begin
        /// The recording of `session` ended: recognise the rest and publish the result. Sent
        /// again with the same session after a reconnect; the audio file is recognised anew.
        case finish
        /// Drops the recording `sessionID` without a result.
        case cancel
    }

    enum Key {
        static let command = "command"
        static let memoryMB = "memoryMB"
        static let modelState = "modelState"
        static let error = "error"
        static let session = "session"
        static let sessionID = "sessionID"
        static let model = "model"
    }

    enum ModelState: String {
        case unloaded, loading, loaded, failed
        /// The selected model's files are not in the shared container.
        case missing
    }

    private static func fourCharacterCode(_ code: String) -> FourCharCode {
        code.utf8.reduce(0) { ($0 << 8) | FourCharCode($1) }
    }
}
