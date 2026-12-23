import Foundation
import Testing
@testable import LocalVoiceKeyboard

@MainActor
@Suite("TranscriptRecord")
struct TranscriptRecordTests {
    private func record(_ text: String, audio: Double = 10, processing: Double = 2) -> TranscriptRecord {
        TranscriptRecord(sessionID: UUID().uuidString, text: text, rawText: text, audioSeconds: audio,
                         processingSeconds: processing, language: .japanese, model: .nanoQ8)
    }

    @Test func countsCharactersWithoutWhitespace() {
        #expect(record("今日は 晴れ").characterCount == 5)
    }

    @Test func countsWords() {
        #expect(record("hello world").wordCount == 2)
        #expect(record("今日は晴れ。").wordCount == 5)
        #expect(record("今日は hello world").wordCount == 5)
    }

    @Test func speedFactor() {
        #expect(record("a", audio: 10, processing: 2).speedFactor == 5)
        #expect(record("a", audio: 10, processing: 0).speedFactor == 0)
    }

    @Test func unknownCodesFallBackToDefaults() {
        let item = record("a")
        item.languageCode = "xx"
        item.modelCode = "xx"
        #expect(item.language == .japanese)
        #expect(item.model == .nanoQ8)
    }
}
