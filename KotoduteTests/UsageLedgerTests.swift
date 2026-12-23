import Foundation
import SwiftData
import Testing
@testable import LocalVoiceKeyboard

/// Uses an in-memory store. Entries carry no wait, so the recent-waits list in the app's
/// defaults is left untouched when the tests run on a device.
@MainActor
@Suite("UsageLedger")
struct UsageLedgerTests {
    private let container: ModelContainer
    private let calendar = Calendar.current

    init() throws {
        container = try ModelContainer(
            for: UsageDay.self, TranscriptRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func date(day: Int, hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    @Test func addsDictationsToTheirDay() throws {
        let context = container.mainContext
        let kana = String(repeating: "、", count: 60) // 60 s to type
        UsageLedger.record(.init(date: date(day: 23, hour: 9), text: kana, language: .japanese,
                                 audioSeconds: 10, waitSeconds: 0), in: context)
        UsageLedger.record(.init(date: date(day: 23, hour: 21), text: "hello", language: .english,
                                 audioSeconds: 5, waitSeconds: 0), in: context)
        UsageLedger.record(.init(date: date(day: 24, hour: 9), text: "あいう", language: .japanese,
                                 audioSeconds: 1, waitSeconds: 0), in: context)

        let days = try context.fetch(FetchDescriptor<UsageDay>(sortBy: [SortDescriptor(\.day)]))
        #expect(days.count == 2)
        let first = try #require(days.first)
        #expect(first.day == calendar.startOfDay(for: date(day: 23, hour: 0)))
        #expect(first.sessions == 2)
        #expect(first.characters == 65)
        #expect(first.audioSeconds == 15)
        #expect(abs(first.typingSeconds - 62) < 0.001)
        // 60 − 10 for the first; "hello" was spoken slower than typed, so it saves nothing.
        #expect(abs(first.savedSeconds - 50) < 0.001)
        #expect(first.longestAudioSeconds == 10)
        #expect(first.timedSessions == 0)
        #expect(first.hourlySessions[9] == 1)
        #expect(first.hourlySessions[21] == 1)
        #expect(days.last?.sessions == 1)
    }
}
