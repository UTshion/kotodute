import Accelerate
import Foundation

/// Finds clear pauses in 16 kHz audio so a recording can be recognised segment by segment.
///
/// Works on 50 ms frames. The noise floor is a low percentile of the last 30 s of levels, so it
/// follows the automatic gain control in `getUserMedia`; speech is anything well above it.
nonisolated struct SpeechSegmenter: Sendable {
    static let frameSamples = DictationChannel.sampleRate / 20
    /// Segments are only committed once they are this long (8 s), so short dictations stay whole.
    static let minimumSegmentFrames = 160
    /// A pause must last this long (0.8 s) to be cut; the cut goes in its first half.
    static let minimumPauseFrames = 16
    /// Without a pause, a segment is cut at its quietest point before this length (25 s).
    static let maximumSegmentFrames = 500
    static let forcedCutSearchFrames = 200
    private static let noiseHistoryFrames = 600

    /// Levels in dBFS of the analysed frames, from the start of the uncommitted audio.
    private(set) var levels: [Float] = []
    private var history: [Float] = []
    private(set) var noiseDB: Float = -60

    /// Frames below this count as a pause: near the noise floor (lower than the keyboard's
    /// auto-stop threshold of noise + 12 dB, so soft speech is not cut) and well below the
    /// typical level of the current segment, in case the floor estimate drifted into speech.
    var pauseThreshold: Float {
        let floor = max(noiseDB + 9, -54)
        guard levels.count >= 20 else { return floor }
        let sorted = levels.sorted()
        return min(floor, sorted[sorted.count * 3 / 4] - 12)
    }
    /// Anything that might be quiet speech; used before skipping audio as silent.
    var activityThreshold: Float { max(noiseDB + 6, -58) }

    /// Analyses the whole frames of `samples` (the uncommitted audio) not yet seen.
    mutating func analyze(_ samples: [Float]) {
        let available = samples.count / Self.frameSamples
        guard available > levels.count else { return }
        samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            for index in levels.count..<available {
                var rms: Float = 0
                vDSP_rmsqv(base + index * Self.frameSamples, 1, &rms, vDSP_Length(Self.frameSamples))
                let db = 20 * log10(max(rms, 1e-7))
                levels.append(db)
                history.append(db)
            }
        }
        if history.count > Self.noiseHistoryFrames {
            history.removeFirst(history.count - Self.noiseHistoryFrames)
        }
        let sorted = history.sorted()
        // A low percentile: continuous speech leaves few quiet frames, so the median-ish
        // levels would sit inside the speech.
        noiseDB = sorted[sorted.count / 50]
    }

    /// Frame index to cut the uncommitted audio at, or nil to keep growing it.
    func cutFrame() -> Int? {
        let half = Self.minimumPauseFrames / 2
        let threshold = pauseThreshold
        var sawSpeech = false
        var pauseStart: Int?
        for (index, level) in levels.enumerated() {
            if level > threshold {
                sawSpeech = true
                pauseStart = nil
                continue
            }
            let start = pauseStart ?? index
            pauseStart = start
            guard sawSpeech, index - start + 1 >= Self.minimumPauseFrames else { continue }
            // Leave at least half a pause on each side of the cut.
            let cut = max(start + half, Self.minimumSegmentFrames)
            if index - cut + 1 >= half { return cut }
        }
        guard levels.count >= Self.maximumSegmentFrames else { return nil }
        // No pause within the limit: cut at the quietest 100 ms of the last stretch.
        let lower = Self.maximumSegmentFrames - Self.forcedCutSearchFrames
        var best = lower
        var bestLevel = Float.infinity
        for index in lower..<(Self.maximumSegmentFrames - 1) {
            let level = levels[index] + levels[index + 1]
            if level < bestLevel {
                bestLevel = level
                best = index
            }
        }
        return best + 1
    }

    /// Whether any analysed frame from `start` on might hold speech.
    func hasActivity(from start: Int = 0, to end: Int? = nil) -> Bool {
        let end = min(end ?? levels.count, levels.count)
        guard start < end else { return false }
        let threshold = activityThreshold
        return levels[start..<end].contains { $0 > threshold }
    }

    /// Forgets the first `count` frames after they were committed.
    mutating func drop(_ count: Int) {
        levels.removeFirst(min(count, levels.count))
    }
}

/// Recognises one recording while it is being made (F7).
///
/// Instead of re-recognising the whole recording on every update, audio up to a clear pause
/// is recognised once and committed; previews and the final pass only cover the audio after
/// the last commit. When the recording ends shortly after the last preview, with nothing but
/// silence since, that preview is the final text and no recognition is needed at all.
@MainActor
final class LiveTranscriber {
    typealias Recognizer = @MainActor (_ audio: [Float]) async throws -> String

    struct Final {
        let text: String
        let audioSeconds: Double
        let segments: Int
        let tail: String
    }

    let session: DictationChannel.Session
    private let reader: SharedAudioReader
    private let recognize: Recognizer
    private var segmenter = SpeechSegmenter()
    /// Audio after the last committed segment.
    private var pending: [Float] = []
    private var committedSamples = 0
    private var committed: [String] = []
    /// The last recognition of `pending[0..<samples]`.
    private var preview: (samples: Int, text: String)?

    init(session: DictationChannel.Session, recognize: @escaping Recognizer) {
        self.session = session
        self.reader = SharedAudioReader(sessionID: session.id)
        self.recognize = recognize
    }

    var totalSamples: Int { committedSamples + pending.count }

    /// Reads audio the keyboard appended since the last call.
    func readNewAudio() {
        let samples = reader.readNew()
        guard !samples.isEmpty else { return }
        pending.append(contentsOf: samples)
        segmenter.analyze(pending)
    }

    /// One live update: commits a finished segment or refreshes the preview of the rest.
    /// Returns the raw text to show, or nil when nothing changed.
    func step() async throws -> String? {
        readNewAudio()
        if let cut = segmenter.cutFrame() {
            let samples = cut * SpeechSegmenter.frameSamples
            let text = segmenter.hasActivity(to: cut) ? try await recognize(Array(pending[..<samples])) : ""
            commit(text, samples: samples, frames: cut)
            // Speech after the pause would otherwise vanish from the preview until the next update.
            return try await refreshPreview() ?? Self.join(committed)
        }
        return try await refreshPreview()
    }

    private func refreshPreview() async throws -> String? {
        let covered = preview?.samples ?? 0
        guard pending.count >= DictationChannel.sampleRate,
              pending.count - covered >= DictationChannel.sampleRate / 2,
              segmenter.hasActivity(from: covered / SpeechSegmenter.frameSamples) else { return nil }
        let audio = pending
        let text = try await recognize(audio)
        preview = (audio.count, text)
        return Self.join(committed + [text])
    }

    /// Recognises what is left once the recording has ended and joins it to the committed text.
    func finish() async throws -> Final {
        readNewAudio()
        let tail: (text: String, how: String)
        if committed.isEmpty, preview == nil {
            // Nothing was recognised live: recognise the whole recording as before.
            tail = (try await recognize(pending), "全体")
        } else if let preview, !segmenter.hasActivity(from: preview.samples / SpeechSegmenter.frameSamples) {
            tail = (preview.text, "途中結果を再利用")
        } else if committed.isEmpty || segmenter.hasActivity() {
            tail = (try await recognize(pending), "末尾 \(String(format: "%.1f", Double(pending.count) / Double(DictationChannel.sampleRate))) 秒")
        } else {
            // After a committed segment only a pause is left; recognising it can only add noise.
            tail = ("", "末尾は無音")
        }
        return Final(
            text: Self.join(committed + [tail.text]),
            audioSeconds: Double(totalSamples) / Double(DictationChannel.sampleRate),
            segments: committed.count + 1,
            tail: tail.how)
    }

    private func commit(_ text: String, samples: Int, frames: Int) {
        committed.append(text)
        pending.removeFirst(samples)
        committedSamples += samples
        segmenter.drop(frames)
        preview = nil
    }

    /// Joins segment texts: no separator next to Japanese or Chinese, a space otherwise.
    nonisolated static func join(_ parts: [String]) -> String {
        var result = ""
        for part in parts {
            let text = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if let last = result.unicodeScalars.last, let first = text.unicodeScalars.first,
               !isSpaceless(last), !isSpaceless(first) {
                result += " "
            }
            result += text
        }
        return result
    }

    private nonisolated static func isSpaceless(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3000...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF: true
        default: false
        }
    }
}
