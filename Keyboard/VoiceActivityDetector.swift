import Foundation

/// Energy-based end-of-speech detection for auto-stop (F1).
///
/// Tracks the noise floor from the quietest chunks, declares speech once the level stays
/// well above it, and reports the end of an utterance after `silenceSeconds` of quiet.
/// Relative thresholds keep it working with the automatic gain control in `getUserMedia`.
struct VoiceActivityDetector {
    enum Decision: Equatable {
        case none
        case endOfSpeech
        case noSpeech
    }

    var silenceSeconds: Double
    var noSpeechTimeout: Double = 10

    private var noiseDB: Float = -60
    private var elapsed: Double = 0
    private var speechSeconds: Double = 0
    private var silence: Double = 0
    private(set) var hasSpeech = false

    init(silenceSeconds: Double) {
        self.silenceSeconds = silenceSeconds
    }

    /// Feeds one chunk's RMS and its duration in seconds.
    mutating func process(rms: Float, duration: Double) -> Decision {
        elapsed += duration
        let db = 20 * log10(max(rms, 1e-7))

        // Follow quiet chunks quickly and loud ones very slowly.
        if db < noiseDB {
            noiseDB = noiseDB * 0.7 + db * 0.3
        } else if !isSpeech(db) {
            noiseDB += Float(duration) * 1.5
        }
        if elapsed < 0.25 { return .none }

        if isSpeech(db) {
            speechSeconds += duration
            silence = 0
            if speechSeconds >= 0.25 { hasSpeech = true }
        } else {
            // Anything below the speech threshold counts as a pause; automatic gain control
            // lifts room noise between sentences, so requiring near-floor levels never ends.
            silence += duration
            if !hasSpeech { speechSeconds = max(0, speechSeconds - duration) }
        }

        if hasSpeech, silence >= silenceSeconds { return .endOfSpeech }
        if !hasSpeech, elapsed >= noSpeechTimeout { return .noSpeech }
        return .none
    }

    private func isSpeech(_ db: Float) -> Bool {
        db > max(noiseDB + 12, -52)
    }
}
