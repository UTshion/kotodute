import Foundation

/// Cleans recognizer output (F4).
///
/// Cohere Transcribe 2.0's `<|clean|>` mode already drops most fillers and repetitions.
/// This pass only complements it: it removes fillers that survive as standalone phrases,
/// tidies the punctuation that removal leaves behind, and applies the user's dictionary.
nonisolated struct TextPostProcessor: Sendable {
    var removeFillers: Bool
    var keepTrailingPeriod: Bool
    var replacements: [ReplacementRule]

    static func fromSettings() -> TextPostProcessor {
        TextPostProcessor(
            removeFillers: DictationSettings.extraFillerRemoval,
            keepTrailingPeriod: DictationSettings.keepTrailingPeriod,
            replacements: DictationSettings.replacements
        )
    }

    func process(_ input: String) -> String {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if removeFillers {
            text = Self.stripFillers(text)
        }
        text = applyReplacements(text)
        text = Self.tidyPunctuation(text)
        // Removing a leading English filler ("Um, so…") must not leave a lowercase start.
        if let original = input.trimmingCharacters(in: .whitespaces).first, original.isUppercase,
           let first = text.first, first.isASCII, first.isLowercase {
            text = first.uppercased() + text.dropFirst()
        }
        if !keepTrailingPeriod {
            while let last = text.last, "。.".contains(last) {
                text.removeLast()
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Fillers

    /// Japanese fillers that are only removed when they stand alone: at the start of the
    /// text or after punctuation, and followed by punctuation, a space or the end.
    /// Words such as 「あの人」 or 「まあまあ」 are therefore left untouched.
    private static let japaneseFillers = [
        "えーっと", "えーと", "えっと", "えー+", "ええと", "あのー+", "あの", "そのー+",
        "うーん", "うーむ", "んー+", "まあ", "まぁ", "なんか", "ええ+っと",
    ]

    private static let englishFillers = ["um+", "uh+", "erm+", "hmm+", "uh-huh"]

    private static let japanesePattern: NSRegularExpression = {
        let alternatives = japaneseFillers.joined(separator: "|")
        // Start of text or after 。、！？ or whitespace; then the filler; then 、 or space,
        // or 。 / end of text (in which case the sentence punctuation is kept).
        let pattern = "(^|(?<=[。、！？!?\\s]))(?:\(alternatives))(?:[、,]\\s*|\\s+|(?=[。！？!?]|$))"
        return try! NSRegularExpression(pattern: pattern)
    }()

    private static let englishPattern: NSRegularExpression = {
        let alternatives = englishFillers.joined(separator: "|")
        return try! NSRegularExpression(pattern: "\\b(?:\(alternatives))\\b[,]?\\s*", options: [.caseInsensitive])
    }()

    static func stripFillers(_ text: String) -> String {
        var result = text
        // Repeat so that 「えー、あの、」 loses both fillers.
        for _ in 0..<3 {
            let range = NSRange(result.startIndex..., in: result)
            let next = japanesePattern.stringByReplacingMatches(in: result, range: range, withTemplate: "")
            let englishRange = NSRange(next.startIndex..., in: next)
            let cleaned = englishPattern.stringByReplacingMatches(in: next, range: englishRange, withTemplate: "")
            if cleaned == result { break }
            result = cleaned
        }
        return result
    }

    // MARK: Dictionary

    private func applyReplacements(_ text: String) -> String {
        replacements
            .filter { $0.isEnabled && !$0.from.isEmpty }
            .reduce(text) { partial, rule in
                partial.replacingOccurrences(of: rule.from, with: rule.to, options: [.caseInsensitive])
            }
    }

    // MARK: Punctuation

    static func tidyPunctuation(_ text: String) -> String {
        var result = text
        let rules: [(String, String)] = [
            ("、{2,}", "、"),
            ("、(?=[。！？!?])", ""),
            ("^[、,\\s]+", ""),
            ("[ \\t]{2,}", " "),
            ("(?<=[\\p{Han}\\p{Hiragana}\\p{Katakana}ー、。]) (?=[\\p{Han}\\p{Hiragana}\\p{Katakana}ー、。])", ""),
            ("\\s+(?=[,.!?])", ""),
        ]
        for (pattern, template) in rules {
            result = result.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return result
    }
}
