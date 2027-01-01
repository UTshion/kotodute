import Foundation
import Testing
@testable import LocalVoiceKeyboard

@MainActor
@Suite("DashboardStats")
struct DashboardStatsTests {
    private let calendar = Calendar.current
    private let now: Date
    private let today: Date

    init() {
        now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 12))!
        today = Calendar.current.startOfDay(for: now)
    }

    private func day(_ offset: Int, characters: Int = 100, sessions: Int = 1, audio: Double = 30,
                     saved: Double = 20, typing: Double = 50) -> UsageDay {
        let usage = UsageDay(day: calendar.date(byAdding: .day, value: -offset, to: today)!)
        usage.characters = characters
        usage.sessions = sessions
        usage.audioSeconds = audio
        usage.savedSeconds = saved
        usage.typingSeconds = typing
        return usage
    }

    @Test func emptyUsage() {
        let stats = DashboardStats(usage: [], now: now)
        #expect(stats.totalCharacters == 0)
        #expect(stats.days.count == DashboardStats.dayCount)
        #expect(stats.days.last?.date == today)
        #expect(stats.currentStreak == 0)
        #expect(stats.bestStreak == 0)
        #expect(stats.busiestHour == nil)
        #expect(stats.weeklyChange == nil)
        #expect(stats.todayProgress == 0)
    }

    @Test func sumsTotals() {
        let stats = DashboardStats(usage: [day(0, characters: 120), day(1, characters: 80)], now: now)
        #expect(stats.totalCharacters == 200)
        #expect(stats.totalSessions == 2)
        #expect(stats.totalAudioSeconds == 60)
        #expect(stats.savedSeconds == 40)
        #expect(stats.totalTypingSeconds == 100)
        #expect(stats.todayCharacters == 120)
        #expect(stats.hasDictatedToday)
        #expect(stats.activeDays == 2)
        #expect(stats.bestDay?.characters == 120)
    }

    @Test func streaks() {
        // Today, yesterday and the day before; then a gap; then four days in a row.
        let usage = [0, 1, 2, 5, 6, 7, 8].map { day($0) }
        let stats = DashboardStats(usage: usage, now: now)
        #expect(stats.currentStreak == 3)
        #expect(stats.bestStreak == 4)
    }

    @Test func noDictationYetTodayKeepsTheStreak() {
        let stats = DashboardStats(usage: [day(1), day(2)], now: now)
        #expect(stats.currentStreak == 2)
        #expect(!stats.hasDictatedToday)
    }

    @Test func waitsAndSpeed() {
        let usage = day(0, audio: 40)
        usage.timedSessions = 2
        usage.waitSeconds = 4
        usage.longestWaitSeconds = 3
        let stats = DashboardStats(usage: [usage], now: now)
        #expect(stats.averageWait == 2)
        #expect(stats.speedFactor == 10)
        #expect(stats.days.last?.averageWait == 2)
        #expect(stats.days.last?.longestWait == 3)
    }

    @Test func weeklyChangeComparesWithThePreviousWeek() {
        let stats = DashboardStats(usage: [day(0, characters: 150), day(8, characters: 100)], now: now)
        #expect(stats.weeklyChange == 0.5)
    }

    @Test func busiestHour() {
        let morning = day(0)
        morning.hourlySessions[9] = 3
        let evening = day(1)
        evening.hourlySessions[21] = 1
        let stats = DashboardStats(usage: [morning, evening], now: now)
        #expect(stats.hourly[9] == 3)
        #expect(stats.busiestHour == 9)
    }

    @Test func todayProgressAgainstAUsualDay() {
        let usage = [day(0, characters: 50), day(1, characters: 100), day(3, characters: 100)]
        let stats = DashboardStats(usage: usage, now: now)
        #expect(stats.typicalDailyCharacters == 100)
        #expect(stats.todayProgress == 0.5)
    }

    @Test func paces() {
        let stats = DashboardStats(usage: [day(0, characters: 300, audio: 60, typing: 300)], now: now)
        #expect(stats.speakingPace == 300)
        #expect(stats.typingPace == 60)
        #expect(stats.typingMultiple == 5)
    }
}

@MainActor
@Suite("JapanCalendar")
struct JapanCalendarTests {
    private func utc(_ string: String) -> Date {
        try! Date(string, strategy: .iso8601)
    }

    @Test func keysAreInJapanTime() {
        // 16:00 UTC is already the next day in Japan.
        let key = JapanCalendar.key(for: utc("2026-12-23T16:00:00Z"))
        #expect(key.year == 2026)
        #expect(key.month == 12)
        #expect(key.day == 24)
    }

    @Test func weeksStartOnSunday() {
        let week = JapanCalendar.week(containing: utc("2026-12-23T03:00:00Z"))
        #expect(week.count == 7)
        #expect(JapanCalendar.key(for: week[0]).day == 20)
        #expect(JapanCalendar.key(for: week[6]).day == 26)
    }

    @Test func monthGridStartsWithBlanksUpToTheFirstWeekday() {
        // December 2026 starts on a Tuesday: two blanks, then 31 days.
        let grid = JapanCalendar.monthGrid(for: utc("2026-12-15T03:00:00Z"))
        #expect(grid.count == 33)
        #expect(grid[0] == nil)
        #expect(grid[1] == nil)
        #expect(grid[2].map { JapanCalendar.key(for: $0).day } == 1)
    }
}
