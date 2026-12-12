import Combine
import Foundation

@MainActor
final class ModelDownloader: ObservableObject {
    @Published private(set) var status = "モデルを確認しています。"
    @Published private(set) var progress = ""
    @Published private(set) var isRunning = false
    @Published private(set) var isReady = false

    func prepare() async {
        if ProcessInfo.processInfo.arguments.contains("-CorruptModelVocab") {
            corruptVocabForRetryCheck()
        }
        if await importDocumentsIfPresent() {
            return
        }
        await refreshReadiness()
    }

    func download() async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        guard let directory = ModelCatalog.directory else {
            status = "共有フォルダがありません。"
            return
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for (index, file) in ModelCatalog.files.enumerated() {
                progress = "\(index + 1) / \(ModelCatalog.files.count)"
                status = "取得中 \(file.path)"
                try await ensure(file, in: directory)
            }
            isReady = true
            status = "モデルを確認しました。\(ModelCatalog.revision.prefix(8))"
            progress = ""
        } catch {
            isReady = false
            status = "取得に失敗しました。再試行できます。"
            progress = error.localizedDescription
        }
    }

    private func refreshReadiness() async {
        guard let directory = ModelCatalog.directory else {
            status = "共有フォルダがありません。"
            return
        }
        isReady = await Task.detached { self.hashesMatch(directory) }.value
        status = isReady
            ? "モデルを確認しました。\(ModelCatalog.revision.prefix(8))"
            : "モデルはまだありません。"
    }

    private func importDocumentsIfPresent() async -> Bool {
        guard let directory = ModelCatalog.directory,
              let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return false
        }
        let ready = await Task.detached { self.hashesMatch(directory) }.value
        if ready {
            isReady = true
            status = "モデルを確認しました。\(ModelCatalog.revision.prefix(8))"
            let source = documents.appendingPathComponent("q8", isDirectory: true)
            await Task.detached {
                if FileManager.default.fileExists(atPath: source.path) {
                    try? FileManager.default.removeItem(at: source)
                }
            }.value
            return true
        }
        let source = documents.appendingPathComponent("q8", isDirectory: true)
        guard FileManager.default.fileExists(atPath: source.appendingPathComponent("vocab.json").path) else {
            return false
        }
        guard await Task.detached(operation: { self.hashesMatch(source) }).value else {
            return false
        }
        status = "書類フォルダから移しています。"
        let parent = directory.deletingLastPathComponent()
        let copyError: String? = await Task.detached {
            do {
                try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: directory.path) {
                    try FileManager.default.removeItem(at: directory)
                }
                do {
                    try FileManager.default.moveItem(at: source, to: directory)
                } catch {
                    try FileManager.default.copyItem(at: source, to: directory)
                }
                return nil
            } catch {
                return error.localizedDescription
            }
        }.value
        if let copyError {
            status = "モデルの移動に失敗しました。"
            progress = copyError
            return true
        }
        await refreshReadiness()
        return true
    }

    private func corruptVocabForRetryCheck() {
        let locations = [
            ModelCatalog.directory?.appendingPathComponent("vocab.json"),
            FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
                .appendingPathComponent("q8/vocab.json"),
        ]
        for case let url? in locations {
            guard FileManager.default.fileExists(atPath: url.path),
                  var data = try? Data(contentsOf: url),
                  data.last != UInt8(ascii: "X") else { continue }
            data.append(UInt8(ascii: "X"))
            try? data.write(to: url)
        }
    }

    nonisolated private func hashesMatch(_ directory: URL) -> Bool {
        ModelCatalog.files.allSatisfy { file in
            let url = directory.appendingPathComponent(file.path)
            guard FileManager.default.fileExists(atPath: url.path) else { return false }
            return (try? ModelCatalog.sha256(of: url)) == file.sha256
        }
    }

    private func ensure(_ file: (path: String, sha256: String), in directory: URL) async throws {
        let destination = directory.appendingPathComponent(file.path)
        if FileManager.default.fileExists(atPath: destination.path),
           try ModelCatalog.sha256(of: destination) == file.sha256 {
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-FailModelDownload") {
            throw URLError(.cannotConnectToHost)
        }
        let remote = "https://huggingface.co/\(ModelCatalog.source)/resolve/\(ModelCatalog.revision)/q8/\(file.path)"
        guard let url = URL(string: remote) else {
            throw URLError(.badURL)
        }
        let (temporary, response) = try await URLSession.shared.download(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let digest = try ModelCatalog.sha256(of: temporary)
        guard digest == file.sha256 else {
            try? FileManager.default.removeItem(at: temporary)
            throw URLError(.cannotDecodeRawData)
        }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: temporary, to: destination)
    }
}
