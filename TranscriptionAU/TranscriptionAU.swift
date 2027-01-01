import AVFoundation
import AudioToolbox
import CoreAudioKit
import UIKit

/// The extension's entry point. It shows no interface: the UI kind of Audio Unit extension is
/// used because it runs without the plain kind's memory ceiling, which a 600 MB model needs.
final class TranscriptionAUViewController: AUViewController, AUAudioUnitFactory {
    override func loadView() {
        view = UIView()
    }

    nonisolated func createAudioUnit(with componentDescription: AudioComponentDescription) throws -> AUAudioUnit {
        try TranscriptionAU(componentDescription: componentDescription)
    }
}

/// An Audio Unit that renders no audio: the keyboard hosts it only for its message channel,
/// which runs recognition in this extension's process.
nonisolated final class TranscriptionAU: AUAudioUnit {
    private var inputBusArray: AUAudioUnitBusArray!
    private var outputBusArray: AUAudioUnitBusArray!
    private let channel = TranscriptionAUMessageChannel()

    override init(componentDescription: AudioComponentDescription,
                  options: AudioComponentInstantiationOptions = []) throws {
        try super.init(componentDescription: componentDescription, options: options)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1) else {
            throw CocoaError(.featureUnsupported)
        }
        inputBusArray = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [try AUAudioUnitBus(format: format)])
        outputBusArray = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [try AUAudioUnitBus(format: format)])
        SystemLog.source = .audioUnit
        SystemLog.info("au", L("音声認識 AU を起動しました（\(processMemoryMegabytes()) MB, pid \(Int(getpid()))）"))
    }

    override var inputBusses: AUAudioUnitBusArray { inputBusArray }
    override var outputBusses: AUAudioUnitBusArray { outputBusArray }

    override var internalRenderBlock: AUInternalRenderBlock {
        { _, _, _, _, _, _, _ in kAudioUnitErr_NoConnection }
    }

    override func messageChannel(for channelName: String) -> any AUMessageChannel {
        guard channelName == TranscriptionAUContract.messageChannelName else {
            return super.messageChannel(for: channelName)
        }
        return channel
    }
}
