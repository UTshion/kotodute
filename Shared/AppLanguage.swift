import Foundation

/// Which language the app and its extensions are shown in: Japanese or English.
///
/// The app leaves this to iOS: the order of languages in Settings decides, and Settings › Apps ›
/// kotodute › Language sets it by hand. That choice is stored for the app alone, so the app copies
/// it to the app group, where the keyboard and the Audio Unit read it.
///
/// Texts are written in Japanese in the code; the English is in Localizable.xcstrings. The build
/// setting DEVELOPMENT_LANGUAGE is English all the same: iOS falls back to it on a phone that lists
/// neither language.
nonisolated enum AppLanguage {
    private static let key = "chosenLanguage"

    /// Called by the app at launch. iOS restarts the app when its language changes.
    static func shareChoice() {
        AppGroup.defaults.set(chosenForThisApp, forKey: key)
    }

    /// What was chosen for this app alone, by iOS Settings or by a launch argument; nil when it
    /// follows the order of languages of the device.
    private static var chosenForThisApp: String? {
        let defaults = UserDefaults.standard
        let own = defaults.volatileDomain(forName: UserDefaults.argumentDomain)["AppleLanguages"]
            ?? Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0)?["AppleLanguages"] }
        return (own as? [String])?.first
    }

    /// "ja" or "en". Any language other than Japanese gets English.
    static let current: String = {
        let isApp = Bundle.main.bundleURL.pathExtension == "app"
        let chosen = isApp ? nil : AppGroup.defaults.string(forKey: key)
        return resolve(chosen: chosen, preferred: Bundle.main.preferredLocalizations.first)
    }()

    static func resolve(chosen: String?, preferred: String?) -> String {
        let language = Locale.Language(identifier: chosen ?? preferred ?? "en")
        return language.languageCode == .japanese ? "ja" : "en"
    }

    static func bundle(for language: String) -> Bundle {
        Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
    }

    fileprivate nonisolated(unsafe) static let bundle = bundle(for: current)

    /// For dates: the language of the app, with Japanese conventions otherwise left alone.
    static var locale: Locale { Locale(identifier: current == "ja" ? "ja_JP" : "en_US") }
}

/// The text in the language of the app. For the places that need a `String`; SwiftUI's `Text("…")`
/// looks its text up by itself.
nonisolated func L(_ text: String.LocalizationValue) -> String {
    // Numbers as they are: a process ID or a count in the log is not grouped ("1,234").
    String(localized: text, bundle: AppLanguage.bundle, locale: Locale(identifier: "en_US_POSIX"))
}

/// "1.5": a number for a text, with a fixed count of decimals.
nonisolated func decimal(_ value: Double, _ digits: Int) -> String {
    String(format: "%.\(digits)f", value)
}
