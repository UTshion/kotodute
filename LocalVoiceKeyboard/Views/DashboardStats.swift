import Foundation

/// Aggregates history records for the dashboard.
struct DashboardStats {
    struct Day: Identifiable {
        let date: Date
        let characters: Int
        let sessions: Int
        var id: Date { date }
    }

    /// Typing speeds used for the "time saved" estimate.
    static let japaneseCharactersPerMinute = 40.0
    static let englishWordsPerMinute = 35.0

    let totalCharacters: Int
    let totalSessions: Int
    let totalAudioSeconds: Double
    let savedSeconds: Double
    let averageSpeedFactor: Double
    let averageLatency: Double
    let todayCharacters: Int
    let streakDays: Int
    let days: [Day]

    init(records: [TranscriptRecord], now: Date = .now, dayCount: Int = 14) {
        let calendar = Calendar.current
        totalCharacters = records.reduce(0) { $0 + $1.characterCount }
        totalSessions = records.count
        totalAudioSeconds = records.reduce(0) { $0 + $1.audioSeconds }

        // Typing time saved: estimated typing time minus the time spent speaking.
        savedSeconds = records.reduce(0) { total, record in
            let typingMinutes = record.language == .english
                ? Double(record.text.split(whereSeparator: \.isWhitespace).count) / Self.englishWordsPerMinute
                : Double(record.characterCount) / Self.japaneseCharactersPerMinute
            return total + max(0, typingMinutes * 60 - record.audioSeconds)
        }

        let timed = records.filter { $0.processingSeconds > 0 }
        averageSpeedFactor = timed.isEmpty ? 0 : timed.reduce(0) { $0 + $1.speedFactor } / Double(timed.count)
        averageLatency = timed.isEmpty ? 0 : timed.reduce(0) { $0 + $1.processingSeconds } / Double(timed.count)

        let today = calendar.startOfDay(for: now)
        var byDay: [Date: (Int, Int)] = [:]
        for record in records {
            let day = calendar.startOfDay(for: record.createdAt)
            let current = byDay[day] ?? (0, 0)
            byDay[day] = (current.0 + record.characterCount, current.1 + 1)
        }
        todayCharacters = byDay[today]?.0 ?? 0
        days = (0..<dayCount).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let value = byDay[date] ?? (0, 0)
            return Day(date: date, characters: value.0, sessions: value.1)
        }

        // Consecutive days with dictation, ending today (or yesterday if nothing yet today).
        var streak = 0
        var cursor = byDay[today] == nil ? calendar.date(byAdding: .day, value: -1, to: today) ?? today : today
        while byDay[cursor] != nil {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        streakDays = streak
    }
}
