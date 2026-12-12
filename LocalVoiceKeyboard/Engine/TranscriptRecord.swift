import Foundation
import SwiftData

/// One finished dictation, kept on device for the history and dashboard (F3).
@Model
final class TranscriptRecord {
    @Attribute(.unique) var sessionID: String
    var createdAt: Date
    /// Text after post-processing; what was inserted.
    var text: String
    /// Recognizer output before post-processing.
    var rawText: String
    var audioSeconds: Double
    var processingSeconds: Double
    var languageCode: String
    var modelCode: String
    var isFavorite: Bool

    init(
        sessionID: String,
        createdAt: Date = .now,
        text: String,
        rawText: String,
        audioSeconds: Double,
        processingSeconds: Double,
        language: DictationLanguage,
        model: ModelVariant
    ) {
        self.sessionID = sessionID
        self.createdAt = createdAt
        self.text = text
        self.rawText = rawText
        self.audioSeconds = audioSeconds
        self.processingSeconds = processingSeconds
        self.languageCode = language.rawValue
        self.modelCode = model.rawValue
        self.isFavorite = false
    }

    var language: DictationLanguage { DictationLanguage(rawValue: languageCode) ?? .japanese }
    var model: ModelVariant { ModelVariant(rawValue: modelCode) ?? .nanoQ8 }

    /// Characters without whitespace, the unit used for Japanese.
    var characterCount: Int { text.filter { !$0.isWhitespace }.count }

    /// Words for space-separated text; for Japanese each character counts.
    var wordCount: Int {
        let words = text.split(whereSeparator: \.isWhitespace)
        let latin = words.filter { $0.allSatisfy { $0.isASCII } }.count
        let cjk = text.filter { !$0.isASCII && !$0.isWhitespace && !$0.isPunctuation }.count
        return latin + cjk
    }

    /// Real-time factor: seconds of audio processed per second of compute.
    var speedFactor: Double { processingSeconds > 0 ? audioSeconds / processingSeconds : 0 }
}
