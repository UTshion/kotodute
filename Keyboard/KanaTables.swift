import Foundation

/// Kana conversions used by toggling, ゛゜小 and the katakana candidate.
/// Nonisolated so the candidate forms can be made off the main thread.
nonisolated enum KanaTables {
    /// ゛゜小 cycles, matching the system keyboard.
    private static let modifierCycles: [[String]] = [
        ["か", "が"], ["き", "ぎ"], ["く", "ぐ"], ["け", "げ"], ["こ", "ご"],
        ["さ", "ざ"], ["し", "じ"], ["す", "ず"], ["せ", "ぜ"], ["そ", "ぞ"],
        ["た", "だ"], ["ち", "ぢ"], ["つ", "っ", "づ"], ["て", "で"], ["と", "ど"],
        ["は", "ば", "ぱ"], ["ひ", "び", "ぴ"], ["ふ", "ぶ", "ぷ"], ["へ", "べ", "ぺ"], ["ほ", "ぼ", "ぽ"],
        ["あ", "ぁ"], ["い", "ぃ"], ["う", "ぅ", "ゔ"], ["え", "ぇ"], ["お", "ぉ"],
        ["や", "ゃ"], ["ゆ", "ゅ"], ["よ", "ょ"], ["わ", "ゎ"],
    ]

    private static let modifierMap: [String: String] = {
        var map: [String: String] = [:]
        for cycle in modifierCycles {
            for (index, value) in cycle.enumerated() {
                let next = cycle[(index + 1) % cycle.count]
                map[value] = next
                map[katakana(value)] = katakana(next)
            }
        }
        return map
    }()

    /// Next form for ゛゜小, or `nil` if the character has none. Latin letters swap case.
    static func modified(_ character: String) -> String? {
        if let next = modifierMap[character] { return next }
        guard character.count == 1, let scalar = character.unicodeScalars.first, scalar.isASCII,
              CharacterSet.letters.contains(scalar) else { return nil }
        return character == character.lowercased() ? character.uppercased() : character.lowercased()
    }

    /// Hiragana and katakana sit 0x60 apart (ぁ U+3041…ゖ U+3096, ァ U+30A1…ヶ U+30F6), so
    /// shifting the scalars is enough, and far cheaper than an ICU transform on every key.
    private static let kanaOffset: UInt32 = 0x60

    static func katakana(_ text: String) -> String {
        shifted(text, from: 0x3041...0x3096, by: Int64(kanaOffset))
    }

    static func hiragana(_ text: String) -> String {
        shifted(text, from: 0x30A1...0x30F6, by: -Int64(kanaOffset))
    }

    /// Uses ICU (half-width katakana has no simple mapping), so keep it off the main thread.
    static func halfwidth(_ text: String) -> String {
        text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
    }

    /// The reading's hiragana, katakana and half-width katakana forms, offered as candidates.
    static func candidateForms(of reading: String) -> [String] {
        let katakana = katakana(reading)
        return [hiragana(reading), katakana, halfwidth(katakana)]
    }

    private static func shifted(_ text: String, from range: ClosedRange<UInt32>, by offset: Int64) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if range.contains(scalar.value), let moved = Unicode.Scalar(UInt32(Int64(scalar.value) + offset)) {
                scalars.append(moved)
            } else {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    static func isKana(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy {
            (0x3040...0x30FF).contains($0.value) || $0.value == 0x30FC
        }
    }
}
