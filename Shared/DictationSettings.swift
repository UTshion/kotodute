import Foundation

/// Recognition language sent to Cohere Transcribe 2.0.
nonisolated enum DictationLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case japanese = "ja"
    case english = "en"
    case automatic = "auto"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .japanese: L("日本語")
        case .english: L("英語")
        case .automatic: L("自動判定")
        }
    }

    var shortTitle: String {
        switch self {
        case .japanese: L("日本語")
        case .english: "EN"
        case .automatic: L("自動")
        }
    }
}

/// Which Core ML export of Cohere Transcribe 2.0 Nano to run.
nonisolated enum ModelVariant: String, CaseIterable, Codable, Sendable, Identifiable {
    case nanoQ8 = "q8"
    case nanoF16 = "f16"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .nanoQ8: L("Nano 標準（INT8）")
        case .nanoF16: L("Nano 高精度（FP16）")
        }
    }

    var summary: String {
        switch self {
        case .nanoQ8: L("約 505 MB。速く、メモリが少なくて済みます。")
        case .nanoF16: L("約 885 MB。エンコーダを量子化しない版です。精度はわずかに上がり、メモリと読み込み時間が増えます。")
        }
    }
}

/// One user-defined replacement applied after recognition (F4).
nonisolated struct ReplacementRule: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var from: String
    var to: String
    var isEnabled = true
}

/// Settings shared by the app and the keyboard through the app group defaults.
nonisolated enum DictationSettings {
    enum Key {
        static let language = "settings.language"
        static let model = "settings.model"
        static let cleanTranscript = "settings.cleanTranscript"
        static let extraFillerRemoval = "settings.extraFillerRemoval"
        static let keepTrailingPeriod = "settings.keepTrailingPeriod"
        static let replacements = "settings.replacements"
        static let autoStop = "settings.autoStop"
        static let autoStopSilence = "settings.autoStopSilence"
        static let livePreview = "settings.livePreview"
        static let flickOnly = "settings.flickOnly"
        static let keyHaptics = "settings.keyHaptics"
        static let keySounds = "settings.keySounds"
        static let markedText = "settings.markedText"
    }

    private static var defaults: UserDefaults { AppGroup.defaults }

    static var language: DictationLanguage {
        get { DictationLanguage(rawValue: defaults.string(forKey: Key.language) ?? "") ?? .japanese }
        set { defaults.set(newValue.rawValue, forKey: Key.language) }
    }

    static var model: ModelVariant {
        get { ModelVariant(rawValue: defaults.string(forKey: Key.model) ?? "") ?? .nanoQ8 }
        set { defaults.set(newValue.rawValue, forKey: Key.model) }
    }

    /// Uses the model's own `<|clean|>` mode, which drops fillers and repetitions.
    static var cleanTranscript: Bool {
        get { bool(Key.cleanTranscript, default: true) }
        set { defaults.set(newValue, forKey: Key.cleanTranscript) }
    }

    /// Removes fillers that the clean mode leaves behind.
    static var extraFillerRemoval: Bool {
        get { bool(Key.extraFillerRemoval, default: true) }
        set { defaults.set(newValue, forKey: Key.extraFillerRemoval) }
    }

    static var keepTrailingPeriod: Bool {
        get { bool(Key.keepTrailingPeriod, default: true) }
        set { defaults.set(newValue, forKey: Key.keepTrailingPeriod) }
    }

    static var replacements: [ReplacementRule] {
        get {
            guard let data = defaults.data(forKey: Key.replacements) else { return [] }
            return (try? JSONDecoder().decode([ReplacementRule].self, from: data)) ?? []
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.replacements) }
    }

    /// Stops recording automatically after a pause (F1).
    static var autoStop: Bool {
        get { bool(Key.autoStop, default: true) }
        set { defaults.set(newValue, forKey: Key.autoStop) }
    }

    /// Seconds of silence after speech that end a recording.
    static var autoStopSilence: Double {
        get {
            let value = defaults.double(forKey: Key.autoStopSilence)
            return value > 0 ? value : 2.0
        }
        set { defaults.set(newValue, forKey: Key.autoStopSilence) }
    }

    /// Shows recognition results while still recording (F7).
    static var livePreview: Bool {
        get { bool(Key.livePreview, default: true) }
        set { defaults.set(newValue, forKey: Key.livePreview) }
    }

    /// Mirrors the system "Flick Only" option: repeated taps don't cycle characters.
    static var flickOnly: Bool {
        get { bool(Key.flickOnly, default: false) }
        set { defaults.set(newValue, forKey: Key.flickOnly) }
    }

    static var keyHaptics: Bool {
        get { bool(Key.keyHaptics, default: true) }
        set { defaults.set(newValue, forKey: Key.keyHaptics) }
    }

    /// Plays the system keyboard's key sounds (muted by the Ring/Silent switch).
    static var keySounds: Bool {
        get { bool(Key.keySounds, default: true) }
        set { defaults.set(newValue, forKey: Key.keySounds) }
    }

    /// Typed kana stays underlined (marked) until confirmed, like the system keyboard.
    static var markedText: Bool {
        get { bool(Key.markedText, default: true) }
        set { defaults.set(newValue, forKey: Key.markedText) }
    }

    private static func bool(_ key: String, default value: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? value : defaults.bool(forKey: key)
    }
}
