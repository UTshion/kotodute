import UIKit

/// The three boards of the system Japanese Kana 10-key keyboard.
enum KeyboardMode: Equatable {
    case kana, alphabet, number

    /// Mode reached with the mode key, and that key's label (it names the *next* mode).
    var next: KeyboardMode {
        switch self {
        case .kana: .alphabet
        case .alphabet: .number
        case .number: .kana
        }
    }

    var modeKeyTitle: String {
        switch self {
        case .kana: "ABC"
        case .alphabet: "☆123"
        case .number: "あいう"
        }
    }
}

/// What a key does.
enum KeyKind: Equatable {
    /// A 10-key character key. `flicks` holds center, left, up, right, down (empty = none);
    /// `cycle` is the tap-toggle sequence.
    case character(id: String, label: String, flicks: [String], cycle: [String])
    case modifier            // ゛゜小 / a/A
    case advance             // →
    case undo                // ↺
    case mode                // ABC / ☆123 / あいう
    case microphone
    case globe
    case delete
    case space
    case returnKey
}

struct KeySpec: Equatable {
    let kind: KeyKind
    /// Grid position: column 0...4, row 0...3, and how many rows it spans.
    let column: Int
    let row: Int
    var rowSpan = 1

    var isCharacter: Bool {
        if case .character = kind { true } else { false }
    }

    /// As on the system keyboard: characters (゛゜小 included) click, delete has its own sound,
    /// and the other function keys play the modifier sound.
    var sound: KeySound {
        switch kind {
        case .character, .modifier: .character
        case .delete: .delete
        default: .modifier
        }
    }
}

enum KeyboardLayout {
    /// Native kana grid. Directions: center, left, up, right, down.
    private static let kana: [(String, [String], [String])] = [
        ("あ", ["あ", "い", "う", "え", "お"], ["あ", "い", "う", "え", "お", "ぁ", "ぃ", "ぅ", "ぇ", "ぉ"]),
        ("か", ["か", "き", "く", "け", "こ"], ["か", "き", "く", "け", "こ"]),
        ("さ", ["さ", "し", "す", "せ", "そ"], ["さ", "し", "す", "せ", "そ"]),
        ("た", ["た", "ち", "つ", "て", "と"], ["た", "ち", "つ", "て", "と", "っ"]),
        ("な", ["な", "に", "ぬ", "ね", "の"], ["な", "に", "ぬ", "ね", "の"]),
        ("は", ["は", "ひ", "ふ", "へ", "ほ"], ["は", "ひ", "ふ", "へ", "ほ"]),
        ("ま", ["ま", "み", "む", "め", "も"], ["ま", "み", "む", "め", "も"]),
        ("や", ["や", "「", "ゆ", "」", "よ"], ["や", "ゆ", "よ", "ゃ", "ゅ", "ょ"]),
        ("ら", ["ら", "り", "る", "れ", "ろ"], ["ら", "り", "る", "れ", "ろ"]),
        ("わ", ["わ", "を", "ん", "ー", "〜"], ["わ", "を", "ん", "ゎ", "ー"]),
        ("、。?!", ["、", "。", "？", "！", ""], ["、", "。", "？", "！", "…"]),
    ]

    private static let alphabet: [(String, [String], [String])] = [
        ("@#/&_", ["@", "#", "/", "&", "_"], ["@", "#", "/", "&", "_"]),
        ("ABC", ["a", "b", "c", "", ""], ["a", "b", "c", "A", "B", "C"]),
        ("DEF", ["d", "e", "f", "", ""], ["d", "e", "f", "D", "E", "F"]),
        ("GHI", ["g", "h", "i", "", ""], ["g", "h", "i", "G", "H", "I"]),
        ("JKL", ["j", "k", "l", "", ""], ["j", "k", "l", "J", "K", "L"]),
        ("MNO", ["m", "n", "o", "", ""], ["m", "n", "o", "M", "N", "O"]),
        ("PQRS", ["p", "q", "r", "s", ""], ["p", "q", "r", "s", "P", "Q", "R", "S"]),
        ("TUV", ["t", "u", "v", "", ""], ["t", "u", "v", "T", "U", "V"]),
        ("WXYZ", ["w", "x", "y", "z", ""], ["w", "x", "y", "z", "W", "X", "Y", "Z"]),
        ("'\"()", ["'", "\"", "(", ")", ""], ["'", "\"", "(", ")"]),
        (".,?!", [".", ",", "?", "!", ""], [".", ",", "?", "!"]),
    ]

    private static let number: [(String, [String], [String])] = [
        ("1", ["1", "☆", "♪", "→", ""], ["1", "☆", "♪", "→"]),
        ("2", ["2", "¥", "$", "€", ""], ["2", "¥", "$", "€"]),
        ("3", ["3", "%", "°", "#", ""], ["3", "%", "°", "#"]),
        ("4", ["4", "○", "*", "・", ""], ["4", "○", "*", "・"]),
        ("5", ["5", "+", "×", "÷", ""], ["5", "+", "×", "÷"]),
        ("6", ["6", "<", "=", ">", ""], ["6", "<", "=", ">"]),
        ("7", ["7", "「", "」", ":", ""], ["7", "「", "」", ":"]),
        ("8", ["8", "〒", "々", "〆", ""], ["8", "〒", "々", "〆"]),
        ("9", ["9", "^", "|", "\\", ""], ["9", "^", "|", "\\"]),
        ("()[]", ["(", ")", "[", "]", ""], ["(", ")", "[", "]"]),
        ("0", ["0", "〜", "…", "", ""], ["0", "〜", "…"]),
        (".,-/", [".", ",", "-", "/", ""], [".", ",", "-", "/"]),
    ]

    /// Sub-labels shown under number keys, as on the system keyboard.
    static func subtitle(for label: String, mode: KeyboardMode) -> String? {
        guard mode == .number, let entry = number.first(where: { $0.0 == label }) else { return nil }
        let extras = entry.1.dropFirst().filter { !$0.isEmpty }
        return extras.isEmpty ? nil : extras.joined()
    }

    static func keys(for mode: KeyboardMode, showsGlobe: Bool) -> [KeySpec] {
        var specs: [KeySpec] = [
            KeySpec(kind: .advance, column: 0, row: 0),
            KeySpec(kind: .undo, column: 0, row: 1),
            KeySpec(kind: .mode, column: 0, row: 2),
            KeySpec(kind: showsGlobe ? .globe : .microphone, column: 0, row: 3),
            KeySpec(kind: .delete, column: 4, row: 0),
            KeySpec(kind: .space, column: 4, row: 1),
            KeySpec(kind: .returnKey, column: 4, row: 2, rowSpan: 2),
        ]
        let entries: [(String, [String], [String])]
        switch mode {
        case .kana: entries = kana
        case .alphabet: entries = alphabet
        case .number: entries = number
        }
        // Center grid: three rows of three, then the bottom row.
        for (index, entry) in entries.prefix(9).enumerated() {
            specs.append(KeySpec(kind: character(entry, mode), column: 1 + index % 3, row: index / 3))
        }
        let rest = Array(entries.dropFirst(9))
        switch mode {
        case .kana, .alphabet:
            specs.append(KeySpec(kind: .modifier, column: 1, row: 3))
            specs.append(KeySpec(kind: character(rest[0], mode), column: 2, row: 3))
            specs.append(KeySpec(kind: character(rest[1], mode), column: 3, row: 3))
        case .number:
            for (offset, entry) in rest.enumerated() {
                specs.append(KeySpec(kind: character(entry, mode), column: 1 + offset, row: 3))
            }
        }
        if showsGlobe {
            // Without room for both, the microphone lives in the candidate bar.
            specs.removeAll { $0.kind == .microphone }
        }
        return specs
    }

    private static func character(_ entry: (String, [String], [String]), _ mode: KeyboardMode) -> KeyKind {
        .character(id: "\(mode)-\(entry.0)", label: entry.0, flicks: entry.1, cycle: entry.2)
    }
}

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
