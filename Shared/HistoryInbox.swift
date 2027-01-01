import Foundation

/// Finished dictations waiting to be added to the app's history and totals.
///
/// Recognition runs in the Audio Unit extension, which must not open the app's database, so
/// each result is dropped here as one file and the app imports and deletes them when it runs.
nonisolated enum HistoryInbox {
    struct Entry: Codable, Sendable {
        var sessionID: String
        var text: String
        var rawText: String
        var audioSeconds: Double
        var processingSeconds: Double
        var language: DictationLanguage
        var model: ModelVariant
        var startedAt: Date
    }

    /// Posted after an entry was added, so a running app imports it right away.
    static let notification = "shion.localvoicekeyboard.history"

    private static var folder: URL? { AppGroup.url("Library/HistoryInbox", isDirectory: true) }

    static func add(_ entry: Entry) {
        guard let url = folder?.appendingPathComponent("\(entry.sessionID).json"),
              let data = try? JSONEncoder().encode(entry) else { return }
        do {
            try data.write(to: url, options: .atomic)
            DarwinNotifier.post(notification)
        } catch {
            SystemLog.error("history", L("履歴を受け渡せません"), error: error)
        }
    }

    /// Waiting entries, oldest first, with the file to delete once each is stored.
    static func pending() -> [(entry: Entry, file: URL)] {
        guard let folder,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        else { return [] }
        return files.filter { $0.pathExtension == "json" }.compactMap { file in
            guard let data = try? Data(contentsOf: file),
                  let entry = try? JSONDecoder().decode(Entry.self, from: data) else {
                // An unreadable entry would be retried forever.
                try? FileManager.default.removeItem(at: file)
                return nil
            }
            return (entry, file)
        }.sorted { $0.entry.startedAt < $1.entry.startedAt }
    }
}
