import AVFAudio
import Foundation

struct RecordingMeter: Sendable {
    var frameCount: Int
    var peak: Float
    var sampleRate: Double
    var channelCount: Int
}

nonisolated final class KeyboardRecorder: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var frameCount = 0
    private var peak: Float = 0
    private var sampleRate: Double = 0
    private var channelCount = 0
    private var tapInstalled = false

    func start() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
        try session.setActive(true)

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw RecordingError.invalidFormat(sampleRate: format.sampleRate, channelCount: Int(format.channelCount))
        }

        let bufferSize = AVAudioFrameCount(format.sampleRate * 0.1)
        if tapInstalled {
            input.removeTap(onBus: 0)
            tapInstalled = false
        }
        try installTap(on: input, bufferSize: bufferSize, format: format)
        tapInstalled = true

        lock.lock()
        frameCount = 0
        peak = 0
        sampleRate = format.sampleRate
        channelCount = Int(format.channelCount)
        lock.unlock()

        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            tapInstalled = false
            throw error
        }
    }

    func stop() {
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    func meter() -> RecordingMeter {
        lock.lock()
        defer { lock.unlock() }
        return RecordingMeter(
            frameCount: frameCount,
            peak: peak,
            sampleRate: sampleRate,
            channelCount: channelCount
        )
    }

    private func installTap(on input: AVAudioInputNode, bufferSize: AVAudioFrameCount, format: AVAudioFormat) throws {
        let consume = { [self] (buffer: AVAudioPCMBuffer, _: AVAudioTime) in
            self.consume(buffer)
        }
        if #available(iOS 27.0, *) {
            try input.installTap(onBus: 0, bufferSize: bufferSize, format: format, block: consume)
        } else {
            input.installTap(onBus: 0, bufferSize: bufferSize, format: format, block: consume)
        }
    }

    private func consume(_ buffer: AVAudioPCMBuffer) {
        guard let channels = buffer.floatChannelData else { return }
        let frames = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)
        var localPeak: Float = 0
        for channel in 0..<channelCount {
            let samples = channels[channel]
            for index in 0..<frames {
                let amplitude = abs(samples[index])
                if amplitude > localPeak {
                    localPeak = amplitude
                }
            }
        }
        lock.lock()
        frameCount += frames
        if localPeak > peak {
            peak = localPeak
        }
        lock.unlock()
    }
}

enum KeyboardTrace {
    private static var fileURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: RecordingDiagnostic.groupID)?
            .appendingPathComponent("keyboard-trace.txt")
    }

    static func reset() {
        guard let url = fileURL else { return }
        try? Data().write(to: url, options: .atomic)
    }

    static func append(_ message: String) {
        guard let url = fileURL, let data = (message + "\n").data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: url.path),
           let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
            try? handle.close()
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }

    static func text() -> String {
        guard let url = fileURL, let raw = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return String(raw.suffix(500))
    }
}

enum RecordingDiagnostic {
    static let groupID = "group.shion.localvoicekeyboard"

    static func write(name: String, body: String) {
        let text = body
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) {
            let file = url.appendingPathComponent(name)
            try? text.write(to: file, atomically: true, encoding: .utf8)
        }
        if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            try? text.write(to: documents.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
    }
}

func describeAudioError(_ error: Error) -> String {
    var lines: [String] = []
    var current: NSError? = error as NSError
    var depth = 0
    while let err = current, depth < 5 {
        lines.append("\(err.domain) \(err.code) \(fourCC(err.code))")
        let extras = err.userInfo.compactMap { key, value -> String? in
            if key == NSUnderlyingErrorKey || key == NSLocalizedDescriptionKey {
                return nil
            }
            if let number = value as? NSNumber {
                return "\(key) \(number.intValue) \(fourCC(number.intValue))"
            }
            if let text = value as? String, text.count < 80 {
                return "\(key) \(text)"
            }
            return nil
        }
        if !extras.isEmpty {
            lines.append(extras.joined(separator: " "))
        }
        current = err.userInfo[NSUnderlyingErrorKey] as? NSError
        depth += 1
    }
    return lines.joined(separator: "\n")
}

private func fourCC(_ code: Int) -> String {
    let value = UInt32(bitPattern: Int32(truncatingIfNeeded: code))
    let bytes = [
        UInt8((value >> 24) & 0xff),
        UInt8((value >> 16) & 0xff),
        UInt8((value >> 8) & 0xff),
        UInt8(value & 0xff),
    ]
    guard bytes.allSatisfy({ $0 >= 32 && $0 < 127 }) else { return "" }
    return String(bytes: bytes, encoding: .ascii) ?? ""
}

enum RecordingError: Error {
    case invalidFormat(sampleRate: Double, channelCount: Int)
}

extension RecordingError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .invalidFormat(let sampleRate, let channelCount):
            return "input format sampleRate \(sampleRate) channels \(channelCount)"
        }
    }
}
