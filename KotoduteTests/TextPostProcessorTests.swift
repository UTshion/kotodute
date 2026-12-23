import Foundation
import Testing
@testable import LocalVoiceKeyboard

@MainActor
@Suite("TextPostProcessor")
struct TextPostProcessorTests {
    private func process(
        _ text: String,
        removeFillers: Bool = true,
        keepTrailingPeriod: Bool = true,
        replacements: [ReplacementRule] = []
    ) -> String {
        TextPostProcessor(removeFillers: removeFillers, keepTrailingPeriod: keepTrailingPeriod, replacements: replacements)
            .process(text)
    }

    // MARK: Fillers

    @Test func removesLeadingJapaneseFillers() {
        #expect(process("えー、あの、今日は晴れです。") == "今日は晴れです。")
        #expect(process("えっと、うーん、それで") == "それで")
    }

    @Test func removesFillerAfterPunctuation() {
        #expect(process("そうですね、えーと、明日にします") == "そうですね、明日にします")
    }

    @Test func removesFillerBeforeSentenceEndAndTidiesComma() {
        #expect(process("それでいいと思う、まあ。") == "それでいいと思う。")
    }

    @Test(arguments: ["あの人は来ますか？", "まあまあ美味しい", "なんかいい感じ"])
    func keepsWordsThatOnlyStartLikeFillers(_ text: String) {
        #expect(process(text) == text)
    }

    @Test func keepsFillersWhenRemovalIsOff() {
        #expect(process("えー、今日は", removeFillers: false) == "えー、今日は")
    }

    @Test func removesEnglishFillersAndRecapitalizes() {
        #expect(process("Um, so I think it works.") == "So I think it works.")
        #expect(process("I said uh, hello") == "I said hello")
    }

    // MARK: Dictionary

    @Test func appliesEnabledReplacementsOnly() {
        let rules = [
            ReplacementRule(from: "くろーど", to: "Claude"),
            ReplacementRule(from: "disabled", to: "X", isEnabled: false),
            ReplacementRule(from: "", to: "Y"),
        ]
        #expect(process("くろーどとdisabledを使う", replacements: rules) == "Claudeとdisabledを使う")
    }

    @Test func replacementsIgnoreCase() {
        let rules = [ReplacementRule(from: "github", to: "GitHub")]
        #expect(process("I use GITHUB daily", replacements: rules) == "I use GitHub daily")
    }

    // MARK: Trailing period and whitespace

    @Test func dropsTrailingPeriodsWhenAsked() {
        #expect(process("今日は晴れ。", keepTrailingPeriod: false) == "今日は晴れ")
        #expect(process("Done.", keepTrailingPeriod: false) == "Done")
        #expect(process("一。二。", keepTrailingPeriod: false) == "一。二")
    }

    @Test func keepsTrailingPeriodByDefault() {
        #expect(process("今日は晴れ。") == "今日は晴れ。")
    }

    @Test func trimsSurroundingWhitespace() {
        #expect(process("  こんにちは  \n") == "こんにちは")
    }

    // MARK: Punctuation

    @Test(arguments: [
        ("今日は、、晴れ", "今日は、晴れ"),
        ("、、こんにちは", "こんにちは"),
        ("a  b", "a b"),
        ("今日 は 晴れ", "今日は晴れ"),
        ("hello , world !", "hello, world!"),
        ("東京 Tokyo", "東京 Tokyo"),
    ])
    func tidiesPunctuation(_ input: String, _ expected: String) {
        #expect(TextPostProcessor.tidyPunctuation(input) == expected)
    }
}
