import Foundation

/// Fetches the keyboard's conversion model (`ConversionModel`) once; the keyboard starts using
/// it on its next appearance. Until then, and on unsupported devices, conversion uses the
/// dictionary alone.
enum ConversionModelStore {
    static var needsInstall: Bool {
        ConversionModel.isSupported && ConversionModel.installedURL == nil
    }

    static func ensureInstalled() async {
        guard needsInstall, let destination = ConversionModel.fileURL else { return }
        SystemLog.info("conversion", L("変換モデルの取得を開始"))
        do {
            let (temporary, response) = try await URLSession.shared.download(from: ConversionModel.remoteURL)
            defer { try? FileManager.default.removeItem(at: temporary) }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            let digest = try await Task.detached { try ModelCatalog.sha256(of: temporary) }.value
            guard digest == ConversionModel.sha256 else {
                SystemLog.error("conversion", L("変換モデルを照合できないため使いません"))
                return
            }
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: temporary, to: destination)
            SystemLog.notice("conversion", L("変換モデルを取得しました"))
        } catch {
            SystemLog.error("conversion", L("変換モデルを取得できません"), error: error)
        }
    }
}
