import Foundation
import Testing
@testable import LocalVoiceKeyboard

@MainActor
@Suite("TypingEstimate")
struct TypingEstimateTests {
    @Test func emptyTextTakesNoTime() {
        #expect(TypingEstimate.count("") == TypingEstimate.Count())
        #expect(TypingEstimate.seconds(for: "") == 0)
    }

    @Test func countsKanaOnePerCharacter() {
        #expect(TypingEstimate.count("あいう") == TypingEstimate.Count(kana: 3, latin: 0))
    }

    @Test func countsKanjiByReading() {
        // 東京 is typed as とうきょう: five kana.
        #expect(TypingEstimate.count("東京").kana == 5)
    }

    @Test func countsPunctuationAndDigitsAsOneTapEach() {
        #expect(TypingEstimate.count("、。").kana == 2)
        #expect(TypingEstimate.count("123").kana == 3)
    }

    @Test func countsLatinWordsWithASpaceEach() {
        #expect(TypingEstimate.count("hello world") == TypingEstimate.Count(kana: 0, latin: 12))
    }

    @Test func secondsFollowTheRates() {
        // 60 taps on the kana keyboard at 60 kana per minute.
        let kana = String(repeating: "、", count: 60)
        #expect(abs(TypingEstimate.seconds(for: kana) - 60) < 0.001)
        // "hello" plus a space: 6 characters at 36 words of 5 characters per minute.
        #expect(abs(TypingEstimate.seconds(for: "hello") - 2) < 0.001)
    }
}
