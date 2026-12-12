import Foundation

/// Measures where the app's disk space goes and trims data that can grow without bound.
///
/// Core ML writes a new Neural Engine cache entry (`com.apple.e5rt.e5bundlecache`, 30–200 MB)
/// every time the model is loaded and never reuses or removes the old ones. One development
/// install grew past 10 GB this way, so the app drops that cache at launch, before loading.
nonisolated enum StorageAudit {
    struct Item: Identifiable, Sendable {
        let id: String
        let title: String
        let bytes: Int64
    }

    /// Above this size the whole cache folder is cleared; the next model load rebuilds it.
    static let cacheLimit: Int64 = 1_500_000_000

    static func measure() -> [Item] {
        let fileManager = FileManager.default
        let models = AppGroup.url("Models", isDirectory: true)
        var items: [Item] = []
        if let models {
            items.append(Item(id: "models", title: "音声モデル", bytes: size(of: models)))
        }
        if let group = AppGroup.container {
            items.append(Item(id: "shared", title: "キーボードとの共有データ",
                              bytes: max(0, size(of: group) - (models.map(size(of:)) ?? 0))))
        }
        if let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first {
            items.append(Item(id: "caches", title: "キャッシュ（Core ML など）", bytes: size(of: caches)))
        }
        items.append(Item(id: "tmp", title: "一時ファイル", bytes: size(of: fileManager.temporaryDirectory)))
        if let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            items.append(Item(id: "support", title: "履歴データベース", bytes: size(of: support)))
        }
        if let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first {
            items.append(Item(id: "documents", title: "書類フォルダ", bytes: size(of: documents)))
        }
        return items
    }

    /// Removes stale temporary files and clears the cache when it exceeds `limit`.
    /// Returns the number of bytes freed.
    @discardableResult
    static func trim(cacheLimit limit: Int64 = cacheLimit) -> Int64 {
        let fileManager = FileManager.default
        var freed: Int64 = 0
        freed += removeContents(of: fileManager.temporaryDirectory, olderThan: 3600)
        if let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first,
           let bundleID = Bundle.main.bundleIdentifier {
            let neuralEngineCache = caches.appendingPathComponent("\(bundleID)/com.apple.e5rt.e5bundlecache")
            freed += removeContents(of: neuralEngineCache, olderThan: 0)
        }
        if let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first,
           size(of: caches) > limit {
            freed += removeContents(of: caches, olderThan: 0)
        }
        return freed
    }

    static func size(of url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        if let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true {
            return Int64(values.totalFileAllocatedSize ?? 0)
        }
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    /// One log line with the breakdown, so growth shows up in the system log.
    static func summary(_ items: [Item]) -> String {
        items.map { "\($0.title) \(ByteCountFormatter.string(fromByteCount: $0.bytes, countStyle: .file))" }
            .joined(separator: "、")
    }

    private static func removeContents(of directory: URL, olderThan age: TimeInterval) -> Int64 {
        let fileManager = FileManager.default
        guard let children = try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return 0 }
        var freed: Int64 = 0
        for child in children {
            let modified = (try? child.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if age > 0, let modified, Date().timeIntervalSince(modified) < age { continue }
            let bytes = size(of: child)
            if (try? fileManager.removeItem(at: child)) != nil {
                freed += bytes
            }
        }
        return freed
    }
}
