import Foundation

/// How long a text would have taken to type on the phone, for the "time saved" estimate.
///
/// Japanese is counted by its reading: the kana a flick keyboard needs (東京 → とうきょう, 5),
/// plus one tap per punctuation mark or digit. Latin words are counted in characters with
/// a space each, at the standard 5 characters per word.
///
/// Speeds, from the studies available:
/// - Japanese flick input: 60 kana per minute. Surveys put ordinary users at 50–80 characters
///   per minute, and lab studies of flick users measure 40–60 kana per minute; 60 sits where
///   both overlap. Converting to kanji costs extra taps, which this rate leaves out, so the
///   estimate errs towards less time saved.
/// - English on a phone: 36 words per minute, the mean of 37,370 people in Palin et al.,
///   "How do People Type on Mobile Devices?" (MobileHCI 2019).
nonisolated enum TypingEstimate {
    static let kanaPerMinute = 60.0
    static let englishWordsPerMinute = 36.0
    private static let charactersPerWord = 5.0

    struct Count: Equatable {
        /// Kana, punctuation and digits typed on the kana keyboard.
        var kana = 0
        /// Latin letters typed on the alphabet keyboard, with a space per word.
        var latin = 0
    }

    static func seconds(for text: String) -> Double {
        let count = count(text)
        return Double(count.kana) / kanaPerMinute * 60
            + Double(count.latin) / (englishWordsPerMinute * charactersPerWord) * 60
    }

    static func count(_ text: String) -> Count {
        var result = Count()
        let string = text as NSString
        let range = CFRange(location: 0, length: string.length)
        guard let tokenizer = CFStringTokenizerCreate(
            nil, string as CFString, range, kCFStringTokenizerUnitWord, Locale(identifier: "ja_JP") as CFLocale
        ) else { return result }
        var covered = 0
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let token = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            // Between words: punctuation, one tap each; spaces are part of the word count.
            result.kana += visibleCount(string.substring(with: NSRange(location: covered, length: token.location - covered)))
            covered = token.location + token.length
            let word = string.substring(with: NSRange(location: token.location, length: token.length))
            if word.unicodeScalars.contains(where: isJapanese) {
                let latin = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String
                let reading = latin?.applyingTransform(.latinToHiragana, reverse: false)
                result.kana += reading.map(visibleCount) ?? word.count
            } else if word.unicodeScalars.contains(where: CharacterSet.letters.contains) {
                result.latin += word.count + 1
            } else {
                result.kana += word.count
            }
        }
        result.kana += visibleCount(string.substring(from: covered))
        return result
    }

    private static func visibleCount(_ text: String) -> Int {
        text.filter { !$0.isWhitespace }.count
    }

    private static func isJapanese(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF66...0xFF9F: true
        default: false
        }
    }
}
