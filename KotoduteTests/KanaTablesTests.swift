import Foundation
import Testing

/// `KanaTables` lives in the keyboard extension; its file is compiled into this target.
@MainActor
@Suite("KanaTables")
struct KanaTablesTests {
    @Test(arguments: [
        ("か", "が"), ("が", "か"),
        ("は", "ば"), ("ば", "ぱ"), ("ぱ", "は"),
        ("つ", "っ"), ("っ", "づ"), ("づ", "つ"),
        ("う", "ぅ"), ("ぅ", "ゔ"), ("ゔ", "う"),
        ("カ", "ガ"), ("ツ", "ッ"),
        ("a", "A"), ("Z", "z"),
    ])
    func modifierCyclesLikeTheSystemKeyboard(_ character: String, _ next: String) {
        #expect(KanaTables.modified(character) == next)
    }

    @Test(arguments: ["ん", "1", "ab", "é", "、"])
    func charactersWithoutAModifiedForm(_ character: String) {
        #expect(KanaTables.modified(character) == nil)
    }

    @Test(arguments: ["か", "は", "つ", "う", "や", "わ", "ホ"])
    func modifierCycleReturnsToTheStart(_ start: String) {
        var current = start
        for _ in 0..<3 {
            guard let next = KanaTables.modified(current) else { break }
            current = next
            if current == start { break }
        }
        #expect(current == start)
    }

    @Test func convertsBetweenHiraganaAndKatakana() {
        #expect(KanaTables.katakana("ひらがな") == "ヒラガナ")
        #expect(KanaTables.katakana("ゖ") == "ヶ")
        #expect(KanaTables.katakana("abcー") == "abcー")
        #expect(KanaTables.hiragana("カタカナー") == "かたかなー")
        #expect(KanaTables.hiragana("ヴ") == "ゔ")
    }

    @Test func halfwidthKeepsVoicedMarks() {
        #expect(KanaTables.halfwidth("ガ") == "ｶﾞ")
    }

    @Test func candidateFormsAreHiraganaKatakanaAndHalfwidth() {
        #expect(KanaTables.candidateForms(of: "かな") == ["かな", "カナ", "ｶﾅ"])
        #expect(KanaTables.candidateForms(of: "カナ") == ["かな", "カナ", "ｶﾅ"])
    }

    @Test func detectsKana() {
        #expect(KanaTables.isKana("ひらがなカタカナー"))
        #expect(!KanaTables.isKana(""))
        #expect(!KanaTables.isKana("漢字"))
        #expect(!KanaTables.isKana("abc"))
    }
}
