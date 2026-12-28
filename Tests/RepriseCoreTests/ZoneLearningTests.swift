import Foundation
import RepriseCore
import Testing

@Suite("Zone learning")
struct ZoneLearningTests {
    private let display = UUID()
    private let roles = [UUID(), UUID()]

    private func record(_ visits: [[Int]], into learning: inout ZoneLearning) throws {
        for widths in visits {
            try learning.record(display: display, roles: roles, visit: UUID(), widths: widths)
        }
    }

    private func suggestion(_ learning: ZoneLearning) -> ZoneTemplate? {
        learning.suggestion(display: display, roles: roles)
    }

    private func decode(_ learning: ZoneLearning, edit: (inout [[String: Any]]) -> Void = { _ in }) throws -> ZoneLearning {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(learning))
        var root = try #require(object as? [String: Any])
        var scopes = try #require(root["scopes"] as? [[String: Any]])
        edit(&scopes)
        root["scopes"] = scopes
        return try JSONDecoder().decode(ZoneLearning.self, from: JSONSerialization.data(withJSONObject: root))
    }

    @Test func suggestsOnlyAfterThreeDistinctVisitsInTheSameScope() throws {
        var learning = ZoneLearning.empty
        try record([[60, 40], [60, 40]], into: &learning)
        #expect(suggestion(learning) == nil)
        try record([[60, 40]], into: &learning)
        let expected = try ZoneTemplate(name: "60 / 40", widths: [60, 40], rows: 1)
        #expect(suggestion(learning) == expected)
        #expect(learning.suggestion(display: UUID(), roles: roles) == nil)
        #expect(learning.suggestion(display: display, roles: Array(roles.reversed())) == nil)
    }

    @Test func oneVisitCountsOnceAndKeepsItsFinalWidths() throws {
        var learning = ZoneLearning.empty
        let visit = UUID()
        try learning.record(display: display, roles: roles, visit: visit, widths: [60, 40])
        let before = learning
        for _ in 0..<4 { try learning.record(display: display, roles: roles, visit: visit, widths: [60, 40]) }
        #expect(learning == before)
        #expect(learning.observationCount == 1)
        try learning.record(display: display, roles: roles, visit: visit, widths: [70, 30])
        try record([[70, 30], [70, 30]], into: &learning)
        #expect(suggestion(learning)?.widths == [70, 30])
    }

    @Test func toleranceIsMeasuredAgainstTheLatestVisit() throws {
        var inside = ZoneLearning.empty, outside = ZoneLearning.empty, drifting = ZoneLearning.empty
        try record([[58, 42], [62, 38], [60, 40]], into: &inside)
        try record([[57, 43], [60, 40], [60, 40]], into: &outside)
        try record([[58, 42], [60, 40], [62, 38]], into: &drifting)
        #expect(suggestion(inside)?.widths == [60, 40])
        #expect(suggestion(outside) == nil)
        #expect(suggestion(drifting) == nil)
    }

    @Test func matchingWidthsReturnTheBuiltInPreset() throws {
        var learning = ZoneLearning.empty
        let three = [UUID(), UUID(), UUID()]
        for _ in 0..<3 { try learning.record(display: display, roles: three, visit: UUID(), widths: [33, 34, 33]) }
        #expect(learning.suggestion(display: display, roles: three) == .preset(.thirds))
    }

    @Test func dismissalLastsUntilADifferentPatternIsEstablished() throws {
        var learning = ZoneLearning.empty
        try record([[60, 40], [60, 40]], into: &learning)
        let pending = learning
        learning.dismiss(display: display, roles: roles)
        #expect(learning == pending)
        try record([[60, 40]], into: &learning)
        learning.dismiss(display: display, roles: roles)
        #expect(suggestion(learning) == nil)
        try record([[80, 20], [60, 40], [60, 40], [60, 40]], into: &learning)
        #expect(suggestion(learning) == nil)
        try record([[80, 20], [80, 20], [80, 20]], into: &learning)
        #expect(suggestion(learning)?.widths == [80, 20])
    }

    @Test(arguments: [[], [100], [50, 49], [50, 51], [9, 91], [-10, 110], [Int.max, 1]] as [[Int]])
    func invalidWidthsLeaveStateUnchanged(widths: [Int]) throws {
        var learning = ZoneLearning.empty
        try record([[60, 40]], into: &learning)
        let before = learning
        #expect(throws: ZoneTemplate.Failure.invalidWidths) { try record([widths], into: &learning) }
        #expect(learning == before)
    }

    @Test func invalidRolesLeaveStateUnchanged() {
        var learning = ZoneLearning.empty
        for invalid in [[], [roles[0]], roles + [UUID()], [roles[0], roles[0]]] {
            #expect(throws: ZoneLearning.Failure.invalidScope) {
                try learning.record(display: display, roles: invalid, visit: UUID(), widths: [60, 40])
            }
        }
        #expect(learning == .empty)
    }

    @Test func retentionEvictsTheLeastRecentlyRecordedScope() throws {
        var learning = ZoneLearning.empty
        let displays = (0..<ZoneLearning.maximumScopes).map { _ in UUID() }
        for item in displays + [displays[0]] {
            for _ in 0..<5 { try learning.record(display: item, roles: roles, visit: UUID(), widths: [60, 40]) }
        }
        #expect(learning.observationCount == ZoneLearning.maximumScopes * ZoneLearning.requiredVisits)
        try record([[60, 40]], into: &learning)
        #expect(learning.observationCount == (ZoneLearning.maximumScopes - 1) * ZoneLearning.requiredVisits + 1)
        #expect(learning.suggestion(display: displays[0], roles: roles) != nil)
        #expect(learning.suggestion(display: displays[1], roles: roles) == nil)
    }

    @Test func codableRoundtripsPreserveState() throws {
        var learning = ZoneLearning.empty
        #expect(try decode(learning) == learning)
        try record([[60, 40], [61, 39], [60, 40]], into: &learning)
        #expect(try decode(learning) == learning)
        learning.dismiss(display: display, roles: roles)
        let restored = try decode(learning)
        #expect(restored == learning)
        #expect(suggestion(restored) == nil)
    }

    @Test func decodingRejectsInvalidSchemas() throws {
        var learning = ZoneLearning.empty
        try record([[60, 40], [60, 40]], into: &learning)
        #expect(throws: ZoneLearning.Failure.invalidScope) { _ = try decode(learning) { $0[0]["roles"] = [UUID().uuidString] } }
        #expect(throws: ZoneLearning.Failure.invalidScope) { _ = try decode(learning) { $0[0]["dismissed"] = [30, 40, 30] } }
        #expect(throws: ZoneLearning.Failure.invalidState) { _ = try decode(learning) { $0[0]["observations"] = [String]() } }
        #expect(throws: ZoneLearning.Failure.invalidState) { _ = try decode(learning) { $0.append($0[0]) } }
        #expect(throws: ZoneLearning.Failure.invalidState) {
            _ = try decode(learning) { scopes in
                for _ in 0..<ZoneLearning.maximumScopes {
                    var copy = scopes[0]
                    copy["display"] = UUID().uuidString
                    scopes.append(copy)
                }
            }
        }
    }
}
