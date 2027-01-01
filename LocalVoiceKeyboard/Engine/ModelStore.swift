import Foundation

/// Downloads, verifies and removes model variants in the app group (F6).
@MainActor
@Observable
final class ModelStore {
    enum State: Equatable {
        case checking
        case missing
        case downloading(fraction: Double, file: String)
        case ready
        case failed(String)
    }

    private(set) var states: [ModelVariant: State] = [:]
    private(set) var diskUsage: [ModelVariant: Int64] = [:]

    func state(_ variant: ModelVariant) -> State { states[variant] ?? .checking }
    func isReady(_ variant: ModelVariant) -> Bool { state(variant) == .ready }

    var isDownloading: Bool {
        states.values.contains { if case .downloading = $0 { true } else { false } }
    }

    /// Verifies every variant at launch. Hashing is skipped when the files still have the
    /// sizes and dates recorded at the last successful check.
    func prepare() async {
        for variant in ModelVariant.allCases {
            await importFromDocuments(variant)
            await refresh(variant)
        }
    }

    func refresh(_ variant: ModelVariant) async {
        guard let directory = ModelCatalog.directory(for: variant) else {
            states[variant] = .failed(L("共有フォルダがありません。"))
            return
        }
        if case .downloading = state(variant) { return }
        states[variant] = .checking
        let ok = await Task.detached(priority: .utility) { Self.verify(directory, variant: variant) }.value
        states[variant] = ok ? .ready : .missing
        diskUsage[variant] = await Task.detached(priority: .utility) { Self.size(of: directory) }.value
    }

    func download(_ variant: ModelVariant) async {
        if case .downloading = state(variant) { return }
        guard let directory = ModelCatalog.directory(for: variant) else {
            states[variant] = .failed(L("共有フォルダがありません。"))
            return
        }
        let files = ModelCatalog.files(for: variant)
        let total = Double(ModelCatalog.totalBytes(for: variant))
        var done: Double = 0
        SystemLog.info("model", L("\(variant.title) の取得を開始"))
        do {
            for file in files {
                let fileStart = done
                states[variant] = .downloading(fraction: done / total, file: file.path)
                try await ensure(file, variant: variant, in: directory) { [weak self] fraction in
                    self?.states[variant] = .downloading(
                        fraction: (fileStart + Double(file.bytes) * fraction) / total, file: file.path)
                }
                done += Double(file.bytes)
            }
            Self.recordVerified(directory, variant: variant)
            states[variant] = .ready
            diskUsage[variant] = Self.size(of: directory)
            SystemLog.notice("model", L("\(variant.title) を取得して照合しました"))
        } catch {
            states[variant] = .failed(L("取得に失敗しました。再試行できます。"))
            SystemLog.error("model", L("\(variant.title) の取得に失敗"), error: error)
        }
    }

    func delete(_ variant: ModelVariant) {
        guard let directory = ModelCatalog.directory(for: variant) else { return }
        try? FileManager.default.removeItem(at: directory)
        states[variant] = .missing
        diskUsage[variant] = 0
        SystemLog.notice("model", L("\(variant.title) を削除しました"))
    }

    // MARK: Download

    private func ensure(
        _ file: ModelCatalog.File,
        variant: ModelVariant,
        in directory: URL,
        progress: @escaping @MainActor (Double) -> Void
    ) async throws {
        let destination = directory.appendingPathComponent(file.path)
        let matches = await Task.detached { Self.hashMatches(destination, file.sha256) }.value
        if matches { return }
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)

        // The decoder and vocabulary are identical across variants: copy instead of downloading.
        for other in ModelVariant.allCases where other != variant {
            guard let source = ModelCatalog.directory(for: other)?.appendingPathComponent(file.path) else { continue }
            let reusable = await Task.detached { Self.hashMatches(source, file.sha256) }.value
            if reusable {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.copyItem(at: source, to: destination)
                return
            }
        }

        guard let url = ModelCatalog.remoteURL(for: file, variant: variant) else { throw URLError(.badURL) }
        let temporary = try await Self.download(url, progress: progress)
        let digest = try await Task.detached { try ModelCatalog.sha256(of: temporary) }.value
        guard digest == file.sha256 else {
            try? FileManager.default.removeItem(at: temporary)
            throw URLError(.cannotDecodeRawData, userInfo: [NSLocalizedDescriptionKey: L("SHA-256 不一致: \(file.path)")])
        }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temporary, to: destination)
    }

    /// Downloads to a temporary file while reporting progress.
    private static func download(_ url: URL, progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        let box = DownloadBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                let task = URLSession.shared.downloadTask(with: url) { location, response, error in
                    if let error {
                        continuation.resume(throwing: error)
                        return
                    }
                    guard let location, let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                        continuation.resume(throwing: URLError(.badServerResponse))
                        return
                    }
                    // The system deletes `location` when this handler returns, so move it now.
                    let kept = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    do {
                        try FileManager.default.moveItem(at: location, to: kept)
                        continuation.resume(returning: kept)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
                box.task = task
                box.observation = task.progress.observe(\.fractionCompleted) { item, _ in
                    let fraction = item.fractionCompleted
                    Task { @MainActor in progress(fraction) }
                }
                task.resume()
            }
        } onCancel: {
            box.task?.cancel()
        }
    }

    // MARK: Import (developer convenience: Documents/<variant> copied in through Finder)

    private func importFromDocuments(_ variant: ModelVariant) async {
        guard let directory = ModelCatalog.directory(for: variant),
              let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let source = documents.appendingPathComponent(variant.rawValue, isDirectory: true)
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        let ok = await Task.detached { Self.verify(source, variant: variant, useCache: false) }.value
        guard ok else {
            SystemLog.notice("model", L("書類フォルダの \(variant.rawValue) は照合できないため使いません"))
            return
        }
        states[variant] = .checking
        let error: String? = await Task.detached {
            do {
                try FileManager.default.createDirectory(
                    at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: directory)
                try FileManager.default.moveItem(at: source, to: directory)
                return nil
            } catch {
                return SystemLog.describe(error)
            }
        }.value
        if let error {
            SystemLog.error("model", L("書類フォルダからの移動に失敗: \(error)"))
        } else {
            SystemLog.notice("model", L("書類フォルダから \(variant.rawValue) を移しました"))
        }
    }

    // MARK: Verification

    nonisolated private static func hashMatches(_ url: URL, _ sha256: String) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        return (try? ModelCatalog.sha256(of: url)) == sha256
    }

    nonisolated private static func verify(_ directory: URL, variant: ModelVariant, useCache: Bool = true) -> Bool {
        let files = ModelCatalog.files(for: variant)
        if useCache, let recorded = try? String(contentsOf: markerURL(directory), encoding: .utf8),
           recorded == fingerprint(directory, files: files) {
            return true
        }
        let ok = files.allSatisfy { hashMatches(directory.appendingPathComponent($0.path), $0.sha256) }
        if ok, useCache {
            recordVerified(directory, variant: variant)
        }
        return ok
    }

    nonisolated private static func recordVerified(_ directory: URL, variant: ModelVariant) {
        let print = fingerprint(directory, files: ModelCatalog.files(for: variant))
        try? print.write(to: markerURL(directory), atomically: true, encoding: .utf8)
    }

    nonisolated private static func markerURL(_ directory: URL) -> URL {
        directory.appendingPathComponent(".verified")
    }

    /// Sizes and modification dates of every file; changes whenever a file is replaced.
    nonisolated private static func fingerprint(_ directory: URL, files: [ModelCatalog.File]) -> String {
        files.map { file -> String in
            let url = directory.appendingPathComponent(file.path)
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            let size = attributes?[.size] as? Int ?? -1
            let date = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? -1
            return "\(file.path):\(file.sha256):\(size):\(date)"
        }.joined(separator: "\n")
    }

    nonisolated private static func size(of directory: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            total += Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
        }
        return total
    }
}

/// Holds the running download so cancellation and progress can reach it.
private nonisolated final class DownloadBox: @unchecked Sendable {
    var task: URLSessionDownloadTask?
    var observation: NSKeyValueObservation?
}
