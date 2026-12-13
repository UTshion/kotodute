import Foundation

/// The zenz model the keyboard's kana-kanji conversion uses for the neural engine Zenzai.
///
/// zenz-v3.2-small (CC BY-SA 4.0, Miwa-Keita) is the model the azooKey keyboard uses by default.
/// The app downloads it into the app group, where the keyboard reads it with full access.
nonisolated enum ConversionModel {
    static let remoteURL = URL(string: "https://huggingface.co/Miwa-Keita/zenz-v3.2-small-gguf/resolve/main/ggml-model-Q5_K_M.gguf")!
    static let sha256 = "29c223d4c23327b80fd13ebb5ab2555057a46317997d5da391584ffbef0db673"
    static let bytes: Int64 = 73_871_936

    /// Devices below this keep dictionary-only conversion: the keyboard extension's memory
    /// limit is lower there, and the model adds about 150 MB while converting.
    static var isSupported: Bool {
        ProcessInfo.processInfo.physicalMemory >= 4 * 1_024 * 1_024 * 1_024
    }

    static var fileURL: URL? {
        AppGroup.url("ConversionModels/zenz-v3.2-small-Q5_K_M.gguf")
    }

    /// The file is moved in only after its checksum matched, so its size is enough here.
    static var installedURL: URL? {
        guard let url = fileURL,
              let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int64,
              size == bytes else { return nil }
        return url
    }
}
