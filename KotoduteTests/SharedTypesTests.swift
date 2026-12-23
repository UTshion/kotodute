import Foundation
import Testing
@testable import LocalVoiceKeyboard

/// Types written to the app group and read by another process: their encoding must not drift.
@MainActor
@Suite("Shared types")
struct SharedTypesTests {
    @Test func rawValuesAreStable() {
        #expect(DictationLanguage.allCases.map(\.rawValue) == ["ja", "en", "auto"])
        #expect(ModelVariant.allCases.map(\.rawValue) == ["q8", "f16"])
    }

    @Test func replacementRulesRoundTrip() throws {
        let rules = [ReplacementRule(from: "くろーど", to: "Claude"), ReplacementRule(from: "a", to: "b", isEnabled: false)]
        let decoded = try JSONDecoder().decode([ReplacementRule].self, from: JSONEncoder().encode(rules))
        #expect(decoded == rules)
    }

    @Test func sessionRoundTrips() throws {
        let session = DictationChannel.Session(
            id: "abc", phase: .recording,
            startedAt: Date(timeIntervalSinceReferenceDate: 1_000),
            updatedAt: Date(timeIntervalSinceReferenceDate: 1_002.5),
            language: .automatic)
        let decoded = try JSONDecoder().decode(DictationChannel.Session.self, from: JSONEncoder().encode(session))
        #expect(decoded == session)
    }
}
