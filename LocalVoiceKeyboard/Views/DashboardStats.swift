import Foundation

/// Everything the dashboard shows, computed from the daily totals in `UsageDay`.
struct DashboardStats {
    struct Day: Identifiable {
        let date: Date
        let characters: Int
        let sessions: Int
        let audioSeconds: Double
        let savedSeconds: Double
        /// Mean wait from stopping to text, or nil without a measured session.
        let averageWait: Double?
        let longestWait: Double
        var id: Date { date }

        /// A day without dictation.
        static func empty(_ date: Date) -> Day {
            Day(date: date, characters: 0, sessions: 0, audioSeconds: 0, savedSeconds: 0, averageWait: nil, longestWait: 0)
        }

        /// Characters per minute of speech, or nil for a day without dictation.
        var pace: Double? { audioSeconds > 1 ? Double(characters) / audioSeconds * 60 : nil }
    }

    static let dayCount = 35

    let totalCharacters: Int
    let totalSessions: Int
    let totalAudioSeconds: Double
    let savedSeconds: Double
    /// How long all of the text would have taken to type.
    let totalTypingSeconds: Double
    /// Total audio over total wait: how many times faster than real time the result arrives.
    let speedFactor: Double
    let averageWait: Double
    let recentAverageWait: Double
    let longestRecording: Double
    let currentStreak: Int
    let bestStreak: Int
    let activeDays: Int
    let bestDay: Day?
    /// The last five weeks, oldest first, including days without dictation.
    let days: [Day]
    /// Sessions by hour of the day over all time.
    let hourly: [Int]
    /// Every recorded day by its date in Japan time, for the month calendar.
    let recorded: [DateComponents: Day]

    init(usage: [UsageDay], now: Date = .now) {
        let calendar = Calendar.current
        totalCharacters = usage.reduce(0) { $0 + $1.characters }
        totalSessions = usage.reduce(0) { $0 + $1.sessions }
        totalAudioSeconds = usage.reduce(0) { $0 + $1.audioSeconds }
        savedSeconds = usage.reduce(0) { $0 + $1.savedSeconds }
        totalTypingSeconds = usage.reduce(0) { $0 + $1.typingSeconds }
        let waits = usage.reduce(0) { $0 + $1.waitSeconds }
        let timed = usage.reduce(0) { $0 + $1.timedSessions }
        let timedAudio = usage.filter { $0.timedSessions > 0 }.reduce(0) { $0 + $1.audioSeconds }
        speedFactor = waits > 0 ? timedAudio / waits : 0
        averageWait = timed > 0 ? waits / Double(timed) : 0
        longestRecording = usage.map(\.longestAudioSeconds).max() ?? 0
        activeDays = usage.filter { $0.sessions > 0 }.count

        let byDay = Dictionary(usage.map { (calendar.startOfDay(for: $0.day), $0) }, uniquingKeysWith: { first, _ in first })
        let today = calendar.startOfDay(for: now)
        days = (0..<Self.dayCount).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            guard let entry = byDay[date] else {
                return Day(date: date, characters: 0, sessions: 0, audioSeconds: 0, savedSeconds: 0, averageWait: nil, longestWait: 0)
            }
            return Day(date: date, characters: entry.characters, sessions: entry.sessions,
                       audioSeconds: entry.audioSeconds, savedSeconds: entry.savedSeconds,
                       averageWait: entry.timedSessions > 0 ? entry.waitSeconds / Double(entry.timedSessions) : nil,
                       longestWait: entry.longestWaitSeconds)
        }
        recorded = Dictionary(usage.map { entry in
            (JapanCalendar.key(for: entry.day), Day(
                date: entry.day, characters: entry.characters, sessions: entry.sessions,
                audioSeconds: entry.audioSeconds, savedSeconds: entry.savedSeconds,
                averageWait: entry.timedSessions > 0 ? entry.waitSeconds / Double(entry.timedSessions) : nil,
                longestWait: entry.longestWaitSeconds))
        }, uniquingKeysWith: { first, _ in first })
        let lastWeek = days.suffix(7)
        let lastWeekTimed = lastWeek.compactMap(\.averageWait)
        recentAverageWait = lastWeekTimed.isEmpty ? averageWait : lastWeekTimed.reduce(0, +) / Double(lastWeekTimed.count)

        bestDay = usage.max { $0.characters < $1.characters }.map {
            Day(date: $0.day, characters: $0.characters, sessions: $0.sessions, audioSeconds: $0.audioSeconds,
                savedSeconds: $0.savedSeconds, averageWait: nil, longestWait: $0.longestWaitSeconds)
        }

        var hours = Array(repeating: 0, count: 24)
        for entry in usage where entry.hourlySessions.count == 24 {
            for hour in 0..<24 { hours[hour] += entry.hourlySessions[hour] }
        }
        hourly = hours

        // Streaks: consecutive days with dictation. Today without dictation yet doesn't break one.
        let active = Set(usage.filter { $0.sessions > 0 }.map { calendar.startOfDay(for: $0.day) })
        var streak = 0
        var cursor = active.contains(today) ? today : calendar.date(byAdding: .day, value: -1, to: today) ?? today
        while active.contains(cursor) {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        currentStreak = streak
        var best = 0
        var run = 0
        var previous: Date?
        for day in active.sorted() {
            if let previous, calendar.date(byAdding: .day, value: 1, to: previous) == day {
                run += 1
            } else {
                run = 1
            }
            best = max(best, run)
            previous = day
        }
        bestStreak = best
    }

    // MARK: Derived

    var todayCharacters: Int { days.last?.characters ?? 0 }
    var hasDictatedToday: Bool { (days.last?.sessions ?? 0) > 0 }

    /// The last 7 days, oldest first.
    var week: ArraySlice<Day> { days.suffix(7) }

    /// The recorded day on a date, or an empty one.
    func day(on date: Date) -> Day {
        recorded[JapanCalendar.key(for: date)] ?? .empty(date)
    }

    /// The busiest day's characters, so calendar shades mean the same in every month.
    var peakCharacters: Int { max(1, recorded.values.map(\.characters).max() ?? 1) }

    /// The first month with a record, for how far back the calendar goes.
    var firstRecordedDate: Date? { recorded.values.map(\.date).min() }

    func total(_ value: KeyPath<Day, Double>, lastDays count: Int, skipping skip: Int = 0) -> Double {
        days.dropLast(skip).suffix(count).reduce(0) { $0 + $1[keyPath: value] }
    }

    func characters(lastDays count: Int, skipping skip: Int = 0) -> Int {
        days.dropLast(skip).suffix(count).reduce(0) { $0 + $1.characters }
    }

    /// Change of the last 7 days against the 7 before, or nil when there is nothing to compare.
    var weeklyChange: Double? {
        let previous = characters(lastDays: 7, skipping: 7)
        guard previous > 0 else { return nil }
        return Double(characters(lastDays: 7) - previous) / Double(previous)
    }

    /// Characters per minute of speech over all time.
    var speakingPace: Double { totalAudioSeconds > 1 ? Double(totalCharacters) / totalAudioSeconds * 60 : 0 }

    /// Characters per minute had the same text been typed (`TypingEstimate`).
    var typingPace: Double { totalTypingSeconds > 1 ? Double(totalCharacters) / totalTypingSeconds * 60 : 0 }

    /// How many times faster than typing speech turned into text.
    var typingMultiple: Double { totalAudioSeconds > 1 ? totalTypingSeconds / totalAudioSeconds : 0 }

    /// The hour with the most dictations, if any.
    var busiestHour: Int? {
        guard let max = hourly.max(), max > 0 else { return nil }
        return hourly.firstIndex(of: max)
    }

    /// What a usual dictation day looks like: the mean over active days of the previous week.
    /// Today's ring fills towards it.
    var typicalDailyCharacters: Int {
        let previous = days.dropLast().suffix(7).filter { $0.sessions > 0 }
        guard !previous.isEmpty else { return 0 }
        return previous.reduce(0) { $0 + $1.characters } / previous.count
    }

    /// Today against a usual day, 0... (above 1 when today is busier).
    var todayProgress: Double {
        let typical = typicalDailyCharacters
        return typical > 0 ? Double(todayCharacters) / Double(typical) : (hasDictatedToday ? 1 : 0)
    }
}

/// Calendar arithmetic in Japan time: weeks start on Sunday, days end at midnight JST,
/// whatever the device's own time zone.
enum JapanCalendar {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .current
        calendar.locale = AppLanguage.locale
        calendar.firstWeekday = 1
        return calendar
    }()

    static func key(for date: Date) -> DateComponents {
        calendar.dateComponents([.year, .month, .day], from: date)
    }

    /// The seven days of the week containing `date`, Sunday first.
    static func week(containing date: Date) -> [Date] {
        let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    /// The month's grid: leading blanks (nil) up to its first weekday, then every day.
    static func monthGrid(for month: Date) -> [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: month),
              let count = calendar.range(of: .day, in: .month, for: month)?.count else { return [] }
        let leading = (calendar.component(.weekday, from: interval.start) - calendar.firstWeekday + 7) % 7
        let days = (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: interval.start) }
        return Array(repeating: nil, count: leading) + days.map(Optional.some)
    }

    static func startOfMonth(_ date: Date) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    /// "12月13日(土)" or "Sat, Dec 13", in Japan time.
    static func dayTitle(_ date: Date) -> String {
        date.formatted(style.month().day().weekday(.abbreviated))
    }

    /// "2026年12月" or "Dec 2026", in Japan time.
    static func monthTitle(_ date: Date) -> String {
        date.formatted(style.year().month())
    }

    private static var style: Date.FormatStyle {
        Date.FormatStyle(locale: AppLanguage.locale, calendar: calendar, timeZone: calendar.timeZone)
    }

    /// Weekday labels, Sunday first: 日 月 火 水 木 金 土, or S M T W T F S.
    static var weekdaySymbols: [String] { calendar.veryShortStandaloneWeekdaySymbols }
}
