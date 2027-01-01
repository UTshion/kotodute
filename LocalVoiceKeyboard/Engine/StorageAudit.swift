import Foundation

/// Measures where the app's disk space goes and trims data that can grow without bound.
///
/// Core ML keeps the compiled Neural Engine program in `com.apple.e5rt.e5bundlecache`
/// (about 34 MB). Measured on iPhone 16: a load that has to compile takes ~20 s and writes
/// ~560 MB from this process (plus more from system daemons); a load that finds the cache
/// takes 0.2 s and writes nothing. The cache is therefore never cleared wholesale. Only a
/// reinstall makes the old entry stale, so entries other than the newest are removed once the
/// folder passes a limit.
nonisolated enum StorageAudit {
    struct Item: Identifiable, Sendable {
        let id: String
        let title: String
        let bytes: Int64
    }

    /// Above this size, Neural Engine cache entries other than the newest are removed.
    static let neuralEngineCacheLimit: Int64 = 600_000_000

    static var neuralEngineCache: URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
              let bundleID = Bundle.main.bundleIdentifier else { return nil }
        return caches.appendingPathComponent("\(bundleID)/com.apple.e5rt.e5bundlecache")
    }

    static func neuralEngineCacheBytes() -> Int64 {
        neuralEngineCache.map(size(of:)) ?? 0
    }

    static func measure() -> [Item] {
        let fileManager = FileManager.default
        let models = AppGroup.url("Models", isDirectory: true)
        var items: [Item] = []
        if let models {
            items.append(Item(id: "models", title: L("音声モデル"), bytes: size(of: models)))
        }
        if let group = AppGroup.container {
            items.append(Item(id: "shared", title: L("キーボードとの共有データ"),
                              bytes: max(0, size(of: group) - (models.map(size(of:)) ?? 0))))
        }
        if let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first {
            items.append(Item(id: "caches", title: L("キャッシュ（Core ML など）"), bytes: size(of: caches)))
        }
        items.append(Item(id: "tmp", title: L("一時ファイル"), bytes: size(of: fileManager.temporaryDirectory)))
        if let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            items.append(Item(id: "support", title: L("履歴データベース"), bytes: size(of: support)))
        }
        if let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first {
            items.append(Item(id: "documents", title: L("書類フォルダ"), bytes: size(of: documents)))
        }
        return items
    }

    /// Removes temporary files older than `temporaryAge` and stale Neural Engine cache entries.
    /// Returns the number of bytes freed. Never removes the cache entry in use.
    @discardableResult
    static func trim(temporaryAge: TimeInterval = 3600, pruneAlways: Bool = false) -> Int64 {
        removeContents(of: FileManager.default.temporaryDirectory, olderThan: temporaryAge)
            + pruneNeuralEngineCache(force: pruneAlways)
    }

    /// Keeps the most recently written entry (`<OS build>/<hash>`) and removes the rest, but only
    /// when the cache has grown past `neuralEngineCacheLimit`.
    private static func pruneNeuralEngineCache(force: Bool = false) -> Int64 {
        guard let root = neuralEngineCache, force || size(of: root) > neuralEngineCacheLimit else { return 0 }
        let fileManager = FileManager.default
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        let builds = (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        let entries = builds.flatMap {
            (try? fileManager.contentsOfDirectory(at: $0, includingPropertiesForKeys: Array(keys))) ?? []
        }
        func modified(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: keys))?.contentModificationDate ?? .distantPast
        }
        let newest = entries.max { modified($0) < modified($1) }
        var freed: Int64 = 0
        for entry in entries where entry != newest {
            let bytes = size(of: entry)
            if (try? fileManager.removeItem(at: entry)) != nil {
                freed += bytes
            }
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
