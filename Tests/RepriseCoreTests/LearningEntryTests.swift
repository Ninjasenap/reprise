import Foundation
import RepriseCore
import Testing

struct LearningEntryTests {
    private let displayA = UUID(), displayB = UUID()
    private let roles = [UUID(), UUID()]
    private let visits = (0..<6).map { _ in UUID() }

    private func learned(_ widths: [[Int]] = [[50, 50], [51, 49], [52, 48]]) throws -> ZoneLearning {
        var learning = ZoneLearning.empty
        try record(widths, into: &learning)
        return learning
    }

    private func record(
        _ widths: [[Int]], into learning: inout ZoneLearning,
        display: UUID? = nil, roles: [UUID]? = nil, firstVisit: Int = 0
    ) throws {
        for (offset, value) in widths.enumerated() {
            try learning.record(display: display ?? displayA, roles: roles ?? self.roles,
                                visit: visits[firstVisit + offset], widths: value)
        }
    }

    @Test func exposesWidthsOldestFirstAndMatchesScope() throws {
        var learning = try learned([[50, 50], [51, 49]])
        let partial = try #require(learning.entries.first)
        #expect(partial.suggested == nil)
        #expect(!partial.suppressed)

        try record([[52, 48]], into: &learning, firstVisit: 2)
        let entry = try #require(learning.entries.first)
        #expect(learning.entries.count == 1)
        #expect(entry.widths == [[50, 50], [51, 49], [52, 48]])
        #expect(entry.suggested == [52, 48])
        #expect(entry.onDisplay(displayA))
        #expect(!entry.onDisplay(displayB))
        #expect(entry.matches(display: displayA, roles: roles))
        #expect(!entry.matches(display: displayB, roles: roles))
        #expect(!entry.matches(display: displayA, roles: Array(roles.reversed())))
    }

    @Test func forgetsUnchangedEntryOnlyOnce() throws {
        var learning = try learned()
        let entry = try #require(learning.entries.first)
        let first = learning.forget(entry)
        let second = learning.forget(entry)
        #expect(first)
        #expect(!second)
        #expect(learning.entries.isEmpty)
        #expect(learning.observationCount == 0)
    }

    @Test func newVisitWithSameWidthsAtCapacityMakesEntryStale() throws {
        let same = Array(repeating: [50, 50], count: ZoneLearning.requiredVisits)
        var learning = try learned(same)
        let stale = try #require(learning.entries.first)
        try record([[50, 50]], into: &learning, firstVisit: 3)
        let current = try #require(learning.entries.first)
        #expect(current.widths == stale.widths)
        #expect(current != stale)

        let before = learning
        let forgotStale = learning.forget(stale)
        #expect(!forgotStale)
        #expect(learning == before)
        let forgotCurrent = learning.forget(current)
        #expect(forgotCurrent)
    }

    @Test func correctingWidthsDuringTheSameVisitInvalidatesReview() throws {
        var learning = try learned()
        let stale = try #require(learning.entries.first)
        try record([[51, 49]], into: &learning, firstVisit: 2)
        let before = learning
        let forgot = learning.forget(stale)
        #expect(!forgot)
        #expect(learning == before)
        #expect(learning.entries.first?.widths == [[50, 50], [51, 49], [51, 49]])
    }

    @Test func dismissalSuppressesOnlyACurrentPattern() throws {
        var learning = try learned()
        let observed = try #require(learning.entries.first)
        learning.dismiss(display: displayA, roles: roles)
        let dismissed = try #require(learning.entries.first)
        #expect(dismissed.widths == observed.widths)
        #expect(dismissed.suppressed)
        #expect(dismissed.suggested == nil)
        let forgotStale = learning.forget(observed)
        #expect(!forgotStale)
        #expect(learning.entries == [dismissed])

        try record([[70, 30]], into: &learning, firstVisit: 3)
        let between = try #require(learning.entries.first)
        #expect(!between.suppressed)
        #expect(between.suggested == nil)
        // The dismissal still matters even though neither snapshot shows a suggestion.
        var neverDismissed = try learned()
        try record([[70, 30]], into: &neverDismissed, firstVisit: 3)
        let other = try #require(neverDismissed.entries.first)
        #expect(other.widths == between.widths && !other.suppressed && other.suggested == nil)
        let forgotOther = learning.forget(other)
        #expect(!forgotOther)

        try record([[70, 30], [70, 30]], into: &learning, firstVisit: 4)
        let renewed = try #require(learning.entries.first)
        #expect(!renewed.suppressed)
        #expect(renewed.suggested == [70, 30])
    }

    @Test func comparableChangeRemainsSuppressedAfterDismissal() throws {
        var learning = try learned()
        learning.dismiss(display: displayA, roles: roles)
        try record([[53, 47]], into: &learning, firstVisit: 3)
        let entry = try #require(learning.entries.first)
        #expect(entry.widths == [[51, 49], [52, 48], [53, 47]])
        #expect(entry.suppressed && entry.suggested == nil)
    }

    @Test func identicalObservationsStaySeparateAndNewestScopeComesFirst() throws {
        let widths = Array(repeating: [50, 50], count: ZoneLearning.requiredVisits)
        var learning = try learned(widths)
        let original = try #require(learning.entries.first)
        try record(widths, into: &learning, roles: Array(roles.reversed()))
        try record(widths, into: &learning, display: displayB)
        let entries = learning.entries
        try #require(entries.count == 3)
        #expect(entries[0].matches(display: displayB, roles: roles))
        #expect(entries[1].matches(display: displayA, roles: Array(roles.reversed())))
        #expect(entries[2].matches(display: displayA, roles: roles))
        #expect(entries[0] != entries[1] && entries[1] != entries[2] && entries[0] != entries[2])

        let forgot = learning.forget(entries[1])
        #expect(forgot)
        #expect(learning.entries == [entries[0], entries[2]])

        var other = ZoneLearning.empty
        try record(widths, into: &other, display: displayB)
        let before = other
        let forgotForeign = other.forget(original)
        #expect(!forgotForeign)
        #expect(other == before)

        try record([[50, 50]], into: &learning, firstVisit: 3)
        let newest = try #require(learning.entries.first)
        #expect(newest.matches(display: displayA, roles: roles))
    }

    @Test func jsonRoundTripKeepsOrderDismissalAndIdentity() throws {
        var learning = try learned()
        try record([[60, 40], [60, 40], [60, 40]], into: &learning, display: displayB)
        learning.dismiss(display: displayA, roles: roles)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(learning)
        var decoded = try JSONDecoder().decode(ZoneLearning.self, from: data)
        #expect(decoded == learning)
        #expect(decoded.entries == learning.entries)
        #expect(try encoder.encode(decoded) == data)
        let dismissed = try #require(learning.entries.last)
        #expect(dismissed.suppressed && dismissed.onDisplay(displayA))
        let forgot = decoded.forget(dismissed)
        #expect(forgot)
        #expect(decoded.entries == Array(learning.entries.prefix(1)))
    }

    @Test func entryIsNotCodableAndRedactsIdentifiers() throws {
        let learning = try learned()
        let entry = try #require(learning.entries.first)
        let erased: Any = entry
        #expect(!(erased is any Encodable))
        #expect(!(erased is any Decodable))

        for value in [erased, learning as Any] {
            var dumped = ""
            dump(value, to: &dumped)
            let texts = [dumped, String(describing: value), String(reflecting: value)]
            let output = texts.joined(separator: "\n").uppercased()
            for id in [displayA] + roles + Array(visits.prefix(3)) {
                #expect(!output.contains(id.uuidString))
            }
            #expect(!containsIdentifier(value))
        }
    }

    private func containsIdentifier(_ value: Any) -> Bool {
        if value is UUID || value is uuid_t { return true }
        return Mirror(reflecting: value).children.contains { containsIdentifier($0.value) }
    }
}
