import Foundation

/// File and notification protocol between the keyboard (recorder) and the Transcription Audio
/// Unit extension it hosts (recognizer).
///
/// The keyboard extension cannot load the model (it is killed over its memory limit), so:
/// 1. The keyboard creates a session with a fresh ID, appends 16 kHz mono Float32 samples to
///    `Dictation/<id>.f32` while recording, and tells the extension (`TranscriptionAUContract`).
/// 2. The extension transcribes partial audio while recording, and the rest once it finished.
/// 3. The extension writes `Dictation/result-<id>.json`; the keyboard inserts and deletes it.
/// Darwin notifications wake the keyboard immediately; polling is only a fallback.
/// Why the Audio Unit returned no text: the value of `Result.error`. Only the keyboard turns it
/// into words, so the two processes never depend on the wording.
nonisolated enum RecognitionFailure: String, CaseIterable, Sendable {
    case tooShort, modelMissing, modelLoad, recognition
}

nonisolated enum DictationChannel {
    static let sampleRate = 16_000

    enum Phase: String, Codable, Sendable {
        case recording, finished, cancelled
    }

    struct Session: Codable, Equatable, Sendable {
        var id: String
        var phase: Phase
        var startedAt: Date
        var updatedAt: Date
        var language: DictationLanguage
    }

    struct Partial: Codable, Sendable {
        var id: String
        var text: String
        var audioSeconds: Double
    }

    struct Result: Codable, Sendable, Identifiable {
        var id: String
        var text: String
        var error: String?
        var audioSeconds: Double
        var processingSeconds: Double
        var createdAt: Date
    }

    /// Written by the keyboard so the app's dashboard can show the keyboard's state.
    struct KeyboardStatus: Codable, Sendable {
        var updatedAt: Date
        var hasFullAccess: Bool
    }

    enum Notification {
        static let partial = "shion.localvoicekeyboard.partial"
        static let result = "shion.localvoicekeyboard.result"
    }

    // MARK: Paths

    static var directory: URL? { AppGroup.url("Dictation", isDirectory: true) }
    static var sessionURL: URL? { directory?.appendingPathComponent("session.json") }
    static var keyboardStatusURL: URL? { directory?.appendingPathComponent("keyboard-status.json") }
    static func audioURL(_ id: String) -> URL? { directory?.appendingPathComponent("\(id).f32") }
    static func partialURL(_ id: String) -> URL? { directory?.appendingPathComponent("partial-\(id).json") }
    static func resultURL(_ id: String) -> URL? { directory?.appendingPathComponent("result-\(id).json") }

    // MARK: Session

    static func writeSession(_ session: Session) { write(session, to: sessionURL) }
    static func readSession() -> Session? { read(Session.self, from: sessionURL) }

    // MARK: Audio

    static func audioExists(_ id: String) -> Bool {
        guard let url = audioURL(id) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    static func deleteAudio(_ id: String) { remove(audioURL(id)) }

    // MARK: Partial / result

    static func writePartial(_ partial: Partial) { write(partial, to: partialURL(partial.id)) }
    static func readPartial(_ id: String) -> Partial? { read(Partial.self, from: partialURL(id)) }

    static func writeResult(_ result: Result) {
        write(result, to: resultURL(result.id))
        remove(partialURL(result.id))
    }

    static func readResult(_ id: String) -> Result? { read(Result.self, from: resultURL(id)) }
    static func deleteResult(_ id: String) { remove(resultURL(id)) }

    /// Results the keyboard never picked up (it was dismissed while recognition was running).
    static func unclaimedResults(maxAge: TimeInterval) -> [Result] {
        guard let directory,
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
        return names
            .filter { $0.hasPrefix("result-") && $0.hasSuffix(".json") }
            .compactMap { read(Result.self, from: directory.appendingPathComponent($0)) }
            .filter { $0.error == nil && !$0.text.isEmpty && Date().timeIntervalSince($0.createdAt) < maxAge }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// Removes recordings and results older than `maxAge`, except the given session.
    static func purge(olderThan maxAge: TimeInterval, keeping id: String?) {
        guard let directory,
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names where name.hasSuffix(".f32") || name.hasPrefix("result-") || name.hasPrefix("partial-") {
            if let id, name.contains(id) { continue }
            let url = directory.appendingPathComponent(name)
            let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            if let modified, Date().timeIntervalSince(modified) > maxAge {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    // MARK: Status

    static func writeKeyboardStatus(_ status: KeyboardStatus) { write(status, to: keyboardStatusURL) }
    static func readKeyboardStatus() -> KeyboardStatus? { read(KeyboardStatus.self, from: keyboardStatusURL) }

    // MARK: Helpers

    private static func write<T: Encodable>(_ value: T, to url: URL?) {
        guard let url else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private static func read<T: Decodable>(_ type: T.Type, from url: URL?) -> T? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(type, from: data)
    }

    private static func remove(_ url: URL?) {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

/// Appends recorded samples for one session to the shared audio file.
nonisolated final class SharedAudioWriter {
    private let handle: FileHandle?
    private(set) var sampleCount = 0

    init(sessionID: String) {
        if let url = DictationChannel.audioURL(sessionID) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
            handle = try? FileHandle(forWritingTo: url)
        } else {
            handle = nil
        }
    }

    func append(_ samples: [Float]) {
        guard let handle, !samples.isEmpty else { return }
        let data = samples.withUnsafeBufferPointer { Data(buffer: $0) }
        do {
            try handle.write(contentsOf: data)
            sampleCount += samples.count
        } catch {
            SystemLog.error("audio", L("共有フォルダへの音声書き込みに失敗"), error: error)
        }
    }

    func close() {
        try? handle?.synchronize()
        try? handle?.close()
    }
}

/// Reads the samples appended to a session's audio file since the previous read, so the app
/// never re-reads a growing recording from the start.
nonisolated final class SharedAudioReader {
    private let url: URL?
    private var handle: FileHandle?
    private var offset: UInt64 = 0

    init(sessionID: String) {
        url = DictationChannel.audioURL(sessionID)
    }

    deinit {
        try? handle?.close()
    }

    func readNew() -> [Float] {
        if handle == nil, let url {
            handle = try? FileHandle(forReadingFrom: url)
        }
        guard let handle, let end = try? handle.seekToEnd() else { return [] }
        // Only whole samples: the writer may be in the middle of appending one.
        let size = MemoryLayout<Float>.size
        let available = Int(end - offset) / size * size
        guard available > 0 else { return [] }
        do {
            try handle.seek(toOffset: offset)
            guard let data = try handle.read(upToCount: available), data.count >= size else { return [] }
            let count = data.count / size
            offset += UInt64(count * size)
            return [Float](unsafeUninitializedCapacity: count) { buffer, initialized in
                _ = data.copyBytes(to: buffer)
                initialized = count
            }
        } catch {
            return []
        }
    }
}

/// Cross-process notifications through the Darwin notify center.
nonisolated enum DarwinNotifier {
    static func post(_ name: String) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name as CFString), nil, nil, true)
    }
}

/// Observes one Darwin notification; the handler runs on the main actor.
nonisolated final class DarwinObserver: @unchecked Sendable {
    private let name: String
    private let handler: @MainActor @Sendable () -> Void

    init(_ name: String, handler: @escaping @MainActor @Sendable () -> Void) {
        self.name = name
        self.handler = handler
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, _, _, _ in
                guard let observer else { return }
                let target = Unmanaged<DarwinObserver>.fromOpaque(observer).takeUnretainedValue()
                target.fire()
            },
            name as CFString,
            nil,
            .deliverImmediately
        )
    }

    private func fire() {
        let handler = handler
        DispatchQueue.main.async { MainActor.assumeIsolated { handler() } }
    }

    deinit {
        CFNotificationCenterRemoveObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            CFNotificationName(name as CFString),
            nil
        )
    }
}
