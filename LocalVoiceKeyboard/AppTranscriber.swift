import AVFAudio
import Combine
import FluidAudio
import Foundation

/// Runs Cohere transcription in the containing app. The keyboard extension is killed
/// while loading this model, so the app owns the weights and writes the text back
/// through the app group.
@MainActor
final class AppTranscriber: ObservableObject {
    private let pipeline = CoherePipeline()
    private let engine = AVAudioEngine()
    private let source = AVAudioPlayerNode()
    private var models: CoherePipeline.LoadedModels?
    private var running = false
    private var keeping = false

    /// Silent playback keeps the app running after the user leaves it, so the keyboard
    /// can still ask for a transcription from Notes, Safari, Mail, or LINE.
    func keepAlive() {
        guard !keeping else { return }
        keeping = true
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else { return }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100) else { return }
        buffer.frameLength = 44_100
        engine.mainMixerNode.outputVolume = 0
        do {
            try engine.start()
            source.scheduleBuffer(buffer, at: nil, options: .loops)
            source.play()
            KeyboardTrace.append("待機再生")
        } catch {
            KeyboardTrace.append("待機再生できない")
        }
    }

    func poll() async {
        guard !running, let audio = Self.readAudio(), audio.count > 1600 else { return }
        let requested = Self.requestURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        if !requested, Self.busyIsFresh() || !Self.audioIsOldEnough() { return }
        running = true
        defer { running = false }
        if let request = Self.requestURL {
            try? FileManager.default.removeItem(at: request)
        }
        KeyboardTrace.append("アプリ開始 \(appMemoryMegabytes())MB")
        do {
            let loaded = try await loadModels()
            KeyboardTrace.append("アプリ読み込み後 \(appMemoryMegabytes())MB")
            let result = try await pipeline.transcribeLong(
                audio: audio,
                models: loaded,
                language: .japanese,
                transcriptMode: .clean
            )
            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let mark = text.isEmpty ? "アプリ空" : "アプリ文字\(text.count)"
            KeyboardTrace.append("\(mark) \(appMemoryMegabytes())MB")
            if let url = Self.resultURL {
                try text.write(to: url, atomically: true, encoding: .utf8)
            }
            if let audioURL = Self.audioURL {
                try? FileManager.default.removeItem(at: audioURL)
            }
        } catch {
            let reason = describeAudioError(error).replacingOccurrences(of: "\n", with: " ")
            KeyboardTrace.append("アプリ失敗 \(String(reason.prefix(120))) \(appMemoryMegabytes())MB")
            if let url = Self.errorURL {
                try? String(reason.prefix(200)).write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }

    private func loadModels() async throws -> CoherePipeline.LoadedModels {
        if let models { return models }
        guard let directory = Self.modelDirectory() else {
            throw CocoaError(.fileNoSuchFile)
        }
        let loaded = try await CoherePipeline.loadModels(
            encoderDir: directory,
            decoderDir: directory,
            vocabDir: directory,
            model: .transcribe2Nano,
            wordTimestamps: false
        )
        models = loaded
        return loaded
    }

    private static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: RecordingDiagnostic.groupID)
    }

    static var audioURL: URL? { container?.appendingPathComponent("pending-recording.bin") }
    static var requestURL: URL? { container?.appendingPathComponent("transcript.request") }
    static var resultURL: URL? { container?.appendingPathComponent("transcript.result") }
    static var errorURL: URL? { container?.appendingPathComponent("transcript.error") }
    private static var busyURL: URL? { container?.appendingPathComponent("pending-recording.busy") }

    private static func busyIsFresh() -> Bool {
        guard let url = busyURL,
              let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else {
            return false
        }
        return Date().timeIntervalSince(modified) < 6
    }

    private static func audioIsOldEnough() -> Bool {
        guard let url = audioURL,
              let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else {
            return false
        }
        return Date().timeIntervalSince(modified) > 20
    }

    private static func modelDirectory() -> URL? {
        container?.appendingPathComponent("Models/q8", isDirectory: true)
    }

    private static func readAudio() -> [Float]? {
        guard let url = audioURL, let data = try? Data(contentsOf: url) else { return nil }
        let count = data.count / MemoryLayout<Float>.size
        guard count > 1600 else { return nil }
        var samples = [Float](repeating: 0, count: count)
        _ = samples.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        return samples
    }
}
