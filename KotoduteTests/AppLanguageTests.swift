import Foundation
import Testing
@testable import LocalVoiceKeyboard

/// Japanese and English: which one is used, and that both are in the built app.
@MainActor
@Suite("App language")
struct AppLanguageTests {
    private func text(_ value: String.LocalizationValue, _ language: String) -> String {
        String(localized: value, bundle: AppLanguage.bundle(for: language), locale: Locale(identifier: "en_US_POSIX"))
    }

    @Test func choiceForTheAppComesFirst() {
        #expect(AppLanguage.resolve(chosen: "en", preferred: "ja") == "en")
        #expect(AppLanguage.resolve(chosen: "ja-JP", preferred: "en") == "ja")
        #expect(AppLanguage.resolve(chosen: nil, preferred: "ja") == "ja")
    }

    @Test func otherLanguagesGetEnglish() {
        #expect(AppLanguage.resolve(chosen: nil, preferred: "fr-FR") == "en")
        #expect(AppLanguage.resolve(chosen: "zh-Hans", preferred: "ja") == "en")
        #expect(AppLanguage.resolve(chosen: nil, preferred: nil) == "en")
        #expect(Bundle.main.developmentLocalization == "en")
        #expect(Bundle.preferredLocalizations(from: ["ja", "en"], forPreferences: ["ja-JP", "en-US"]).first == "ja")
    }

    @Test func bothLanguagesAreInTheApp() {
        #expect(Set(Bundle.main.localizations).isSuperset(of: ["ja", "en"]))
        #expect(AppLanguage.bundle(for: "ja") != .main)
        #expect(AppLanguage.bundle(for: "en") != .main)
        #expect(text("履歴", "ja") == "履歴")
        #expect(text("履歴", "en") == "History")
    }

    /// iOS takes a text the Japanese table lacks from the English one, so the table has to be whole.
    @Test func japaneseTableHoldsEveryText() {
        func keys(_ language: String) -> Set<String> {
            let bundle = AppLanguage.bundle(for: language)
            // Texts with a singular and a plural are in a .stringsdict of their own.
            let tables = ["strings", "stringsdict"].compactMap {
                bundle.url(forResource: "Localizable", withExtension: $0)
            }
            return Set(tables.flatMap { (NSDictionary(contentsOf: $0) as? [String: Any] ?? [:]).keys })
        }
        let (japanese, english) = (keys("ja"), keys("en"))
        #expect(english.count > 300)
        #expect(english.subtracting(japanese).isEmpty)
    }

    @Test func placeholdersAreFilledIn() {
        let (seconds, model) = (decimal(1.25, 2), "Nano")
        #expect(text("録音を終了しました（\(seconds) 秒）", "ja") == "録音を終了しました（1.25 秒）")
        #expect(text("録音を終了しました（\(seconds) 秒）", "en") == "Recording ended (1.25 s)")
        #expect(text("\(model) を削除しますか？", "en") == "Delete Nano?")
        #expect(text("取得中 \(percent(0.42))", "ja") == "取得中 42%")
        #expect(text("取得中 \(percent(0.42))", "en") == "Downloading 42%")
        #expect(text("\(9) 時台", "en") == "9:00–9:59")
        #expect(text("\(1) 日", "en") == "1 day")
        #expect(text("\(1234) 日", "en") == "1234 days")
        #expect(text("\(3) 日", "ja") == "3 日")
    }

    @Test func explanationsBreakAfterEachSentence() {
        #expect(InfoButton.oneSentencePerLine("一つ目。二つ目。") == "一つ目。\n二つ目。")
        #expect(InfoButton.oneSentencePerLine("From 0.2 seconds. Then more.") == "From 0.2 seconds.\nThen more.")
    }

    /// The Audio Unit and the keyboard are separate processes: the reason travels as a code.
    @Test func failureCodesAreStable() {
        #expect(RecognitionFailure.allCases.map(\.rawValue) == ["tooShort", "modelMissing", "modelLoad", "recognition"])
    }
}
