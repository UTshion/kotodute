import Foundation
import SwiftData

/// Running totals for one calendar day: what the dashboard is built from.
///
/// Kept apart from `TranscriptRecord` so deleting history never changes the totals, and holds
/// no text, only counts. One row per day with dictation, roughly 200 bytes each.
@Model
final class UsageDay {
    /// Start of the local day.
    @Attribute(.unique) var day: Date
    var sessions: Int = 0
    /// Characters without whitespace.
    var characters: Int = 0
    var audioSeconds: Double = 0
    /// How long the day's text would have taken to type (`TypingEstimate`).
    var typingSeconds: Double = 0
    /// Typing time minus speaking time, per dictation and summed over the day.
    var savedSeconds: Double = 0
    /// Sessions with a measured wait, and that wait summed: the time from stopping to the text.
    var timedSessions: Int = 0
    var waitSeconds: Double = 0
    var longestWaitSeconds: Double = 0
    var longestAudioSeconds: Double = 0
    /// Sessions started in each hour of the day, 0–23.
    var hourlySessions: [Int] = Array(repeating: 0, count: 24)

    init(day: Date) {
        self.day = day
    }
}

/// Writes `UsageDay` totals. Each dictation is added once, when its history record is saved.
enum UsageLedger {
    struct Entry {
        let date: Date
        let text: String
        let language: DictationLanguage
        let audioSeconds: Double
        let waitSeconds: Double
    }

    static func record(_ entry: Entry, in context: ModelContext) {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: entry.date)
        let day = (try? context.fetch(FetchDescriptor<UsageDay>(predicate: #Predicate { $0.day == start })))?.first
            ?? { let new = UsageDay(day: start); context.insert(new); return new }()
        let characters = entry.text.filter { !$0.isWhitespace }.count
        let typing = TypingEstimate.seconds(for: entry.text)
        day.sessions += 1
        day.characters += characters
        day.audioSeconds += entry.audioSeconds
        day.typingSeconds += typing
        day.savedSeconds += max(0, typing - entry.audioSeconds)
        day.longestAudioSeconds = max(day.longestAudioSeconds, entry.audioSeconds)
        if entry.waitSeconds > 0 {
            day.timedSessions += 1
            day.waitSeconds += entry.waitSeconds
            day.longestWaitSeconds = max(day.longestWaitSeconds, entry.waitSeconds)
            rememberWait(entry.waitSeconds)
        }
        var hours = day.hourlySessions.count == 24 ? day.hourlySessions : Array(repeating: 0, count: 24)
        hours[calendar.component(.hour, from: entry.date)] += 1
        day.hourlySessions = hours
    }

    // MARK: Recent waits

    private static let recentWaitsKey = "usageRecentWaits"
    static let recentWaitCount = 12

    /// The waits of the last dictations, oldest first. Kept apart from the history like the
    /// totals, so the dashboard's wait card keeps them when history is deleted.
    static var recentWaits: [Double] {
        UserDefaults.standard.array(forKey: recentWaitsKey) as? [Double] ?? []
    }

    private static func rememberWait(_ seconds: Double) {
        UserDefaults.standard.set(Array((recentWaits + [seconds]).suffix(recentWaitCount)), forKey: recentWaitsKey)
    }

    // MARK: Migrations

    private static let typingModelKey = "usageLedgerTypingModel"

    /// Once, when typing time became an estimate per text (`TypingEstimate`) instead of one
    /// rate for all characters: recomputes typing and saved time of every day from its history,
    /// and estimates what was deleted from the history at the average pace of what is left.
    @MainActor
    static func recomputeTypingIfNeeded(in context: ModelContext) {
        guard UserDefaults.standard.integer(forKey: typingModelKey) < 2 else { return }
        defer { UserDefaults.standard.set(2, forKey: typingModelKey) }
        guard let days = try? context.fetch(FetchDescriptor<UsageDay>()), !days.isEmpty,
              let records = try? context.fetch(FetchDescriptor<TranscriptRecord>(sortBy: [SortDescriptor(\.createdAt)])) else { return }
        let calendar = Calendar.current
        let byDay = Dictionary(grouping: records) { calendar.startOfDay(for: $0.createdAt) }
        // Characters per second of typing, from all history: the fallback for deleted entries.
        let allTyping = records.reduce(0) { $0 + TypingEstimate.seconds(for: $1.text) }
        let allCharacters = records.reduce(0) { $0 + $1.text.filter { !$0.isWhitespace }.count }
        let charactersPerSecond = allTyping > 0 ? Double(allCharacters) / allTyping : TypingEstimate.kanaPerMinute / 60
        for day in days {
            let kept = byDay[day.day] ?? []
            var typing = 0.0, saved = 0.0, characters = 0, audio = 0.0
            for record in kept {
                let seconds = TypingEstimate.seconds(for: record.text)
                typing += seconds
                saved += max(0, seconds - record.audioSeconds)
                characters += record.text.filter { !$0.isWhitespace }.count
                audio += record.audioSeconds
            }
            let missingCharacters = max(0, day.characters - characters)
            if missingCharacters > 0 {
                let missingTyping = Double(missingCharacters) / charactersPerSecond
                typing += missingTyping
                saved += max(0, missingTyping - max(0, day.audioSeconds - audio))
            }
            day.typingSeconds = typing
            day.savedSeconds = saved
        }
        // Seeds the wait card from history only when it has nothing yet; waits already kept
        // outlive deleted history and must not be replaced by what is left of it.
        if recentWaits.isEmpty {
            UserDefaults.standard.set(Array(records.suffix(recentWaitCount).map(\.processingSeconds).filter { $0 > 0 }),
                                      forKey: recentWaitsKey)
        }
        do {
            try context.save()
            SystemLog.info("history", L("節約時間を新しい入力速度の推定で計算し直しました（\(days.count) 日分）"))
        } catch {
            SystemLog.error("history", L("節約時間を計算し直せません"), error: error)
        }
    }

    private static let backfilledKey = "usageLedgerBackfilled"

    /// Once, when the ledger is introduced: fold the history kept so far into it.
    @MainActor
    static func backfillIfNeeded(in context: ModelContext) {
        guard !UserDefaults.standard.bool(forKey: backfilledKey) else { return }
        defer { UserDefaults.standard.set(true, forKey: backfilledKey) }
        guard (try? context.fetchCount(FetchDescriptor<UsageDay>())) == 0,
              let records = try? context.fetch(FetchDescriptor<TranscriptRecord>()), !records.isEmpty else { return }
        for item in records {
            record(Entry(date: item.createdAt, text: item.text, language: item.language,
                         audioSeconds: item.audioSeconds, waitSeconds: item.processingSeconds), in: context)
        }
        do {
            try context.save()
            SystemLog.info("history", L("これまでの履歴 \(records.count) 件を統計に集計しました"))
        } catch {
            SystemLog.error("history", L("統計を集計できません"), error: error)
        }
    }
}
