import Foundation
import Testing

/// `VoiceActivityDetector` lives in the keyboard extension; its file is compiled into this target.
@MainActor
@Suite("VoiceActivityDetector")
struct VoiceActivityDetectorTests {
    /// 1/8 s chunks keep the elapsed time exact in binary floating point.
    private let chunk = 0.125
    private let quiet: Float = 0.0001   // -80 dB
    private let loud: Float = 0.1       // -20 dB

    /// Feeds the levels and returns the first decision other than `.none`, with its 1-based chunk.
    private func firstDecision(
        _ levels: [Float], silenceSeconds: Double = 1
    ) -> (decision: VoiceActivityDetector.Decision, chunk: Int)? {
        var detector = VoiceActivityDetector(silenceSeconds: silenceSeconds)
        for (index, level) in levels.enumerated() {
            let decision = detector.process(rms: level, duration: chunk)
            if decision != .none { return (decision, index + 1) }
        }
        return nil
    }

    @Test func reportsNoSpeechAfterTheTimeout() {
        let result = firstDecision(Array(repeating: quiet, count: 120))
        #expect(result?.decision == .noSpeech)
        #expect(result?.chunk == 80) // 80 × 0.125 s = 10 s
    }

    @Test func reportsEndOfSpeechAfterTheSilence() {
        let levels = Array(repeating: quiet, count: 4) + Array(repeating: loud, count: 8) + Array(repeating: quiet, count: 20)
        let result = firstDecision(levels)
        #expect(result?.decision == .endOfSpeech)
        #expect(result?.chunk == 20) // 1 s of quiet after the speech
    }

    @Test func speechFromTheFirstChunkCounts() {
        let levels = Array(repeating: loud, count: 8) + Array(repeating: quiet, count: 20)
        #expect(firstDecision(levels)?.decision == .endOfSpeech)
    }

    @Test func aShortBlipIsNotSpeech() {
        var detector = VoiceActivityDetector(silenceSeconds: 1)
        for level in Array(repeating: quiet, count: 4) + [loud] + Array(repeating: quiet, count: 3) {
            #expect(detector.process(rms: level, duration: chunk) == .none)
        }
        #expect(!detector.hasSpeech)
    }
}
