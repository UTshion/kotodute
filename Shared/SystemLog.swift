import Foundation
import os

/// Persistent, cross-process error and event log.
///
/// Both the app and the keyboard append JSON lines to one file in the app group, so a
/// failure in the keyboard can be read later from the app. Each write is a single
/// `O_APPEND` write, which the kernel keeps atomic for these small records.
nonisolated enum SystemLog {
    enum Level: String, Codable, CaseIterable, Comparable, Sendable {
        case debug, info, notice, error, fault

        private var rank: Int {
            switch self {
            case .debug: 0
            case .info: 1
            case .notice: 2
            case .error: 3
            case .fault: 4
            }
        }

        static func < (lhs: Level, rhs: Level) -> Bool { lhs.rank < rhs.rank }

        var osLogType: OSLogType {
            switch self {
            case .debug: .debug
            case .info: .info
            case .notice: .default
            case .error: .error
            case .fault: .fault
            }
        }
    }

    enum Source: String, Codable, Sendable {
        case app, keyboard, audioUnit
    }

    struct Entry: Codable, Identifiable, Sendable, Hashable {
        var id: String { "\(date.timeIntervalSince1970)-\(category)-\(message.hashValue)" }
        let date: Date
        let level: Level
        let source: Source
        let category: String
        let message: String

        enum CodingKeys: String, CodingKey {
            case date = "t", level = "l", source = "s", category = "c", message = "m"
        }
    }

    /// Set once at process start by the app or the keyboard.
    nonisolated(unsafe) static var source: Source = .app

    private static let maxBytes = 512 * 1024
    private static let subsystem = "shion.localvoicekeyboard"
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }()

    private static var fileURL: URL? { AppGroup.url("Library/Logs/system.jsonl") }
    private static var rotatedURL: URL? { AppGroup.url("Library/Logs/system.1.jsonl") }

    static func debug(_ category: String, _ message: String) { write(.debug, category, message) }
    static func info(_ category: String, _ message: String) { write(.info, category, message) }
    static func notice(_ category: String, _ message: String) { write(.notice, category, message) }
    static func error(_ category: String, _ message: String) { write(.error, category, message) }
    static func fault(_ category: String, _ message: String) { write(.fault, category, message) }

    /// Logs an `Error` with its full domain/code chain.
    static func error(_ category: String, _ message: String, error: Error) {
        write(.error, category, "\(message): \(describe(error))")
    }

    static func write(_ level: Level, _ category: String, _ message: String) {
        Logger(subsystem: subsystem, category: category)
            .log(level: level.osLogType, "\(message, privacy: .public)")
        guard let url = fileURL else { return }
        let entry = Entry(date: Date(), level: level, source: source, category: category, message: message)
        guard var data = try? encoder.encode(entry) else { return }
        data.append(0x0A)
        rotateIfNeeded(url)
        let descriptor = open(url.path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        _ = data.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
    }

    /// Reads entries, newest first.
    static func entries(limit: Int = 2_000) -> [Entry] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        var result: [Entry] = []
        for url in [rotatedURL, fileURL].compactMap({ $0 }) {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") {
                if let entry = try? decoder.decode(Entry.self, from: Data(line.utf8)) {
                    result.append(entry)
                }
            }
        }
        return Array(result.reversed().prefix(limit))
    }

    /// Changes whenever either log file is written; lets a viewer skip re-reading an unchanged log.
    static func revision() -> [Int] {
        [rotatedURL, fileURL].compactMap { $0 }.flatMap { url -> [Int] in
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            let size = attributes?[.size] as? Int ?? -1
            let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? -1
            return [size, Int(modified * 1000)]
        }
    }

    static func clear() {
        for url in [fileURL, rotatedURL].compactMap({ $0 }) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Plain-text export for sharing.
    static func exportText(_ newestFirst: [Entry]? = nil) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return (newestFirst ?? entries(limit: .max)).reversed().map {
            "\(formatter.string(from: $0.date)) [\($0.level.rawValue.uppercased())] \($0.source.rawValue)/\($0.category): \($0.message)"
        }.joined(separator: "\n")
    }

    private static func rotateIfNeeded(_ url: URL) {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int,
              size > maxBytes, let rotated = rotatedURL else { return }
        try? FileManager.default.removeItem(at: rotated)
        try? FileManager.default.moveItem(at: url, to: rotated)
    }

    /// Flattens an error and its underlying errors into one line.
    static func describe(_ error: Error) -> String {
        var parts: [String] = []
        var current: NSError? = error as NSError
        var depth = 0
        while let item = current, depth < 4 {
            var part = "\(item.domain) \(item.code)"
            let fourCC = fourCharacterCode(item.code)
            if !fourCC.isEmpty { part += " '\(fourCC)'" }
            if let description = item.userInfo[NSLocalizedDescriptionKey] as? String {
                part += " \(description)"
            }
            parts.append(part)
            current = item.userInfo[NSUnderlyingErrorKey] as? NSError
            depth += 1
        }
        return parts.joined(separator: " ← ")
    }

    private static func fourCharacterCode(_ code: Int) -> String {
        let value = UInt32(bitPattern: Int32(truncatingIfNeeded: code))
        let bytes = [UInt8(value >> 24 & 0xff), UInt8(value >> 16 & 0xff), UInt8(value >> 8 & 0xff), UInt8(value & 0xff)]
        guard bytes.allSatisfy({ $0 >= 32 && $0 < 127 }) else { return "" }
        return String(bytes: bytes, encoding: .ascii) ?? ""
    }
}
